/// Offline sync engine: queue drain, retry logic, HTTP error state machine.
///
/// Strategy (per ARCHITECTURE_PLAN.md §5):
///   1. Upload v2 chunks (idempotent, SHA-256 hashed) while recording/online
///   2. POST /api/v2/trips/{id}/complete after the last chunk
///   3. POST /api/v1/telemetry/session for balance credit (v2 never credits)
library;

import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';

import '../../domain/models/sensor_reading.dart';
import '../datasources/local/app_database.dart';
import '../datasources/remote/recordings_api.dart';

enum SyncOutcome { synced, authRequired, retryLater, failedPermanent }

/// Per-chunk state machine result used by unit tests.
class ChunkUploadResult {
  final SyncOutcome outcome;
  final String? detail;
  const ChunkUploadResult(this.outcome, {this.detail});
}

class OfflineSyncEngine {
  final AppDatabase _db;
  final RecordingsApiV2 _apiV2;
  final RecordingsApiV1 _apiV1;
  final Connectivity? _connectivity;
  final Duration Function(int attempt) backoffSchedule;

  /// Callback fired when a 401 forces re-authentication.
  final void Function()? onAuthRequired;

  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  Timer? _retryTimer;
  bool _isSyncing = false;
  bool _authPaused = false;

  OfflineSyncEngine({
    required AppDatabase db,
    required RecordingsApiV2 apiV2,
    required RecordingsApiV1 apiV1,
    Connectivity? connectivity,
    this.onAuthRequired,
    Duration Function(int attempt)? backoff,
  })  : _db = db,
        _apiV2 = apiV2,
        _apiV1 = apiV1,
        _connectivity = connectivity,
        backoffSchedule = backoff ?? defaultBackoff;

  /// Exponential backoff: 2^(attempt-1) seconds, capped at 600 s.
  static Duration defaultBackoff(int attempt) {
    final base = 1 << (attempt - 1);
    final secs = base > 600 ? 600 : base;
    return Duration(seconds: secs);
  }

  bool get isPausedForAuth => _authPaused;

  /// Resume the queue after the user re-authenticates.
  void resumeAfterAuth() {
    _authPaused = false;
    sync();
  }

  // ── connectivity monitoring ───────────────────────────────────

  void startMonitoring() {
    _connectivitySub?.cancel();
    if (_connectivity == null) return;
    _connectivitySub = _connectivity.onConnectivityChanged.listen((results) {
      if (!results.contains(ConnectivityResult.none)) {
        unawaited(sync());
      }
    });
  }

  void stopMonitoring() {
    _connectivitySub?.cancel();
    _connectivitySub = null;
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  void dispose() => stopMonitoring();

  // ── main drain loop ───────────────────────────────────────────

  Future<void> sync() async {
    if (_isSyncing || _authPaused) return;
    _isSyncing = true;
    try {
      final trips = await _db.getPendingTrips();
      for (final trip in trips) {
        if (_authPaused) break;
        await _syncTrip(trip);
      }
    } finally {
      _isSyncing = false;
    }
  }

  Future<void> _syncTrip(PendingTripRow trip) async {
    final chunks = await _db.getPendingChunksForTrip(trip.sessionId);

    // CRITICAL: Create the trip on server FIRST (idempotent POST).
    // If offline-started, this ensures the trip exists before chunk upload.
    if (chunks.isNotEmpty) {
      final createOutcome = await _createTripOnServer(trip);
      if (createOutcome != SyncOutcome.synced) {
        await _handleSyncError(trip, createOutcome);
        return;
      }
    }

    if (chunks.isNotEmpty) {
      final outcome = await _syncChunks(trip, chunks);
      if (outcome != SyncOutcome.synced) {
        await _handleSyncError(trip, outcome);
        return;
      }
      final completeOutcome = await _completeTrip(trip, chunks);
      if (completeOutcome != SyncOutcome.synced) {
        await _handleSyncError(trip, completeOutcome);
        return;
      }
    }
    // v1 session for balance credit (works with or without v2 chunks).
    final v1Outcome = await _submitV1Session(trip, chunks);
    if (v1Outcome == SyncOutcome.synced) {
      // Whole trip synced: mark SYNCED and keep the row for Post-Trip Summary UI.
      // Only delete chunks (they're no longer needed after submission).
      await _db.updatePendingTrip(trip.sessionId, {
        'status': 'SYNCED',
      });
      await _db.deletePendingChunksForTrip(trip.sessionId);
    } else {
      await _handleSyncError(trip, v1Outcome);
    }
  }

  /// Create trip on server (idempotent, RFC4122 UUID required).
  Future<SyncOutcome> _createTripOnServer(PendingTripRow trip) async {
    try {
      await _apiV2.createTrip(
        tripId: trip.sessionId,
        startedAtMs: trip.startedAtMs,
        vehicle: {},  // TODO: fetch from user profile
        device: null,
      );
      return SyncOutcome.synced;
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) {
        return SyncOutcome.authRequired;
      }
      if (e.response?.statusCode == 409) {
        // Trip already exists on server; treat as success
        return SyncOutcome.synced;
      }
      return _outcomeFromDio(e);
    }
  }

  // ── v2 chunk upload (idempotent) ──────────────────────────────

  Future<SyncOutcome> _syncChunks(
      PendingTripRow trip, List<PendingChunkRow> chunks) async {
    for (final chunk in chunks) {
      if (chunk.status == 'ACKNOWLEDGED') continue;

      final gps = _decodeGps(chunk.gpsSamples);
      final motion = _decodeMotion(chunk.motionSamples);

      final result = await _uploadChunkWithRetry(
        tripId: trip.sessionId,
        sequence: chunk.sequence,
        gps: gps,
        motion: motion,
        payloadHash: chunk.payloadHash,
      );

      switch (result.outcome) {
        case SyncOutcome.synced:
          await _db.updatePendingChunkStatus(
              trip.sessionId, chunk.sequence, 'ACKNOWLEDGED');
          break;
        case SyncOutcome.authRequired:
          return SyncOutcome.authRequired;
        case SyncOutcome.failedPermanent:
          await _db.updatePendingChunkStatus(
              trip.sessionId, chunk.sequence, 'FAILED_PERMANENT');
          await _db.updatePendingTrip(trip.sessionId, {
            'status': 'FAILED_PERMANENT',
            'last_error': 'chunk ${chunk.sequence}: ${result.detail}',
          });
          return SyncOutcome.failedPermanent;
        case SyncOutcome.retryLater:
          return SyncOutcome.retryLater;
      }
    }
    return SyncOutcome.synced;
  }

  Future<ChunkUploadResult> _uploadChunkWithRetry({
    required String tripId,
    required int sequence,
    required List<GpsPoint> gps,
    required List<MotionPoint> motion,
    required String payloadHash,
    int maxAttempts = 10,
  }) async {
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        final res = await _apiV2.uploadChunk(
          tripId: tripId,
          sequence: sequence,
          gps: gps,
          motion: motion,
        );
        if (res['status'] == 'stored') {
          return ChunkUploadResult(SyncOutcome.synced,
              detail: 'duplicate=${res['duplicate']}');
        }
        return ChunkUploadResult(SyncOutcome.retryLater,
            detail: 'unexpected status: ${res['status']}');
      } on DioException catch (e) {
        final code = e.response?.statusCode;
        if (code == 401) {
          return ChunkUploadResult(SyncOutcome.authRequired,
              detail: 'Session expired; re-authenticate');
        }
        if (code == 409) {
          // Conflict: inspect server state to decide.
          final inspect = await _inspect409(tripId, sequence, payloadHash);
          return inspect;
        }
        if (code == 400 || code == 422) {
          return ChunkUploadResult(SyncOutcome.failedPermanent,
              detail: 'validation: ${_detailOf(e)}');
        }
        if (code == null || code >= 500) {
          if (attempt == maxAttempts) {
            return ChunkUploadResult(SyncOutcome.retryLater,
                detail: 'server error after $maxAttempts attempts');
          }
          await Future.delayed(backoffSchedule(attempt));
          continue;
        }
        return ChunkUploadResult(SyncOutcome.failedPermanent,
            detail: 'HTTP $code: ${_detailOf(e)}');
      }
    }
    return const ChunkUploadResult(SyncOutcome.retryLater,
        detail: 'exhausted attempts');
  }

  /// On 409, compare server-side chunk state with the local payload hash.
  Future<ChunkUploadResult> _inspect409(
      String tripId, int sequence, String payloadHash) async {
    try {
      final tripDetails = await _apiV2.getTripDetails(tripId);
      // Inspect the trip details to understand the conflict
      final serverChunks = tripDetails['chunks'] as List?;

      if (serverChunks != null && serverChunks.isNotEmpty) {
        // Look for this sequence
        for (final chunk in serverChunks) {
          if (chunk['sequence'] == sequence) {
            // Server chunk exists for this sequence
            final serverHash = chunk['payload_hash'] as String?;
            if (serverHash == payloadHash) {
              // Same hash: already uploaded successfully
              return const ChunkUploadResult(SyncOutcome.synced,
                  detail: 'duplicate chunk already on server');
            } else {
              // Different hash: immutable chunks conflict
              return ChunkUploadResult(SyncOutcome.failedPermanent,
                  detail: 'hash mismatch (server=$serverHash, local=$payloadHash)');
            }
          }
        }
      }

      // Chunk not found on server despite 409; likely a transient state
      return const ChunkUploadResult(SyncOutcome.retryLater,
          detail: '409 inspection: chunk not found on server, retry');
    } on DioException {
      return const ChunkUploadResult(SyncOutcome.retryLater,
          detail: '409 inspection failed; retry');
    }
  }

  // ── v2 trip completion ────────────────────────────────────────

  Future<SyncOutcome> _completeTrip(
      PendingTripRow trip, List<PendingChunkRow> chunks) async {
    try {
      await _apiV2.completeTrip(
        tripId: trip.sessionId,
        endedAtMs: trip.endedAtMs,
        chunkCount: chunks.length,
        endReason: trip.endReason,
      );
      return SyncOutcome.synced;
    } on DioException catch (e) {
      return _outcomeFromDio(e);
    }
  }

  // ── v1 session (balance credit) ────────────────────────────────

  Future<SyncOutcome> _submitV1Session(
      PendingTripRow trip, List<PendingChunkRow> chunks) async {
    try {
      final telemetry = <Map<String, dynamic>>[];
      // Prefer stored v1 stream; otherwise rebuild from chunk data.
      if (trip.telemetryStream != null) {
        final raw = jsonDecode(trip.telemetryStream!) as List;
        for (final p in raw) {
          telemetry.add(Map<String, dynamic>.from(p as Map));
        }
      } else {
        final gps = <GpsPoint>[];
        final motion = <MotionPoint>[];
        for (final c in chunks) {
          gps.addAll(_decodeGps(c.gpsSamples));
          motion.addAll(_decodeMotion(c.motionSamples));
        }
        telemetry.addAll(
            ChunkStreamBuilder.buildLegacyStream(gps, motion, trip.startedAtMs));
      }

      final result = await _apiV1.submitSession(
        sessionId: trip.sessionId,
        userId: trip.userId,
        carId: trip.carId,
        telemetryStream: telemetry,
        // v2 chunks are already the durable store; do not duplicate
        // full raw_recording in the v1 request.
        rawRecording: chunks.isEmpty && trip.gpsSamples != null
            ? {'gps': jsonDecode(trip.gpsSamples!)}
            : null,
      );

      await _db.updatePendingTrip(trip.sessionId, {
        'server_result': jsonEncode(result),
        'status': 'SYNCED',
      });
      return SyncOutcome.synced;
    } on DioException catch (e) {
      return _outcomeFromDio(e);
    }
  }

  // ── helpers ───────────────────────────────────────────────────

  SyncOutcome _outcomeFromDio(DioException e) {
    final code = e.response?.statusCode;
    if (code == 401) return SyncOutcome.authRequired;
    if (code == 400 || code == 422) return SyncOutcome.failedPermanent;
    if (code == 409) return SyncOutcome.retryLater;
    return SyncOutcome.retryLater; // 5xx / network
  }

  Future<void> _handleSyncError(
      PendingTripRow trip, SyncOutcome outcome) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final attempts = trip.uploadAttempts + 1;

    switch (outcome) {
      case SyncOutcome.authRequired:
        _authPaused = true;
        onAuthRequired?.call();
        await _db.updatePendingTrip(trip.sessionId, {
          'status': 'PENDING', // keep pending, never mark SYNCED
          'last_error': 'Session expired; re-authenticate',
          'upload_attempts': attempts,
          'last_attempt_at': now,
        });
        break;
      case SyncOutcome.failedPermanent:
        await _db.updatePendingTrip(trip.sessionId, {
          'status': 'FAILED_PERMANENT',
          'upload_attempts': attempts,
          'last_attempt_at': now,
        });
        break;
      case SyncOutcome.retryLater:
        await _db.updatePendingTrip(trip.sessionId, {
          'status': 'PENDING',
          'upload_attempts': attempts,
          'last_attempt_at': now,
        });
        _retryTimer?.cancel();
        _retryTimer = Timer(backoffSchedule(attempts), () => sync());
        break;
      case SyncOutcome.synced:
        break;
    }
  }

  static List<GpsPoint> _decodeGps(String? json) {
    if (json == null) return const [];
    final raw = jsonDecode(json) as List;
    return raw
        .map((p) => GpsPoint.fromJson(Map<String, dynamic>.from(p as Map)))
        .toList();
  }

  static List<MotionPoint> _decodeMotion(String? json) {
    if (json == null) return const [];
    final raw = jsonDecode(json) as List;
    return raw
        .map((p) => MotionPoint.fromJson(Map<String, dynamic>.from(p as Map)))
        .toList();
  }

  static String _detailOf(DioException e) {
    final data = e.response?.data;
    if (data is Map && data['detail'] != null) return '${data['detail']}';
    return e.message ?? 'unknown';
  }
}

// ─────────────────────────────────────────────────────────────────
// Legacy v1 stream builder (time-sorted interleave of GPS + motion)
// ─────────────────────────────────────────────────────────────────

class ChunkStreamBuilder {
  /// Build the v1 `telemetry_stream` from GPS + motion points.
  /// Format: [{t, ax, ay, az, gx, gy, gz, speed, lat, lon}, ...]
  static List<Map<String, dynamic>> buildLegacyStream(
      List<GpsPoint> gps, List<MotionPoint> motion, int tripStartedAtMs) {
    final events = <(int, Map<String, dynamic>)>[];

    for (final p in gps) {
      events.add((
        p.timestampMs,
        {
          't': (p.timestampMs - tripStartedAtMs) / 1000.0,
          'speed': p.speedMps,
          'lat': p.latitude,
          'lon': p.longitude,
        }
      ));
    }
    for (final p in motion) {
      events.add((
        p.timestampMs,
        {
          't': (p.timestampMs - tripStartedAtMs) / 1000.0,
          'ax': p.ax,
          'ay': p.ay,
          'az': p.az,
          'gx': p.gx,
          'gy': p.gy,
          'gz': p.gz,
        }
      ));
    }

    events.sort((a, b) => a.$1.compareTo(b.$1));
    return events.map((e) => e.$2).toList();
  }
}
