import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../data/datasources/local/app_database.dart';
import '../data/repositories_impl/sensor_repository.dart';
import '../data/services/chunk_stream_builder.dart';
import '../data/services/telemetry_buffer.dart';
import '../domain/models/sensor_reading.dart';
import '../env.dart';
import '../infrastructure/native/sensor_bridge.dart';
import 'database_provider.dart';
import 'sync_provider.dart';

class TripMetrics {
  final int elapsedSeconds;
  final double distanceKm;
  final double estimatedSavingsRub;
  final int bumpCount;
  final bool gpsLocked;

  const TripMetrics({
    this.elapsedSeconds = 0,
    this.distanceKm = 0,
    this.estimatedSavingsRub = 0,
    this.bumpCount = 0,
    this.gpsLocked = false,
  });
}

enum RecordingPhase { idle, collecting, stopping, saveFailed }

class RecordingState {
  final String? sessionId;
  final String? userId;
  final RecordingPhase phase;
  bool get isRecording => phase == RecordingPhase.collecting;
  final bool isBusy;
  final String? error;
  final TripMetrics metrics;

  const RecordingState({
    this.sessionId,
    this.userId,
    bool isRecording = false,
    RecordingPhase? phase,
    this.isBusy = false,
    this.error,
    this.metrics = const TripMetrics(),
  }) : phase =
           phase ??
           (isRecording ? RecordingPhase.collecting : RecordingPhase.idle);
}

abstract class RecordingWakeLock {
  Future<void> setEnabled(bool enabled);
}

class PlatformRecordingWakeLock implements RecordingWakeLock {
  @override
  Future<void> setEnabled(bool enabled) async {
    try {
      await WakelockPlus.toggle(enable: enabled);
    } on MissingPluginException {
      // Unsupported desktop/test targets must still be able to record.
    } on PlatformException catch (error) {
      // Debug-only and type-only: never echo the plugin payload.
      if (kDebugMode) debugPrint('Wakelock unavailable: ${error.runtimeType}');
    }
  }
}

final recordingWakeLockProvider = Provider<RecordingWakeLock>(
  (ref) => PlatformRecordingWakeLock(),
);
final sensorBridgeProvider = Provider<SensorBridge>((ref) => SensorBridge());
final recordingClockProvider = Provider<int Function()>(
  (ref) =>
      () => DateTime.now().millisecondsSinceEpoch,
);
final recordingSessionProvider =
    NotifierProvider<RecordingSessionController, RecordingState>(
      RecordingSessionController.new,
    );

/// Injected so a recording test without sync providers stays offline-only.
typedef TripCommittedSync = Future<void> Function(Ref ref);

final tripCommittedSyncProvider = Provider<TripCommittedSync>((ref) {
  return (ref) async {
    final engine = await ref.read(offlineSyncEngineProvider.future);
    await engine?.sync();
  };
});

/// Fire the post-commit upload attempt without waiting for it.
Future<void> syncAfterTripCommit(Ref ref) async {
  await ref.read(tripCommittedSyncProvider)(ref);
}

class RecordingSessionController extends Notifier<RecordingState> {
  SensorRepository? _repository;
  AppDatabase? _database;
  RecordingWakeLock? _wakeLock;
  Timer? _ticker;
  Future<void> _queue = Future.value();
  Future<void> _checkpoint = Future.value();
  late int Function() _now;
  int _segmentStartMs = 0;
  int _elapsedBaseMs = 0;
  int? _lastGpsTs;
  int? _lastBumpTs;
  GpsPoint? _previousGps;
  double _distanceKm = 0;
  int _bumps = 0;
  bool _recovered = false;
  int? _stoppedAtMs;
  bool _sensorsDrained = false;

  @override
  RecordingState build() {
    _now = ref.read(recordingClockProvider);
    ref.onDispose(() {
      _ticker?.cancel();
      _repository?.dispose();
      final wakeLock = _wakeLock;
      if (wakeLock != null) unawaited(wakeLock.setEnabled(false));
    });
    return const RecordingState();
  }

  Future<T> _serialize<T>(Future<T> Function() action) {
    final operation = _queue.then((_) => action());
    _queue = operation.then<void>(
      (_) {},
      onError: (Object e, StackTrace st) {},
    );
    return operation;
  }

  Future<String> startTrip({
    required String userId,
    required String carId,
    ActiveTripRow? recovered,
  }) => _serialize(() async {
    try {
      return await _startTrip(
        userId: userId,
        carId: carId,
        recovered: recovered,
      );
    } catch (error) {
      if (state.sessionId == null) {
        state = RecordingState(error: 'Не удалось начать запись: $error');
      }
      rethrow;
    }
  });

  Future<String> _startTrip({
    required String userId,
    required String carId,
    ActiveTripRow? recovered,
  }) async {
    if (userId.isEmpty || carId.isEmpty) {
      throw ArgumentError('Owner and vehicle are required');
    }
    if (state.sessionId != null) {
      if (state.userId == userId && state.isRecording) return state.sessionId!;
      throw StateError('Finish the current recording first');
    }
    state = RecordingState(userId: userId, isBusy: true);
    final database = await ref.read(appDatabaseProvider.future);
    _database = database;
    _wakeLock = ref.read(recordingWakeLockProvider);
    final now = _now();
    ActiveTripRow trip;
    if (recovered != null) {
      final persisted = await database.getActiveTrip(
        recovered.sessionId,
        userId: userId,
      );
      if (persisted == null) {
        throw StateError('Recovered trip not found for owner');
      }
      trip = persisted;
    } else {
      // Freeze a schema-valid VehicleProfile at start time. It travels
      // active_trip → pending_trips → POST /v2/trips, so the
      // wire never receives `{}` or local-only UI columns.
      final vehicle = await database.getVehicleProfile(userId);
      final snapshot = ChunkStreamBuilder.vehicleSnapshotFor(
        vehicle,
        carId: carId,
        owner: userId,
      );
      trip = ActiveTripRow(
        sessionId: const Uuid().v4(),
        userId: userId,
        carId: snapshot['vehicle_id'] as String,
        startedAtMs: now,
        startedAtWallMs: now,
        accumulatedActiveMs: 0,
        lastCheckpointMs: now,
        liveDistanceKm: 0,
        liveHarshStarts: 0,
        liveHarshBrakes: 0,
        liveBumpsCount: 0,
        createdAt: now,
        vehicleSnapshot: jsonEncode(snapshot),
      );
      await database.insertActiveTrip(trip);
    }
    _recovered = recovered != null;
    _stoppedAtMs = null;
    _sensorsDrained = false;
    _distanceKm = 0;
    _bumps = 0;
    _previousGps = null;
    _lastGpsTs = null;
    _lastBumpTs = null;
    _segmentStartMs = now;
    final chunks = await database.getChunksForTrip(
      trip.sessionId,
      userId: userId,
    );
    _elapsedBaseMs = chunks.isEmpty
        ? 0
        : math.max(0, chunks.last.maxTimestampMs - trip.startedAtMs);
    // Reconstruct metrics from durable samples, never from a possibly newer UI checkpoint.
    for (final chunk in chunks) {
      _applySamples(
        SensorEvent.fromMap({
          'session_id': trip.sessionId,
          'gps': jsonDecode(chunk.gpsSamples),
          'motion': jsonDecode(chunk.motionSamples),
          'batchTimestampMs': chunk.maxTimestampMs,
        }),
      );
    }
    _previousGps = null; // Never integrate across an interrupted segment.
    state = RecordingState(
      sessionId: trip.sessionId,
      userId: userId,
      isBusy: true,
      metrics: _metrics(),
    );
    final buffer = TelemetryBuffer(
      database,
      userId: userId,
      initialSequence: chunks.length,
      onError: _recordError,
    );
    _repository = SensorRepository(
      bridge: ref.read(sensorBridgeProvider),
      buffer: buffer,
      onEvent: _onEvent,
      onError: _recordError,
    );
    try {
      await _wakeLock!.setEnabled(true);
      await _repository!.startListening(trip.sessionId);
      state = RecordingState(
        sessionId: trip.sessionId,
        userId: userId,
        isRecording: true,
        metrics: _metrics(),
      );
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (ref.mounted && state.isRecording) {
          state = RecordingState(
            sessionId: state.sessionId,
            userId: state.userId,
            isRecording: true,
            isBusy: state.isBusy,
            error: state.error,
            metrics: _metrics(),
          );
        }
      });
      return trip.sessionId;
    } catch (error) {
      await _wakeLock!.setEnabled(false);
      _repository?.dispose();
      _repository = null;
      // Keep the active row/chunks recoverable after a partially successful start.
      state = RecordingState(error: 'Не удалось начать запись: $error');
      rethrow;
    }
  }

  TripMetrics _metrics() => TripMetrics(
    elapsedSeconds:
        math.max(
          0,
          _elapsedBaseMs + (_stoppedAtMs ?? _now()) - _segmentStartMs,
        ) ~/
        1000,
    distanceKm: _distanceKm,
    bumpCount: _bumps,
    gpsLocked:
        _lastGpsTs != null &&
        _now() >= _lastGpsTs! &&
        _now() - _lastGpsTs! <= 10000,
    // Financial benefit requires the server model, not a fabricated local rate.
    estimatedSavingsRub: 0,
  );

  void _applySamples(SensorEvent event) {
    for (final point in event.gpsPoints) {
      final accurate =
          point.accuracyM != null &&
          point.accuracyM!.isFinite &&
          point.accuracyM! >= 0 &&
          point.accuracyM! <= 25 &&
          point.latitude.isFinite &&
          point.longitude.isFinite &&
          point.latitude.abs() <= 90 &&
          point.longitude.abs() <= 180;
      if (!accurate || point.timestampMs > _now() + 1000) continue;
      if (_lastGpsTs != null && point.timestampMs <= _lastGpsTs!) continue;
      _lastGpsTs = point.timestampMs;
      final previous = _previousGps;
      final speed = point.speedMps;
      if (previous != null &&
          speed != null &&
          speed.isFinite &&
          speed >= 0.8 &&
          speed <= 80) {
        final dt = (point.timestampMs - previous.timestampMs) / 1000;
        final previousSpeed = previous.speedMps;
        if (dt > 0 &&
            dt <= 10 &&
            previousSpeed != null &&
            previousSpeed.isFinite &&
            previousSpeed >= 0.8 &&
            previousSpeed <= 80) {
          _distanceKm += (previousSpeed + speed) / 2 * dt / 1000;
        }
      }
      _previousGps = point;
    }
    for (final point in event.motionPoints) {
      if (point.accelerationIncludesGravity ||
          point.az == null ||
          !point.az!.isFinite) {
        continue;
      }
      if (point.az!.abs() >= 12 &&
          (_lastBumpTs == null || point.timestampMs - _lastBumpTs! >= 1000)) {
        _lastBumpTs = point.timestampMs;
        _bumps++;
      }
    }
  }

  void _onEvent(SensorEvent event) {
    _applySamples(event);
    if (!ref.mounted || state.sessionId != event.sessionId) return;
    state = RecordingState(
      sessionId: state.sessionId,
      userId: state.userId,
      phase: state.phase,
      isBusy: state.isBusy,
      error: state.error,
      metrics: _metrics(),
    );
    final id = state.sessionId!;
    final owner = state.userId!;
    final metrics = state.metrics;
    _checkpoint = _checkpoint
        .then(
          (_) => _database!.updateActiveTrip(
            {
              'live_distance_km': metrics.distanceKm,
              'live_bumps_count': metrics.bumpCount,
              'accumulated_active_ms': metrics.elapsedSeconds * 1000,
            },
            id,
            userId: owner,
          ),
        )
        .catchError((Object e) {
          _recordError(e);
        });
  }

  void _recordError(Object error) {
    if (!ref.mounted) return;
    state = RecordingState(
      sessionId: state.sessionId,
      userId: state.userId,
      phase: state.phase,
      isBusy: state.isBusy,
      metrics: state.metrics,
      error: 'Ошибка записи: $error',
    );
  }

  Future<String?> stopTrip() => _serialize(() async {
    final id = state.sessionId;
    final owner = state.userId;
    if (id == null || owner == null) return null;
    _stoppedAtMs ??= _now();
    _ticker?.cancel();
    state = RecordingState(
      sessionId: id,
      userId: owner,
      phase: RecordingPhase.stopping,
      isBusy: true,
      metrics: _metrics(),
    );
    try {
      if (!_sensorsDrained) {
        await _repository!.stopListening();
        _sensorsDrained = true;
      }
      await _wakeLock!.setEnabled(false);
      await _checkpoint;
      await _database!.finalizeActiveTripToPending(
        sessionId: id,
        userId: owner,
        endReason: 'user',
        endedAtMs: _recovered ? null : _stoppedAtMs,
      );
      _repository?.dispose();
      _repository = null;
      state = const RecordingState();
      // The trip is now durable in pending_trips: try to upload it right away
      // (non-blocking; the engine keeps the queue if the network is down).
      unawaited(
        syncAfterTripCommit(ref).catchError((Object error) {
          // Type only — a DioException may carry request URLs and headers.
          if (kDebugMode) {
            debugPrint('Immediate sync skipped: ${error.runtimeType}');
          }
        }),
      );
      return id;
    } catch (error) {
      state = RecordingState(
        sessionId: id,
        userId: owner,
        phase: RecordingPhase.saveFailed,
        metrics: _metrics(),
        error: 'Не удалось сохранить поездку: $error',
      );
      rethrow;
    }
  });

  /// Wait for in-flight start/stop operations before releasing an auth session.
  Future<void> stopForAuthChange() async {
    await stopTrip();
  }

  Future<void> simulateBump() async {
    if (!AppEnvironment.enableDemoSimulator ||
        !state.isRecording ||
        state.isBusy) {
      return;
    }
    final now = _now();
    await _repository!.injectEvent(
      SensorEvent(
        sessionId: state.sessionId,
        gpsPoints: const [],
        telemetryPoints: const [],
        batchTimestampMs: now,
        motionPoints: [
          MotionPoint(
            timestampMs: now,
            az: 15,
            accelerationIncludesGravity: false,
          ),
        ],
      ),
    );
  }
}
