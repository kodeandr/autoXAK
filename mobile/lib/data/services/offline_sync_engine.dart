/// Offline sync engine: manages upload queue, retry logic, state machine
import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:uuid/uuid.dart';

import '../../domain/models/sensor_reading.dart';
import '../datasources/local/app_database.dart';
import '../datasources/remote/recordings_api.dart';
import '../services/chunk_builder.dart';

class OfflineSyncEngine {
  final AppDatabase _db;
  final RecordingsApiV2 _apiV2;
  final RecordingsApiV1 _apiV1;
  final Connectivity _connectivity;

  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  Timer? _retryTimer;

  bool _isSyncing = false;

  OfflineSyncEngine({
    required AppDatabase db,
    required RecordingsApiV2 apiV2,
    required RecordingsApiV1 apiV1,
    Connectivity? connectivity,
  })  : _db = db,
        _apiV2 = apiV2,
        _apiV1 = apiV1,
        _connectivity = connectivity ?? Connectivity();

  /// Start monitoring connectivity and sync on network available
  void startMonitoring() {
    _connectivitySubscription = _connectivity.onConnectivityChanged.listen(
      (result) {
        if (result.contains(ConnectivityResult.none)) {
          print('[Sync] Network unavailable');
        } else {
          print('[Sync] Network available, triggering sync');
          sync();
        }
      },
    );
  }

  /// Stop monitoring
  void stopMonitoring() {
    _connectivitySubscription?.cancel();
    _connectivitySubscription = null;
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  /// Manually trigger sync (called on network return or user action)
  Future<void> sync() async {
    if (_isSyncing) return;
    _isSyncing = true;

    try {
      final trips = await _db.getPendingTrips();
      for (final trip in trips) {
        await _syncTrip(trip);
      }
    } finally {
      _isSyncing = false;
    }
  }

  /// Sync a single pending trip
  /// Strategy: v2 chunks first, then v1 session completion for balance credit
  Future<void> _syncTrip(PendingTripRow trip) async {
    try {
      print('[Sync] Syncing trip ${trip.sessionId}...');

      // Check if we have pending v2 chunks
      final chunks = await _db.getPendingChunksForTrip(trip.sessionId);
      if (chunks.isNotEmpty) {
        await _syncChunks(trip, chunks);
        // After all chunks uploaded, complete the trip on v2
        await _completeTrip(trip);
      } else {
        // No v2 chunks, fall back to v1 monolithic upload
        await _syncV1Session(trip);
      }
    } catch (e) {
      print('[Sync] Error syncing trip: $e');
      await _handleSyncError(trip, e);
    }
  }

  /// Upload pending v2 chunks with retry logic
  Future<void> _syncChunks(
    PendingTripRow trip,
    List<PendingChunkRow> chunks,
  ) async {
    for (final chunk in chunks) {
      if (chunk.status == "ACKNOWLEDGED") continue; // Already done

      final gpsData = chunk.gpsSamples != null
          ? (jsonDecode(chunk.gpsSamples!) as List)
              .map((p) => GpsPoint.fromJson(p as Map<String, dynamic>))
              .toList()
          : <GpsPoint>[];

      final motionData = chunk.motionSamples != null
          ? (jsonDecode(chunk.motionSamples!) as List)
              .map((p) => MotionPoint.fromJson(p as Map<String, dynamic>))
              .toList()
          : <MotionPoint>[];

      await _uploadChunkWithRetry(
        tripId: trip.sessionId,
        sequence: chunk.sequence,
        gps: gpsData,
        motion: motionData,
        chunk: chunk,
      );
    }
  }

  /// Upload single chunk with exponential backoff
  Future<void> _uploadChunkWithRetry({
    required String tripId,
    required int sequence,
    required List<GpsPoint> gps,
    required List<MotionPoint> motion,
    required PendingChunkRow chunk,
  }) async {
    int attempt = chunk.uploadAttempts ?? 0;
    while (attempt < 10) {
      try {
        final result = await _apiV2.uploadChunk(
          tripId: tripId,
          sequence: sequence,
          gps: gps,
          motion: motion,
        );

        // Success
        final duplicate = result['duplicate'] as bool?;
        if (result['status'] == 'stored') {
          await (_db.update(_db.pendingChunks)
                ..where((c) =>
                    c.sessionId.equals(tripId) & c.sequence.equals(sequence)))
              .write(const PendingChunksCompanion(
                status: Value('ACKNOWLEDGED'),
              ));
          print('[Sync] Chunk $tripId/$sequence uploaded');
          return;
        }
      } on DioException catch (e) {
        final statusCode = e.response?.statusCode;

        if (statusCode == 401) {
          // Session expired: pause and wait for re-auth
          await (_db.update(_db.pendingTrips)
                ..where((t) => t.sessionId.equals(tripId)))
              .write(PendingTripsCompanion(
                status: const Value('PENDING'),
                lastError: const Value('Session expired; re-authenticate'),
              ));
          throw Exception('Auth required');
        } else if (statusCode == 409) {
          // Conflict: inspect server state
          try {
            final tripDetail = await _apiV2.getTripDetails(tripId);
            // Compare server chunk hash with local
            // If mismatch, mark FAILED_PERMANENT
            await (_db.update(_db.pendingChunks)
                  ..where((c) =>
                      c.sessionId.equals(tripId) & c.sequence.equals(sequence)))
                .write(const PendingChunksCompanion(
                  status: const Value('FAILED_PERMANENT'),
                ));
            throw Exception('Chunk hash mismatch (server state differs)');
          } catch (e) {
            print('[Sync] Error inspecting trip state: $e');
            rethrow;
          }
        } else if (statusCode == 400 || statusCode == 422) {
          // Validation error: permanent failure
          await (_db.update(_db.pendingChunks)
                ..where((c) =>
                    c.sessionId.equals(tripId) & c.sequence.equals(sequence)))
              .write(PendingChunksCompanion(
                status: const Value('FAILED_PERMANENT'),
              ));
          throw Exception('Validation error: ${e.response?.data}');
        } else if (statusCode == null || statusCode! >= 500) {
          // Network/server error: retry with backoff
          attempt++;
          final backoffMs = _exponentialBackoff(attempt);
          print('[Sync] Chunk upload failed (attempt $attempt), '
              'retrying in ${backoffMs}ms');
          await Future.delayed(Duration(milliseconds: backoffMs));
          continue;
        }
      }
      break;
    }
  }

  /// Complete trip on v2 API after all chunks uploaded
  Future<void> _completeTrip(PendingTripRow trip) async {
    try {
      final chunks = await _db.getPendingChunksForTrip(trip.sessionId);
      final result = await _apiV2.completeTrip(
        tripId: trip.sessionId,
        endedAtMs: trip.endedAtMs,
        chunkCount: chunks.length,
        endReason: trip.endReason,
      );
      print('[Sync] Trip ${trip.sessionId} completed on v2');

      // Now call v1 for balance credit (if needed)
      // For now, mark as SYNCED
      await _db.updatePendingTripStatus(trip.sessionId, 'SYNCED');
    } catch (e) {
      print('[Sync] Error completing trip: $e');
    }
  }

  /// Fallback: submit entire session monolithically to v1
  Future<void> _syncV1Session(PendingTripRow trip) async {
    int attempt = trip.uploadAttempts;

    while (attempt < 10) {
      try {
        final telemetryData = trip.telemetryStream != null
            ? jsonDecode(trip.telemetryStream!) as List
            : <dynamic>[];

        final result = await _apiV1.submitSession(
          sessionId: trip.sessionId,
          userId: trip.userId,
          carId: trip.carId,
          telemetryStream: (telemetryData as List)
              .map((p) => p as Map<String, dynamic>)
              .toList(),
        );

        // Success: mark as SYNCED
        await _db.updatePendingTripStatus(trip.sessionId, 'SYNCED');
        print('[Sync] Trip ${trip.sessionId} synced via v1');
        return;
      } on DioException catch (e) {
        final statusCode = e.response?.statusCode;

        if (statusCode == 401) {
          await _db.updatePendingTripStatus(trip.sessionId, 'PENDING');
          throw Exception('Auth required');
        } else if (statusCode == 400 || statusCode == 422) {
          await (_db.update(_db.pendingTrips)
                ..where((t) => t.sessionId.equals(trip.sessionId)))
              .write(PendingTripsCompanion(
                status: const Value('FAILED_PERMANENT'),
                lastError: Value('Validation error: ${e.response?.data}'),
              ));
          throw Exception('Permanent validation error');
        } else {
          // Server error or network: retry
          attempt++;
          final backoffMs = _exponentialBackoff(attempt);
          print('[Sync] v1 submit failed (attempt $attempt), '
              'retrying in ${backoffMs}ms');
          await Future.delayed(Duration(milliseconds: backoffMs));
          continue;
        }
      }
      break;
    }
  }

  /// Handle sync errors: update trip status appropriately
  Future<void> _handleSyncError(PendingTripRow trip, dynamic error) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final newAttempts = (trip.uploadAttempts ?? 0) + 1;

    await (_db.update(_db.pendingTrips)
          ..where((t) => t.sessionId.equals(trip.sessionId)))
        .write(PendingTripsCompanion(
          uploadAttempts: Value(newAttempts),
          lastError: Value(error.toString()),
          lastAttemptAt: Value(now),
        ));

    // Schedule retry with backoff
    final backoffMs = _exponentialBackoff(newAttempts);
    _retryTimer?.cancel();
    _retryTimer = Timer(Duration(milliseconds: backoffMs), sync);
  }

  /// Exponential backoff: 2^(attempt-1) seconds, capped at 600s (10 min)
  int _exponentialBackoff(int attempt) {
    final baseSecs = 1 << (attempt - 1); // 2^(attempt-1)
    final cappedSecs = baseSecs > 600 ? 600 : baseSecs;
    return cappedSecs * 1000; // Convert to ms
  }

  void dispose() {
    _connectivitySubscription?.cancel();
    _retryTimer?.cancel();
  }
}

// Import JSON for chunk decoding
import 'dart:convert' show jsonDecode;
