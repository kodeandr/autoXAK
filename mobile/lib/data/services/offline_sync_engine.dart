/// Offline sync engine: queue drain, retry logic, HTTP error state machine.
///
/// Long, continuous trips use v2 before v1; short or interrupted trips use
/// the v1 raw-recording path without creating a conflicting v2 trip first.
library;

import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../datasources/local/app_database.dart';
import '../datasources/local/secure_storage.dart';
import '../datasources/remote/recordings_api.dart';
import 'chunk_stream_builder.dart';

enum SyncOutcome { synced, authRequired, retryLater, failedPermanent }

/// Result of one HTTP operation, carrying the localized diagnostic to persist.
class _OpResult {
  final SyncOutcome outcome;
  final String? detail;
  final Duration? retryAfter;
  final bool rateLimited;

  /// `complete` detected a server-side chunk gap: worth one reconcile pass.
  final bool reconcile;

  const _OpResult(
    this.outcome, {
    this.detail,
    this.retryAfter,
    this.rateLimited = false,
    this.reconcile = false,
  });

  static const synced = _OpResult(SyncOutcome.synced);
}

class OfflineSyncEngine {
  final AppDatabase _db;
  final String userId;
  final String token;
  final RecordingsApiV2 _apiV2;
  final RecordingsApiV1 _apiV1;
  final Connectivity? _connectivity;
  final Duration Function(int attempt) backoffSchedule;

  /// Callback fired when a 401 forces re-authentication.
  final void Function()? onAuthRequired;

  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  Timer? _retryTimer;
  Future<void>? _activeSync;
  bool _resyncRequested = false;
  bool _disposed = false;
  final CancelToken cancelToken;
  final _changes = StreamController<String?>.broadcast();
  DateTime? _rateLimitNotBefore;
  final Map<String, DateTime> _tripRetryNotBefore = {};

  Stream<String?> get changes => _changes.stream;
  void _changed(String? sessionId) {
    if (!_disposed) _changes.add(sessionId);
  }

  /// Test hook: announce a state transition without touching a database, so a
  /// widget test can prove the UI reacts to `changes` alone.
  @visibleForTesting
  void emitChangeForTest(String? sessionId) => _changed(sessionId);

  bool _authPaused = false;

  /// Delay requested by the last `429 Retry-After` (null when unspecified).
  Duration? lastRetryAfter;

  OfflineSyncEngine({
    required AppDatabase db,
    required this.userId,
    required this.token,
    required RecordingsApiV2 apiV2,
    required RecordingsApiV1 apiV1,
    Connectivity? connectivity,
    this.onAuthRequired,
    Duration Function(int attempt)? backoff,
    CancelToken? cancelToken,
  }) : cancelToken = cancelToken ?? CancelToken(),
       _db = db,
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
    if (!SecureStorage.jwtSubjectMatches(token, userId)) return;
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

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    cancelToken.cancel('Sync engine disposed');
    stopMonitoring();
    _changes.close();
  }

  // ── main drain loop ───────────────────────────────────────────

  Future<void> sync() {
    if (_disposed ||
        _authPaused ||
        !SecureStorage.jwtSubjectMatches(token, userId)) {
      return Future.value();
    }
    final active = _activeSync;
    if (active != null) {
      _resyncRequested = true;
      return active;
    }
    final future = _drain();
    _activeSync = future;
    return future.whenComplete(() => _activeSync = null);
  }

  Future<void> _drain() async {
    do {
      _resyncRequested = false;
      if (_disposed || _authPaused) return;
      final deadline = _rateLimitNotBefore;
      if (deadline != null && DateTime.now().isBefore(deadline)) {
        _scheduleRetry();
        return;
      }
      final trips = await _db.getPendingTrips(userId);
      for (final trip in trips) {
        final tripDeadline = _tripRetryNotBefore[trip.sessionId];
        if (tripDeadline != null && DateTime.now().isBefore(tripDeadline)) {
          continue;
        }
        _tripRetryNotBefore.remove(trip.sessionId);
        if (_disposed ||
            _authPaused ||
            (_rateLimitNotBefore != null &&
                DateTime.now().isBefore(_rateLimitNotBefore!))) {
          break;
        }
        try {
          await _syncTrip(trip);
        } on FormatException {
          await _handleSyncError(
            trip,
            const _OpResult(
              SyncOutcome.failedPermanent,
              detail: 'Локальные данные поездки повреждены',
            ),
          );
        } on TypeError {
          await _handleSyncError(
            trip,
            const _OpResult(
              SyncOutcome.failedPermanent,
              detail: 'Локальные данные поездки повреждены',
            ),
          );
        }
      }
    } while (_resyncRequested && !_disposed && !_authPaused);
    _scheduleRetry();
  }

  Future<void> retryTrip(String sessionId) async {
    if (_disposed) return;
    _tripRetryNotBefore.remove(sessionId);
    if (!await _db.resetTripForRetry(sessionId, userId: userId)) return;
    if (_disposed) return;
    _changed(sessionId);
    await sync();
  }

  Future<void> _syncTrip(PendingTripRow trip) async {
    final start = ChunkStreamBuilder.effectiveStartAtMs(trip);

    await ChunkStreamBuilder.verifyChunks(_db, trip);
    if (_disposed) return;
    final inspection = await ChunkStreamBuilder.inspectFusedSamples(_db, trip);
    if (_disposed) return;
    final rawRecording =
        inspection.count < ChunkStreamBuilder.minTelemetrySamples ||
        inspection.hasGap;

    if (rawRecording && await ChunkStreamBuilder.rawLimitsExceeded(_db, trip)) {
      final vehicle = await _vehicleProfileFor(trip);
      if (_disposed) return;
      final outcome = await _syncV2Trip(trip, start, vehicle);
      if (_disposed) return;
      if (outcome.outcome != SyncOutcome.synced) {
        await _handleSyncError(trip, outcome);
        return;
      }
      await _markV2Recorded(trip);
      return;
    }

    if (!rawRecording) {
      final vehicle = await _vehicleProfileFor(trip);
      if (_disposed) return;
      final outcome = await _syncV2Trip(trip, start, vehicle);
      if (_disposed) return;
      if (outcome.outcome != SyncOutcome.synced) {
        await _handleSyncError(trip, outcome);
        return;
      }
    }
    final outcome = await _submitV1Session(
      trip,
      includeRawRecording: rawRecording,
    );
    if (_disposed) return;
    if (outcome.outcome == SyncOutcome.synced) {
      await _db.pruneSyncedTrips(userId);
    } else {
      await _handleSyncError(trip, outcome);
    }
  }

  Future<void> _markV2Recorded(PendingTripRow trip) async {
    await _db.markTripSynced(
      trip.sessionId,
      userId: userId,
      serverResult: jsonEncode({
        'session_id': trip.sessionId,
        'status': 'RECORDED',
        'cost_savings_rub': null,
        'duration_seconds': (trip.endedAtMs - trip.startedAtMs) / 1000,
      }),
    );
    _changed(trip.sessionId);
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
    if (!_disposed &&
        complete.outcome == SyncOutcome.retryLater &&
        complete.reconcile) {
      await _db.resetPendingChunkStatuses(trip.sessionId, userId: userId);
      if (_disposed) return complete;
      _changed(trip.sessionId);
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
      if (_disposed) return const _OpResult(SyncOutcome.retryLater);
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
        if (_disposed) {
          return const _ChunkPass.failedWith(_OpResult(SyncOutcome.retryLater));
        }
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
            if (_disposed) {
              return const _ChunkPass.failedWith(
                _OpResult(SyncOutcome.retryLater),
              );
            }
            await _db.updatePendingChunkStatus(
              trip.sessionId,
              chunk.sequence,
              'ACKNOWLEDGED',
              userId: userId,
            );
            _changed(trip.sessionId);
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
      if (_disposed) return const _OpResult(SyncOutcome.retryLater);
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
    if (_disposed) return;
    await _db.updatePendingChunkStatus(
      trip.sessionId,
      sequence,
      'FAILED_PERMANENT',
      userId: userId,
    );
    if (_disposed) return;
    _changed(trip.sessionId);
    await _db.updatePendingTrip(trip.sessionId, {
      'status': 'FAILED_PERMANENT',
      'last_error': reason,
    }, userId: userId);
    _changed(trip.sessionId);
  }

  Future<_OpResult> _completeTrip(
    PendingTripRow trip,
    int chunkCount, {
    bool reconciled = false,
  }) async {
    try {
      if (_disposed) return const _OpResult(SyncOutcome.retryLater);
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
        final data = e.response?.data;
        final detail = data is Map ? data['detail'] : null;
        if (detail ==
            'Upload every chunk from 0 through chunk_count - 1 before completion') {
          return const _OpResult(
            SyncOutcome.retryLater,
            detail: 'Сервер сообщил о нехватке фрагментов; повторная загрузка',
            reconcile: true,
          );
        }
        return _classify(
          e,
          operation: 'Завершение поездки',
          conflictIsPermanent: true,
        );
      }
      if (code == 409) {
        return _OpResult(
          SyncOutcome.failedPermanent,
          detail:
              'Сервер не принял завершение поездки после повторной '
              'загрузки фрагментов (HTTP 409): ${_detailOf(e)}',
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
      if (_disposed) return const _OpResult(SyncOutcome.retryLater);
      final result = await _apiV1.submitSession(
        sessionId: trip.sessionId,
        userId: trip.userId,
        carId: trip.carId,
        telemetryStream: telemetry,
        rawRecording: raw,
      );
      if (_disposed) return const _OpResult(SyncOutcome.retryLater);
      if (result['session_id'] != trip.sessionId ||
          !const {'PROCESSED', 'RECORDED'}.contains(result['status'])) {
        return const _OpResult(
          SyncOutcome.retryLater,
          detail: 'Сервер вернул некорректное подтверждение поездки',
        );
      }
      await _db.markTripSynced(
        trip.sessionId,
        userId: userId,
        serverResult: jsonEncode(result),
      );
      _changed(trip.sessionId);
      return _OpResult.synced;
    } on DioException catch (e) {
      if (includeRawRecording && e.response?.statusCode == 409) {
        return _reconcileRawConflict(trip);
      }
      return _classify(
        e,
        operation: 'Отправка сессии',
        conflictIsPermanent: true,
      );
    }
  }

  /// A matching id and start time alone cannot prove that a completed server
  /// recording contains all local data. Replaying each chunk verifies its
  /// payload hash on the server, including for already completed recordings.
  Future<_OpResult> _reconcileRawConflict(PendingTripRow trip) async {
    try {
      final details = await _apiV2.getTripDetails(trip.sessionId);
      final start = ChunkStreamBuilder.effectiveStartAtMs(trip);
      final serverStart = details['started_at_ms'];
      if (details['trip_id'] != trip.sessionId ||
          serverStart is! int ||
          (serverStart - start).abs() > 1000) {
        return const _OpResult(
          SyncOutcome.failedPermanent,
          detail: 'Серверная поездка не соответствует локальной',
        );
      }
      final status = (details['status'] as String?)?.toUpperCase();
      if (!const {
        'RECORDING',
        'COMPLETED',
        'PROCESSED',
        'RECORDED',
      }.contains(status)) {
        return const _OpResult(
          SyncOutcome.failedPermanent,
          detail: 'Неизвестный статус серверной поездки',
        );
      }
      final chunks = await _syncChunks(trip, start, force: true);
      if (chunks.failure != null) return chunks.failure!;
      if (status == 'RECORDING') {
        final complete = await _completeTrip(trip, chunks.chunkCount);
        if (complete.outcome != SyncOutcome.synced) return complete;
      } else if (details['chunk_count'] != chunks.chunkCount) {
        return const _OpResult(
          SyncOutcome.failedPermanent,
          detail: 'Число фрагментов на сервере не совпадает',
        );
      }
      if (_disposed) return const _OpResult(SyncOutcome.retryLater);
      await _markV2Recorded(trip);
      return _OpResult.synced;
    } on DioException catch (e) {
      return _classify(
        e,
        operation: 'Проверка поездки',
        conflictIsPermanent: true,
      );
    }
  }

  // ── error classification ─────────────────────────────────────

  /// Translate HTTP failures into queue outcomes without calling a server
  /// rejection an offline device. 401 pauses globally until re-authentication;
  /// 408/429 and 5xx retry with backoff, other client errors are terminal.
  _OpResult _classify(
    DioException e, {
    required String operation,
    bool conflictIsPermanent = false,
  }) {
    final code = e.response?.statusCode;
    final diagnostic =
        '$operation: Ошибка сервера (HTTP $code): ${_detailOf(e)}';
    if (code == 401) {
      return _OpResult(
        SyncOutcome.authRequired,
        detail: 'Сессия истекла; требуется повторный вход. $diagnostic',
      );
    }
    if (code == 429) {
      return _OpResult(
        SyncOutcome.retryLater,
        detail: '$diagnostic. Повтор позже',
        retryAfter: _retryAfterOf(e),
        rateLimited: true,
      );
    }
    if (code == 409) {
      return _OpResult(
        conflictIsPermanent
            ? SyncOutcome.failedPermanent
            : SyncOutcome.retryLater,
        detail: '$diagnostic. Конфликт данных на сервере',
      );
    }
    if (code != null && code >= 400 && code < 500 && code != 408) {
      return _OpResult(
        SyncOutcome.failedPermanent,
        detail: '$diagnostic. Данные отклонены сервером',
      );
    }
    return _OpResult(
      SyncOutcome.retryLater,
      detail: code == null
          ? 'Нет соединения с сервером; повтор позже'
          : diagnostic,
    );
  }

  Duration? _retryAfterOf(DioException e) {
    final raw = e.response?.headers.value('retry-after');
    if (raw == null) return null;
    final seconds = int.tryParse(raw.trim());
    if (seconds == null || seconds <= 0) return null;
    return Duration(seconds: seconds);
  }

  Future<void> _handleSyncError(PendingTripRow trip, _OpResult result) async {
    if (_disposed) return;
    final now = DateTime.now();
    final attempts = trip.uploadAttempts + 1;
    if (result.outcome == SyncOutcome.synced) return;
    if (result.outcome == SyncOutcome.authRequired) _authPaused = true;
    if (result.outcome == SyncOutcome.retryLater) {
      if (result.retryAfter != null) lastRetryAfter = result.retryAfter;
      final deadline = now.add(result.retryAfter ?? backoffSchedule(attempts));
      if (result.rateLimited) {
        if (_rateLimitNotBefore == null ||
            deadline.isAfter(_rateLimitNotBefore!)) {
          _rateLimitNotBefore = deadline;
        }
      } else {
        _tripRetryNotBefore[trip.sessionId] = deadline;
      }
    }
    await _db.updatePendingTrip(trip.sessionId, {
      'status': result.outcome == SyncOutcome.failedPermanent
          ? 'FAILED_PERMANENT'
          : 'PENDING',
      'last_error': result.detail ?? 'Повторим позже',
      'upload_attempts': attempts,
      'last_attempt_at': now.millisecondsSinceEpoch,
    }, userId: userId);
    if (_disposed) return;
    _changed(trip.sessionId);
    if (result.outcome == SyncOutcome.authRequired) {
      onAuthRequired?.call();
    } else if (result.outcome == SyncOutcome.retryLater) {
      _scheduleRetry();
    }
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    if (_disposed || _authPaused) return;
    final now = DateTime.now();
    final global = _rateLimitNotBefore;
    if (global != null && global.isAfter(now)) {
      _retryTimer = Timer(global.difference(now), () => sync());
      return;
    }
    final deadlines =
        _tripRetryNotBefore.values
            .where((deadline) => deadline.isAfter(now))
            .toList()
          ..sort();
    if (deadlines.isEmpty) return;
    _retryTimer = Timer(deadlines.first.difference(now), () => sync());
  }

  static String _detailOf(DioException e) {
    Object? data = e.response?.data;
    // Dio normally decodes JSON. Accept bounded JSON strings too, but never
    // stringify an arbitrary response map (validation input/ctx contain GPS).
    if (data is String) {
      if (data.length > 8192) {
        data = null;
      } else {
        final text = data.trimLeft();
        try {
          data = jsonDecode(data);
        } on FormatException {
          // Malformed JSON must not fall back to raw validation input. Plain
          // text reasons are allowed; HTML/proxy pages are filtered below.
          if (text.startsWith('{') || text.startsWith('[')) data = null;
        }
      }
    }
    final reason = _reasonOf(data);
    return reason.isEmpty ? 'Сервер не сообщил причину' : reason;
  }

  static String _reasonOf(Object? value, [int depth = 0]) {
    if (depth > 2) return '';
    if (value is String) return _redactReason(value);
    if (value is Map) {
      final detail = _reasonOf(value['detail'], depth + 1);
      return detail.isNotEmpty
          ? detail
          : _reasonOf(value['message'], depth + 1);
    }
    if (value is List) {
      final reasons = <String>[];
      for (final item in value.take(3)) {
        if (item is! Map || item['msg'] is! String) continue;
        final message = _redactReason(item['msg'] as String);
        if (message.isEmpty) continue;
        final loc = item['loc'];
        final path = loc is List
            ? loc
                  .take(8)
                  .where(
                    (part) =>
                        part is int ||
                        (part is String &&
                            RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,63}$')
                                .hasMatch(part)),
                  )
                  .join('.')
            : '';
        reasons.add(path.isEmpty ? message : '$path: $message');
      }
      return _redactReason(reasons.join('; '));
    }
    return '';
  }

  static String _redactReason(String text) {
    var safe = text.length > 8192 ? text.substring(0, 8192) : text;
    if (RegExp(
      r'<\s*(?:!doctype|html|body)',
      caseSensitive: false,
    ).hasMatch(safe)) {
      return '';
    }
    safe = safe
        .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ')
        .replaceAll(
          RegExp(r'\bBearer\s+[^\s,;]+', caseSensitive: false),
          'Bearer [REDACTED]',
        )
        .replaceAll(
          RegExp(r'\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\b'),
          '[REDACTED]',
        )
        .replaceAll(
          RegExp(
            r'''["']?\b(?:authorization|(?:access_|refresh_)?token|password|secret|api[_-]?key|cookie|latitude|longitude|lat|lon|lng)\b["']?\s*[:=]\s*(?:"[^"]*"|'[^']*'|[^\s,;]+)''',
            caseSensitive: false,
          ),
          '[REDACTED]',
        )
        .replaceAll(
          RegExp(r'https?://[^\s]+', caseSensitive: false),
          '[REDACTED]',
        )
        .replaceAll(RegExp(r'\b[^\s@]+@[^\s@]+\.[^\s@]+\b'), '[REDACTED]')
        .replaceAll(RegExp(r'[-+]?\b\d{1,3}\.\d{4,}\b'), '[REDACTED]')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return safe.length <= 400 ? safe : '${safe.substring(0, 399)}…';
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
