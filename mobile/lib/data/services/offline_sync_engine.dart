/// Offline sync engine: queue drain, retry logic, HTTP error state machine.
///
/// Wire contract (verified against the real Pydantic models):
///   • `>= 50` fused samples → PUT /v2/vehicle → POST /v2/trips →
///     PUT /v2/trips/{id}/chunks/{seq} → POST /v2/trips/{id}/complete →
///     POST /v1/telemetry/session (no `raw_recording`, v2 owns the data).
///   • `< 50` fused samples → PUT /v2/vehicle → POST /v1/telemetry/session
///     with a schema-valid `raw_recording`. The v1 path inserts its own
///     durable recording under the session id, so `POST /v2/trips` must not
///     have run first (it would collide on the primary key).
library;

import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';

import '../datasources/local/app_database.dart';
import '../datasources/remote/recordings_api.dart';
import 'chunk_stream_builder.dart';

enum SyncOutcome { synced, authRequired, retryLater, failedPermanent }

/// Result of one HTTP operation, carrying the localized diagnostic to persist.
class _OpResult {
  final SyncOutcome outcome;
  final String? detail;
  final Duration? retryAfter;

  /// `complete` detected a server-side chunk gap: worth one reconcile pass.
  final bool reconcile;

  const _OpResult(
    this.outcome, {
    this.detail,
    this.retryAfter,
    this.reconcile = false,
  });

  static const synced = _OpResult(SyncOutcome.synced);
}

class OfflineSyncEngine {
  final AppDatabase _db;
  final String userId;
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

  /// Delay requested by the last `429 Retry-After` (null when unspecified).
  Duration? lastRetryAfter;

  OfflineSyncEngine({
    required AppDatabase db,
    required this.userId,
    required RecordingsApiV2 apiV2,
    required RecordingsApiV1 apiV1,
    Connectivity? connectivity,
    this.onAuthRequired,
    Duration Function(int attempt)? backoff,
  }) : _db = db,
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
  Future<void> resumeAfterAuth() async {
    _authPaused = false;
    await sync();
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
      final trips = await _db.getPendingTrips(userId);
      for (final trip in trips) {
        if (_authPaused) break;
        await _syncTrip(trip);
      }
    } finally {
      _isSyncing = false;
    }
  }

  /// Re-arm one trip (its own `FAILED_PERMANENT` chunks included) and sync it.
  Future<void> retryTrip(String sessionId) async {
    final trip = await _db.getPendingTrip(sessionId, userId: userId);
    if (trip == null) return;
    await _db.resetPendingChunkStatuses(
      sessionId,
      userId: userId,
      from: 'FAILED_PERMANENT',
      to: 'PENDING',
    );
    await _db.updatePendingTrip(sessionId, {
      'status': 'PENDING',
      'last_error': null,
    }, userId: userId);
    if (_isSyncing || _authPaused) return;
    _isSyncing = true;
    try {
      await _syncTrip(
        (await _db.getPendingTrip(sessionId, userId: userId))!,
      );
    } finally {
      _isSyncing = false;
    }
  }

  Future<void> _syncTrip(PendingTripRow trip) async {
    final start = ChunkStreamBuilder.effectiveStartAtMs(trip);

    // 1. Vehicle snapshot — a schema-valid VehicleProfile, never `{}`.
    final vehicle = await _vehicleProfileFor(trip);
    final vehicleOutcome = await _putVehicle(vehicle);
    if (vehicleOutcome.outcome != SyncOutcome.synced) {
      await _handleSyncError(trip, vehicleOutcome);
      return;
    }

    // 2. Decide the flow from the number of valid fused samples.
    final fusedCount = await ChunkStreamBuilder.countFusedSamples(_db, trip);
    final shortRecording = fusedCount < ChunkStreamBuilder.minTelemetrySamples;

    if (!shortRecording) {
      final chunksOutcome = await _syncV2Trip(trip, start, vehicle);
      if (chunksOutcome != _OpResult.synced) {
        await _handleSyncError(trip, chunksOutcome);
        return;
      }
    }

    final v1Outcome = await _submitV1Session(
      trip,
      includeRawRecording: shortRecording,
    );
    if (v1Outcome.outcome == SyncOutcome.synced) {
      await _db.pruneSyncedTrips(userId);
    } else {
      await _handleSyncError(trip, v1Outcome);
    }
  }

  // ── PUT /api/v2/vehicle ───────────────────────────────────────

  Future<_OpResult> _putVehicle(Map<String, dynamic> vehicle) async {
    try {
      await _apiV2.putVehicle(vehicle);
      return _OpResult.synced;
    } on DioException catch (e) {
      return _classify(e, operation: 'Профиль автомобиля');
    }
  }

  /// A `VehicleProfile`-shaped map: only its allowed fields, non-empty
  /// `vehicle_id` matching `^[A-Za-z0-9_.:-]+$`.
  ///
  /// Precedence: the snapshot frozen at trip start → the owner's saved
  /// vehicle (when the trip predates snapshots) → a minimal profile derived
  /// from the trip's car id. Never `{}`.
  Future<Map<String, dynamic>> _vehicleProfileFor(PendingTripRow trip) async {
    final snapshot = trip.vehicleSnapshot;
    if (snapshot != null && snapshot.isNotEmpty) {
      final wire = _decodeVehicleSnapshot(snapshot);
      if (wire != null) return wire;
    }
    final saved = await _db.getVehicleProfile(userId);
    return ChunkStreamBuilder.vehicleSnapshotFor(
      saved,
      carId: trip.carId,
      owner: userId,
    );
  }

  static Map<String, dynamic>? _decodeVehicleSnapshot(String snapshot) {
    try {
      final decoded = jsonDecode(snapshot);
      if (decoded is! Map) return null;
      return ChunkStreamBuilder.wireVehicleProfile(
        Map<String, dynamic>.from(decoded),
      );
    } on FormatException {
      // A corrupt snapshot must not block the trip; fall back to saved/minimal.
      return null;
    }
  }

  // ── v2 trip: create → chunks → complete ──────────────────────

  Future<_OpResult> _syncV2Trip(
    PendingTripRow trip,
    int start,
    Map<String, dynamic> vehicle,
  ) async {
    final create = await _createTripOnServer(trip, vehicle);
    if (create.outcome != SyncOutcome.synced) return create;

    final chunks = await _syncChunks(trip, start);
    if (chunks.failure != null) return chunks.failure!;

    final complete = await _completeTrip(trip, chunks.chunkCount);
    if (complete == _OpResult.synced) return complete;

    // A `complete` conflict that names missing chunks means the server has a
    // gap: reset acknowledgements, re-upload once, retry completion once.
    if (complete.outcome == SyncOutcome.retryLater &&
        complete.reconcile) {
      await _db.resetPendingChunkStatuses(trip.sessionId, userId: userId);
      final retryChunks = await _syncChunks(trip, start, force: true);
      if (retryChunks.failure != null) return retryChunks.failure!;
      return _completeTrip(trip, retryChunks.chunkCount, reconciled: true);
    }
    return complete;
  }

  Future<_OpResult> _createTripOnServer(
    PendingTripRow trip,
    Map<String, dynamic> vehicle,
  ) async {
    try {
      await _apiV2.createTrip(
        tripId: trip.sessionId,
        startedAtMs: ChunkStreamBuilder.effectiveStartAtMs(trip),
        vehicle: vehicle,
        device: null,
      );
      return _OpResult.synced;
    } on DioException catch (e) {
      // The v2 endpoint returns 200 with the trip detail for an identical
      // replay and 409 only when the id already exists with different
      // content — never treat a conflict as success.
      return _classify(
        e,
        operation: 'Создание поездки',
        conflictIsPermanent: true,
      );
    }
  }

  Future<_ChunkPass> _syncChunks(
    PendingTripRow trip,
    int start, {
    bool force = false,
  }) async {
    final ceiling = start + ChunkStreamBuilder.maxSessionMs;
    var cursor = -1;
    var wireSequence = 0;
    while (true) {
      final batch = await _db.iteratePendingChunks(
        trip.sessionId,
        userId: userId,
        startAfter: cursor,
      );
      if (batch.isEmpty) break;
      for (final chunk in batch) {
        cursor = chunk.sequence;

        // Integrity: the stored SHA-256 must match the stored payload.
        final storedHash = ChunkStreamBuilder.hashChunk(
          chunk.gpsSamples,
          chunk.motionSamples,
        );
        if (chunk.payloadHash.isNotEmpty && chunk.payloadHash != storedHash) {
          const reason =
              'Фрагмент: локальные данные повреждены (не совпадает SHA-256)';
          await _markChunkFailed(trip, chunk.sequence, reason);
          return const _ChunkPass.failedWith(
            _OpResult(SyncOutcome.failedPermanent, detail: reason),
          );
        }

        final payload = ChunkStreamBuilder.wireChunkPayload(
          chunk,
          startedAtMs: start,
          endedAtMs: ceiling,
        );
        final gpsList = payload['gps'] as List;
        final motionList = payload['motion'] as List;
        if (gpsList.isEmpty && motionList.isEmpty) {
          // Nothing schema-valid here; it must not occupy a wire sequence.
          continue;
        }

        if (chunk.status == 'ACKNOWLEDGED' && !force) {
          wireSequence++;
          continue;
        }

        final result = await _uploadChunk(
          tripId: trip.sessionId,
          wireSequence: wireSequence,
          payload: payload,
          localSequence: chunk.sequence,
        );
        switch (result.outcome) {
          case SyncOutcome.synced:
            await _db.updatePendingChunkStatus(
              trip.sessionId,
              chunk.sequence,
              'ACKNOWLEDGED',
              userId: userId,
            );
            wireSequence++;
            break;
          case SyncOutcome.authRequired:
            return _ChunkPass.failedWith(result);
          case SyncOutcome.failedPermanent:
            await _markChunkFailed(
              trip,
              chunk.sequence,
              result.detail ?? 'Фрагмент ${chunk.sequence}: отклонён сервером',
            );
            return _ChunkPass.failedWith(result);
          case SyncOutcome.retryLater:
            return _ChunkPass.failedWith(result);
        }
      }
      if (batch.length < 50) break;
    }
    return _ChunkPass(chunkCount: wireSequence);
  }

  Future<_OpResult> _uploadChunk({
    required String tripId,
    required int wireSequence,
    required Map<String, dynamic> payload,
    required int localSequence,
  }) async {
    try {
      final res = await _apiV2.uploadChunk(
        tripId: tripId,
        sequence: wireSequence,
        payload: payload,
      );
      if (res['status'] == 'stored') return _OpResult.synced;
      return const _OpResult(
        SyncOutcome.retryLater,
        detail: 'Неожиданный ответ сервера на загрузку фрагмента',
      );
    } on DioException catch (e) {
      return _classify(
        e,
        operation: 'Фрагмент $localSequence',
        conflictIsPermanent: true,
      );
    }
  }

  Future<void> _markChunkFailed(
    PendingTripRow trip,
    int sequence,
    String reason,
  ) async {
    await _db.updatePendingChunkStatus(
      trip.sessionId,
      sequence,
      'FAILED_PERMANENT',
      userId: userId,
    );
    await _db.updatePendingTrip(trip.sessionId, {
      'status': 'FAILED_PERMANENT',
      'last_error': reason,
    }, userId: userId);
  }

  Future<_OpResult> _completeTrip(
    PendingTripRow trip,
    int chunkCount, {
    bool reconciled = false,
  }) async {
    try {
      await _apiV2.completeTrip(
        tripId: trip.sessionId,
        endedAtMs: ChunkStreamBuilder.effectiveEndAtMs(
          ChunkStreamBuilder.effectiveStartAtMs(trip),
          trip.endedAtMs,
          trip.lastSampleTsMs,
        ),
        chunkCount: chunkCount,
        endReason: ChunkStreamBuilder.normalizeEndReason(trip.endReason),
      );
      return _OpResult.synced;
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 409 && !reconciled) {
        final detail = _detailOf(e).toLowerCase();
        if (detail.contains('chunk')) {
          return const _OpResult(
            SyncOutcome.retryLater,
            detail: 'Сервер сообщил о нехватке фрагментов; повторная загрузка',
            reconcile: true,
          );
        }
        return const _OpResult(
          SyncOutcome.failedPermanent,
          detail: 'Сервер отклонил завершение поездки: конфликт данных (409)',
        );
      }
      if (code == 409) {
        return const _OpResult(
          SyncOutcome.failedPermanent,
          detail: 'Сервер не принял завершение поездки после повторной '
              'загрузки фрагментов (409)',
        );
      }
      return _classify(
        e,
        operation: 'Завершение поездки',
        conflictIsPermanent: true,
      );
    }
  }

  // ── v1 session (balance credit) ────────────────────────────────

  Future<_OpResult> _submitV1Session(
    PendingTripRow trip, {
    required bool includeRawRecording,
  }) async {
    try {
      final telemetry = await ChunkStreamBuilder.buildTelemetryStream(
        _db,
        trip,
      );
      final raw = includeRawRecording
          ? await ChunkStreamBuilder.buildRawRecording(_db, trip)
          : null;
      final result = await _apiV1.submitSession(
        sessionId: trip.sessionId,
        userId: trip.userId,
        carId: trip.carId,
        telemetryStream: telemetry,
        rawRecording: raw,
      );
      await _db.markTripSynced(
        trip.sessionId,
        userId: userId,
        serverResult: jsonEncode(result),
      );
      return _OpResult.synced;
    } on DioException catch (e) {
      return _classify(
        e,
        operation: 'Отправка сессии',
        conflictIsPermanent: true,
        rawServerMessages: true,
      );
    }
  }

  // ── error classification ─────────────────────────────────────

  /// Translate one HTTP failure into the queue state machine.
  ///
  /// | status | meaning                                  | outcome         |
  /// |--------|------------------------------------------|-----------------|
  /// | 401    | session expired                          | authRequired    |
  /// | 429    | rate limited (honour Retry-After)        | retryLater      |
  /// | 5xx / —| transient                                | retryLater      |
  /// | 409    | permanent conflict (or reconcile signal) | permanent/later |
  /// | 400/422| validation                               | failedPermanent |
  _OpResult _classify(
    DioException e, {
    required String operation,
    bool conflictIsPermanent = false,
    bool rawServerMessages = false,
  }) {
    final code = e.response?.statusCode;
    if (code == 401) {
      return const _OpResult(
        SyncOutcome.authRequired,
        detail: 'Сессия истекла; требуется повторный вход',
      );
    }
    if (code == 429) {
      return _OpResult(
        SyncOutcome.retryLater,
        detail: 'Сервер ограничил частоту запросов; повтор позже',
        retryAfter: _retryAfterOf(e),
      );
    }
    if (code == 400 || code == 422) {
      final reason = _detailOf(e);
      return _OpResult(
        SyncOutcome.failedPermanent,
        detail: rawServerMessages
            ? '$operation отклонена сервером: $reason'
            : '$operation: данные отклонены сервером ($code): $reason',
      );
    }
    if (code == 409) {
      if (!conflictIsPermanent) {
        return const _OpResult(
          SyncOutcome.retryLater,
          detail: 'Конфликт состояния на сервере (409)',
        );
      }
      return _OpResult(
        SyncOutcome.failedPermanent,
        detail: '$operation: конфликт данных на сервере (409): ${_detailOf(e)}',
      );
    }
    return _OpResult(
      SyncOutcome.retryLater,
      detail: 'Сеть или сервер недоступны '
          '(${code == null ? 'нет соединения' : 'HTTP $code'})',
    );
  }

  Duration? _retryAfterOf(DioException e) {
    final raw = e.response?.headers.value('retry-after');
    if (raw == null) return null;
    final seconds = int.tryParse(raw.trim());
    if (seconds == null || seconds <= 0) return null;
    final capped = seconds > 3600 ? 3600 : seconds;
    return Duration(seconds: capped);
  }

  Future<void> _handleSyncError(PendingTripRow trip, _OpResult result) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final attempts = trip.uploadAttempts + 1;

    switch (result.outcome) {
      case SyncOutcome.authRequired:
        _authPaused = true;
        onAuthRequired?.call();
        await _db.updatePendingTrip(trip.sessionId, {
          'status': 'PENDING',
          'last_error': result.detail ?? 'Требуется повторный вход',
          'upload_attempts': attempts,
          'last_attempt_at': now,
        }, userId: userId);
        break;
      case SyncOutcome.failedPermanent:
        await _db.updatePendingTrip(trip.sessionId, {
          'status': 'FAILED_PERMANENT',
          'last_error': result.detail ?? 'Поездка отклонена сервером',
          'upload_attempts': attempts,
          'last_attempt_at': now,
        }, userId: userId);
        break;
      case SyncOutcome.retryLater:
        lastRetryAfter = result.retryAfter;
        await _db.updatePendingTrip(trip.sessionId, {
          'status': 'PENDING',
          'last_error': result.detail ?? 'Повторим позже',
          'upload_attempts': attempts,
          'last_attempt_at': now,
        }, userId: userId);
        _retryTimer?.cancel();
        _retryTimer = Timer(
          result.retryAfter ?? backoffSchedule(attempts),
          () => sync(),
        );
        break;
      case SyncOutcome.synced:
        break;
    }
  }

  static String _detailOf(DioException e) {
    final data = e.response?.data;
    if (data is Map && data['detail'] != null) return '${data['detail']}';
    return e.message ?? 'нет подробностей';
  }
}

/// One chunk pass: either the number of wire chunks uploaded, or the failure.
class _ChunkPass {
  final int chunkCount;
  final _OpResult? failure;

  const _ChunkPass({this.chunkCount = 0}) : failure = null;
  const _ChunkPass.failedWith(_OpResult result)
    : chunkCount = 0,
      failure = result;

  SyncOutcome get outcome => failure?.outcome ?? SyncOutcome.synced;
  String? get detail => failure?.detail;
}
