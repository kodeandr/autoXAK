import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/data/datasources/local/app_database.dart';
import 'package:mobile/data/repositories_impl/sensor_repository.dart';
import 'package:mobile/data/services/telemetry_buffer.dart';
import 'package:mobile/domain/models/sensor_reading.dart';
import 'package:mobile/env.dart';
import 'package:mobile/infrastructure/native/sensor_bridge.dart';
import 'package:mobile/providers/database_provider.dart';
import 'package:mobile/providers/recording_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _owner = 'recording-owner';
const _otherOwner = 'other-owner';
const _epoch = 1700000000000;

GpsPoint _gps(int timestamp, {double speed = 0, double? accuracy = 5}) =>
    GpsPoint(
      timestampMs: timestamp,
      latitude: 55.7558,
      longitude: 37.6173,
      speedMps: speed,
      accuracyM: accuracy,
      speedSource: 'gps',
    );

SensorEvent _batch(
  String? sessionId,
  int timestamp, {
  List<GpsPoint> gps = const [],
  List<MotionPoint> motion = const [],
  bool isFinal = false,
}) => SensorEvent(
  sessionId: sessionId,
  gpsPoints: gps,
  motionPoints: motion,
  telemetryPoints: const [],
  batchTimestampMs: timestamp,
  isFinal: isFinal,
);

ActiveTripRow _active(String id, {String owner = _owner, int start = _epoch}) =>
    ActiveTripRow(
      sessionId: id,
      userId: owner,
      carId: 'car-$owner',
      startedAtMs: start,
      startedAtWallMs: start,
      accumulatedActiveMs: 0,
      lastCheckpointMs: start,
      liveDistanceKm: 0,
      liveHarshStarts: 0,
      liveHarshBrakes: 0,
      liveBumpsCount: 0,
      createdAt: start,
    );

/// A synchronous broadcast stream deliberately drops startup data if the
/// repository calls native start before subscribing. Native stop acknowledges
/// immediately, but its actual final batch arrives on a later timer turn.
class _NativeBridge extends SensorBridge {
  _NativeBridge({required this.now}) {
    _events = StreamController<SensorEvent>.broadcast(
      sync: true,
      onListen: () {
        listenCount++;
      },
      onCancel: () {
        cancelCount++;
      },
    );
  }

  final int Function() now;
  late final StreamController<SensorEvent> _events;
  final List<Timer> _timers = [];
  final List<bool> listenerPresentAtStart = [];
  final List<String> startedSessions = [];
  List<SensorEvent> Function(String id)? startup;
  List<SensorEvent> Function(String id)? beforeFinal;
  SensorEvent Function(String id)? finalBatch;
  int listenCount = 0;
  int cancelCount = 0;
  int finalBatchCount = 0;
  int stopCount = 0;
  Duration finalBatchDelay = const Duration(milliseconds: 20);
  String? _sessionId;

  @override
  Stream<SensorEvent> get sensorEventStream => _events.stream;

  void emit(SensorEvent event) => _events.add(event);

  @override
  Future<void> startRecording({required String sessionId}) async {
    listenerPresentAtStart.add(_events.hasListener);
    startedSessions.add(sessionId);
    _sessionId = sessionId;
    for (final event
        in startup?.call(sessionId) ?? [_batch(sessionId, now())]) {
      emit(event);
    }
  }

  @override
  Future<void> stopRecording() async {
    stopCount++;
    final id = _sessionId!;
    for (final event in beforeFinal?.call(id) ?? <SensorEvent>[]) {
      emit(event);
    }
    _timers.add(
      Timer(finalBatchDelay, () {
        finalBatchCount++;
        emit(finalBatch?.call(id) ?? _batch(id, now(), isFinal: true));
      }),
    );
  }

  @override
  void dispose() {
    // Reusable native service: repository disposal must not destroy the fake
    // between start/stop cycles. The test owns and closes it explicitly.
  }

  Future<void> close() async {
    for (final timer in _timers) {
      timer.cancel();
    }
    await _events.close();
  }
}

class _WakeLock implements RecordingWakeLock {
  final List<bool> changes = [];

  @override
  Future<void> setEnabled(bool enabled) async {
    changes.add(enabled);
  }
}

Future<void> _eventually(bool Function() ready) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!ready()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for the recording pipeline');
    }
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

List<dynamic> _samples(Iterable<String?> encoded) => [
  for (final value in encoded) ...(jsonDecode(value ?? '[]') as List),
];

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('real SQLite telemetry ingestion', () {
    late AppDatabase db;

    setUp(() async {
      db = await AppDatabase.open(customDbPath: ':memory:');
    });

    tearDown(() async {
      await db.close();
    });

    test(
      'oversized mixed batches are bounded and preserve every point',
      () async {
        const id = 'oversized';
        await db.insertActiveTrip(_active(id));
        final buffer = TelemetryBuffer(db, userId: _owner, initialSequence: 0);
        addTearDown(buffer.stopFlushTimer);
        final gps = List.generate(501, (i) => _gps(_epoch + i * 1000));
        final motion = List.generate(
          500,
          (i) => MotionPoint(
            timestampMs: _epoch + i * 20,
            az: i.toDouble(),
            accelerationIncludesGravity: true,
          ),
        );
        const telemetry = TelemetryPoint(t: 503, speed: 7);

        await buffer.addBatch(
          id,
          gps: gps,
          motion: motion,
          telemetry: [telemetry],
        );
        expect(await db.countChunksForTrip(id, userId: _owner), 2);
        expect(buffer.pendingMotionCount + buffer.pendingTelemetryCount, 2);
        await buffer.flush(id);
        await buffer.drained;

        final chunks = await db.getChunksForTrip(id, userId: _owner);
        expect(chunks.map((c) => c.sequence), [0, 1, 2]);
        expect(chunks.map((c) => c.pointCount), [500, 500, 2]);
        expect(
          _samples(chunks.map((c) => c.gpsSamples)),
          gps.map((p) => p.toJson()).toList(),
        );
        expect(
          _samples(chunks.map((c) => c.motionSamples)),
          motion.map((p) => p.toJson()).toList(),
        );
        expect(_samples(chunks.map((c) => c.telemetryStream)), [
          telemetry.toJson(),
        ]);
        expect(chunks.last.maxTimestampMs, _epoch + 503000);
        expect(buffer.nextSequence, 3);
        expect(buffer.pendingGpsCount, 0);
        expect(buffer.pendingMotionCount, 0);
        expect(buffer.pendingTelemetryCount, 0);
        expect(
          (await db.getActiveTrip(id, userId: _owner))!.lastSampleTsMs,
          _epoch + 503000,
        );
      },
    );

    test(
      'failed SQLite writes retain the batch and sequence for retry',
      () async {
        const id = 'retry';
        await db.insertActiveTrip(_active(id));
        final sqlite = await db.db;
        await sqlite.execute('''
        CREATE TRIGGER reject_chunk BEFORE INSERT ON active_trip_chunks
        BEGIN SELECT RAISE(ABORT, 'injected chunk failure'); END
      ''');
        final buffer = TelemetryBuffer(db, userId: _owner, initialSequence: 0);
        addTearDown(buffer.stopFlushTimer);
        final points = List.generate(500, (i) => _gps(_epoch + i));

        await expectLater(
          buffer.addBatch(id, gps: points),
          throwsA(isA<DatabaseException>()),
        );
        expect(await db.countChunksForTrip(id, userId: _owner), 0);
        expect(
          (await db.getActiveTrip(id, userId: _owner))!.lastSampleTsMs,
          isNull,
        );
        expect(buffer.pendingGpsCount, 500);
        expect(buffer.nextSequence, 0);

        await sqlite.execute('DROP TRIGGER reject_chunk');
        await buffer.flush(id);
        final chunks = await db.getChunksForTrip(id, userId: _owner);
        expect(chunks.single.sequence, 0);
        expect(chunks.single.pointCount, 500);
        expect(
          jsonDecode(chunks.single.gpsSamples),
          points.map((p) => p.toJson()).toList(),
        );
        expect(buffer.pendingGpsCount, 0);
        expect(buffer.nextSequence, 1);
      },
    );

    test('subscribes before native start and drains only its delayed final batch', () async {
      const id = 'owned-session';
      const foreignId = 'other-owners-session';
      await db.insertActiveTrip(_active(id));
      await db.insertActiveTrip(_active(foreignId, owner: _otherOwner));
      final bridge = _NativeBridge(now: () => _epoch + 1000);
      final first = _gps(_epoch, speed: 10);
      final last = _gps(_epoch + 1000, speed: 12);
      bridge.startup = (session) => [
        _batch(session, _epoch, gps: [first]),
      ];
      // SensorEvent's ownership discriminator is sessionId, not a user field.
      // This first foreign final must neither be ingested nor finish our stop.
      bridge.beforeFinal = (_) => [
        _batch(
          foreignId,
          _epoch + 9000,
          gps: [_gps(_epoch + 9000, speed: 70)],
          isFinal: true,
        ),
        _batch(
          'old-session',
          _epoch + 8000,
          gps: [_gps(_epoch + 8000, speed: 60)],
          isFinal: true,
        ),
        _batch(
          null,
          _epoch + 7000,
          gps: [_gps(_epoch + 7000, speed: 50)],
          isFinal: true,
        ),
      ];
      bridge.finalBatch = (session) =>
          _batch(session, _epoch + 1000, gps: [last], isFinal: true);
      final seen = <SensorEvent>[];
      final errors = <Object>[];
      final buffer = TelemetryBuffer(db, userId: _owner, initialSequence: 0);
      final repository = SensorRepository(
        bridge: bridge,
        buffer: buffer,
        onEvent: seen.add,
        onError: errors.add,
        finalBatchTimeout: const Duration(seconds: 1),
      );
      addTearDown(() async {
        repository.dispose();
        await bridge.close();
      });

      await repository.startListening(id);
      await _eventually(() => seen.length == 1);
      expect(bridge.listenerPresentAtStart, [true]);
      expect(bridge.listenCount, 1);
      expect(seen.single.gpsPoints.single.timestampMs, _epoch);

      await repository.stopListening();
      expect(bridge.finalBatchCount, 1);
      expect(bridge.cancelCount, 1);
      expect(seen.map((e) => e.sessionId), [id, id]);
      expect(seen.last.isFinal, isTrue);
      expect(errors, isEmpty);
      final chunks = await db.getChunksForTrip(id, userId: _owner);
      expect(chunks.single.pointCount, 2);
      expect(jsonDecode(chunks.single.gpsSamples), [
        first.toJson(),
        last.toJson(),
      ]);
      expect(chunks.single.maxTimestampMs, _epoch + 1000);
      expect(
        await db.getChunksForTrip(foreignId, userId: _otherOwner),
        isEmpty,
      );
      expect(await db.getChunksForTrip(id, userId: _otherOwner), isEmpty);

      // Late callbacks after stop must not reopen the buffer or alter storage.
      bridge.emit(_batch(id, _epoch + 2000, gps: [_gps(_epoch + 2000)]));
      await Future<void>.delayed(Duration.zero);
      expect(
        (await db.getChunksForTrip(id, userId: _owner)).single.pointCount,
        2,
      );
    });
    test(
      'missing final ack retains subscription and tail for stop retry',
      () async {
        const id = 'late-final';
        await db.insertActiveTrip(_active(id));
        final bridge = _NativeBridge(now: () => _epoch + 1000);
        bridge.startup = (id) => [
          _batch(id, _epoch, gps: [_gps(_epoch)]),
        ];
        bridge.finalBatchDelay = const Duration(milliseconds: 80);
        bridge.finalBatch = (id) => _batch(
          id,
          _epoch + 1000,
          gps: [_gps(_epoch + 1000)],
          isFinal: true,
        );
        final buffer = TelemetryBuffer(db, userId: _owner);
        final seen = <SensorEvent>[];
        final repository = SensorRepository(
          bridge: bridge,
          buffer: buffer,
          onEvent: seen.add,
          finalBatchTimeout: const Duration(milliseconds: 10),
        );
        addTearDown(() async {
          repository.dispose();
          await bridge.close();
        });
        await repository.startListening(id);
        await _eventually(() => seen.isNotEmpty);

        await expectLater(
          repository.stopListening(),
          throwsA(isA<TimeoutException>()),
        );
        expect(bridge.cancelCount, 0);
        expect(buffer.pendingGpsCount, 1);
        expect(await db.getActiveTrip(id, userId: _owner), isNotNull);
        expect(await db.getPendingTrip(id, userId: _owner), isNull);
        await _eventually(() => seen.any((event) => event.isFinal));
        await repository.stopListening();

        expect(bridge.stopCount, 1);
        expect(bridge.cancelCount, 1);
        expect(buffer.pendingGpsCount, 0);
        final chunks = await db.getChunksForTrip(id, userId: _owner);
        expect(_samples(chunks.map((chunk) => chunk.gpsSamples)), [
          _gps(_epoch).toJson(),
          _gps(_epoch + 1000).toJson(),
        ]);
      },
    );

    test(
      'overlapping adds and flushes preserve every arriving point exactly once',
      () async {
        const id = 'overlapping';
        await db.insertActiveTrip(_active(id));
        final buffer = TelemetryBuffer(db, userId: _owner);
        final writes = <Future<void>>[];
        for (var i = 0; i < 1100; i++) {
          writes.add(buffer.addBatch(id, gps: [_gps(_epoch + i)]));
          if (i % 17 == 0) writes.add(buffer.flush(id));
        }
        await Future.wait(writes);
        await buffer.flush(id);
        final chunks = await db.getChunksForTrip(id, userId: _owner);
        final timestamps = _samples(chunks.map((c) => c.gpsSamples))
            .map((p) => (p as Map)['timestamp_ms'])
            .toList();
        expect(timestamps, List.generate(1100, (i) => _epoch + i));
        expect(chunks.every((c) => c.pointCount <= 500), isTrue);
        expect(
          chunks.map((c) => c.sequence),
          List.generate(chunks.length, (i) => i),
        );
        expect(buffer.pendingGpsCount, 0);
      },
    );
  });

  group('RecordingSessionController with real persistence', () {
    late AppDatabase db;
    late _NativeBridge bridge;
    late _WakeLock wakeLock;
    late ProviderContainer container;
    late RecordingSessionController controller;
    late int now;

    RecordingState state() => container.read(recordingSessionProvider);

    setUp(() async {
      now = _epoch;
      db = await AppDatabase.open(customDbPath: ':memory:');
      bridge = _NativeBridge(now: () => now);
      wakeLock = _WakeLock();
      container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => db),
          sensorBridgeProvider.overrideWithValue(bridge),
          recordingWakeLockProvider.overrideWithValue(wakeLock),
          recordingClockProvider.overrideWithValue(() => now),
        ],
      );
      controller = container.read(recordingSessionProvider.notifier);
    });

    tearDown(() async {
      container.dispose();
      await bridge.close();
      await db.close();
    });

    test(
      'failed start leaves existing durable trip recoverable and UI unlocked',
      () async {
        await db.insertActiveTrip(_active('already-persisted'));
        await expectLater(
          controller.startTrip(userId: _owner, carId: 'car'),
          throwsStateError,
        );
        expect(state().isBusy, isFalse);
        expect(state().isRecording, isFalse);
        expect(state().error, contains('Не удалось начать запись'));
        expect(
          (await db.getAnyActiveTrip(_owner))!.sessionId,
          'already-persisted',
        );
        expect(bridge.startedSessions, isEmpty);
        final recovered = await db.getAnyActiveTrip(_owner);
        expect(
          await controller.startTrip(
            userId: _owner,
            carId: 'car',
            recovered: recovered,
          ),
          'already-persisted',
        );
        await controller.stopTrip();
      },
    );

    test(
      'simulator uses durable native ingestion in dev and is inert in prod',
      () async {
        final id = await controller.startTrip(userId: _owner, carId: 'car');
        await controller.simulateBump();
        expect(
          state().metrics.bumpCount,
          AppEnvironment.enableDemoSimulator ? 1 : 0,
        );
        await controller.stopTrip();
        final chunks = await db.getPendingChunksForTrip(id, userId: _owner);
        final motion = _samples(chunks.map((c) => c.motionSamples));
        if (AppEnvironment.enableDemoSimulator) {
          expect((motion.single as Map)['az'], 15);
          expect(
            (motion.single as Map)['acceleration_includes_gravity'],
            isFalse,
          );
        } else {
          expect(motion, isEmpty);
        }
      },
    );

    test(
      'wall-clock tick cannot unlock stop while waiting for native final batch',
      () async {
        bridge.finalBatchDelay = const Duration(milliseconds: 1400);
        final id = await controller.startTrip(userId: _owner, carId: 'car');
        final stopping = controller.stopTrip();
        await _eventually(() => state().isBusy);
        await Future<void>.delayed(const Duration(milliseconds: 1100));
        expect(state().isBusy, isTrue);
        expect(state().sessionId, id);
        expect(bridge.finalBatchCount, 0);
        expect(await db.getPendingTrip(id, userId: _owner), isNull);
        expect(await stopping, id);
        expect(bridge.finalBatchCount, 1);
        expect(state().isBusy, isFalse);
      },
    );

    for (final table in ['pending_trips', 'active_trip_chunks']) {
      test(
        'save failure in $table freezes stopped recording and retries persistence',
        () async {
          bridge.startup = (id) => [
            _batch(id, now, gps: [_gps(now)]),
          ];
          final id = await controller.startTrip(userId: _owner, carId: 'car');
          final sqlite = await db.db;
          await sqlite.execute('''
          CREATE TRIGGER reject_save BEFORE INSERT ON $table
          BEGIN SELECT RAISE(ABORT, 'injected save failure'); END
        ''');
          now += 5000;
          final observed = <RecordingState>[];
          final subscription = container.listen(recordingSessionProvider, (
            _,
            next,
          ) {
            observed.add(next);
          });
          addTearDown(subscription.close);

          await expectLater(
            controller.stopTrip(),
            throwsA(isA<DatabaseException>()),
          );
          expect(
            state().isRecording,
            isFalse,
            reason:
                'Native sensors have stopped, only persistence can be retried',
          );
          expect(state().phase, RecordingPhase.saveFailed);
          expect(observed.first.phase, RecordingPhase.stopping);
          expect(state().isBusy, isFalse);
          expect(state().sessionId, id);
          expect(state().error, contains('Не удалось сохранить поездку'));
          expect(observed.every((snapshot) => !snapshot.isRecording), isTrue);
          expect(await db.getActiveTrip(id, userId: _owner), isNotNull);
          expect(await db.getPendingTrip(id, userId: _owner), isNull);
          final elapsed = state().metrics.elapsedSeconds;
          now += 60000;
          await Future<void>.delayed(const Duration(milliseconds: 1100));
          expect(state().metrics.elapsedSeconds, elapsed);
          await expectLater(
            controller.startTrip(userId: _owner, carId: 'car'),
            throwsStateError,
          );
          expect(state().sessionId, id);
          await sqlite.execute('DROP TRIGGER reject_save');

          expect(await controller.stopTrip(), id);
          expect(bridge.stopCount, 1);
          expect(bridge.startedSessions, [id]);
          expect(state().phase, RecordingPhase.idle);
          expect(state().sessionId, isNull);
          final pending = await db.getPendingTrip(id, userId: _owner);
          expect(pending!.endedAtMs, _epoch + 5000);
          final chunks = await db.getPendingChunksForTrip(id, userId: _owner);
          expect(_samples(chunks.map((chunk) => chunk.gpsSamples)), [
            _gps(_epoch).toJson(),
          ]);
        },
      );
    }

    test('late final ack cannot finalize active trip before retry', () async {
      bridge.finalBatchDelay = const Duration(milliseconds: 2150);
      bridge.finalBatch = (id) =>
          _batch(id, now, gps: [_gps(now)], isFinal: true);
      final id = await controller.startTrip(userId: _owner, carId: 'car');
      now += 5000;
      await expectLater(
        controller.stopTrip(),
        throwsA(isA<TimeoutException>()),
      );
      expect(state().isRecording, isFalse);
      expect(await db.getActiveTrip(id, userId: _owner), isNotNull);
      expect(await db.getPendingTrip(id, userId: _owner), isNull);
      expect(bridge.cancelCount, 0);
      await _eventually(() => bridge.finalBatchCount == 1);
      expect(await controller.stopTrip(), id);
      expect(bridge.stopCount, 1);
      final chunks = await db.getPendingChunksForTrip(id, userId: _owner);
      expect(_samples(chunks.map((chunk) => chunk.gpsSamples)), [
        _gps(now).toJson(),
      ]);
    });

    test('stationary time never invents distance or financial savings', () async {
      final id = await controller.startTrip(userId: _owner, carId: 'car');
      expect(state().isRecording, isTrue);
      expect(state().metrics.gpsLocked, isFalse);
      expect(state().metrics.distanceKm, 0);
      expect(state().metrics.estimatedSavingsRub, 0);

      // Real fixes at zero speed are still a GPS lock, not travelled distance.
      now += 30000;
      bridge.emit(_batch(id, now, gps: [_gps(now - 1000), _gps(now)]));
      await _eventually(
        () => state().metrics.elapsedSeconds == 30 && state().metrics.gpsLocked,
      );
      expect(state().metrics.distanceKm, 0);
      expect(state().metrics.estimatedSavingsRub, 0);
      expect(state().metrics.bumpCount, 0);

      expect(await controller.stopTrip(), id);
      final pending = await db.getPendingTrip(id, userId: _owner);
      expect(pending!.status, 'PENDING');
      expect(pending.endedAtMs, _epoch + 30000);
      expect(
        (await db.getPendingChunksForTrip(
          id,
          userId: _owner,
        )).single.gpsSamples,
        jsonEncode([_gps(now - 1000).toJson(), _gps(now).toJson()]),
      );
      expect(wakeLock.changes, [true, false]);
    });

    test('only accurate real fixes lock GPS, integrate motion, and expire', () async {
      bridge.startup = (id) => [
        _batch(id, now, gps: [_gps(now, speed: 10, accuracy: null)]),
      ];
      final id = await controller.startTrip(userId: _owner, carId: 'car');
      expect(state().metrics.gpsLocked, isFalse);
      now += 1000;
      bridge.emit(_batch(id, now, gps: [_gps(now, speed: 10, accuracy: 80)]));
      // Queue a valid fix behind the rejected batches, then wait for its state.
      now += 1000;
      bridge.emit(_batch(id, now, gps: [_gps(now, speed: 10)]));
      await _eventually(() => state().metrics.gpsLocked);
      expect(state().metrics.distanceKm, 0);
      now += 1000;
      bridge.emit(_batch(id, now, gps: [_gps(now, speed: 14)]));
      await _eventually(() => state().metrics.distanceKm > 0);
      // Trapezoidal integration: (10 + 14) / 2 m/s for one second.
      expect(state().metrics.distanceKm, closeTo(0.012, 1e-12));
      expect(state().metrics.estimatedSavingsRub, 0);

      now += 10001;
      bridge.emit(_batch(id, now));
      await _eventually(() => !state().metrics.gpsLocked);
      expect(state().metrics.distanceKm, closeTo(0.012, 1e-12));
      expect(state().metrics.estimatedSavingsRub, 0);
      await controller.stopTrip();
      final chunks = await db.getPendingChunksForTrip(id, userId: _owner);
      // Invalid-for-live-metrics fixes remain raw recording evidence.
      expect(_samples(chunks.map((c) => c.gpsSamples)).length, 4);
    });

    test(
      'three cycles use unique UUIDs and retain each last native point',
      () async {
        bridge.startup = (id) => [
          _batch(id, now, gps: [_gps(now, speed: 10)]),
        ];
        bridge.finalBatch = (id) =>
            _batch(id, now, gps: [_gps(now, speed: 12)], isFinal: true);
        final ids = <String>[];
        final expectedPoints = <String, List<Map<String, dynamic>>>{};
        final uuidV4 = RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        );

        for (var cycle = 0; cycle < 3; cycle++) {
          final start = now;
          final id = await controller.startTrip(userId: _owner, carId: 'car');
          ids.add(id);
          expect(id, matches(uuidV4));
          expect((await db.getAnyActiveTrip(_owner))!.sessionId, id);
          now += 1000;
          expectedPoints[id] = [
            _gps(start, speed: 10).toJson(),
            _gps(now, speed: 12).toJson(),
          ];
          expect(await controller.stopTrip(), id);
          expect(state().isRecording, isFalse);
          expect(state().sessionId, isNull);
          expect(await db.getActiveTrip(id, userId: _owner), isNull);
          // An owner-filtered chunk read alone could hide orphaned active data.
          expect(
            await (await db.db).query(
              'active_trip_chunks',
              where: 'session_id = ?',
              whereArgs: [id],
            ),
            isEmpty,
          );
          now += 10000;
        }

        expect(ids.toSet().length, 3);
        expect(bridge.listenerPresentAtStart, [true, true, true]);
        expect(bridge.finalBatchCount, 3);
        expect(bridge.cancelCount, 3);
        expect(wakeLock.changes, [true, false, true, false, true, false]);
        final pending = await db.getPendingTrips(_owner, statuses: ['PENDING']);
        expect(pending.map((p) => p.sessionId).toSet(), ids.toSet());
        expect(await db.getPendingTrips(_otherOwner), isEmpty);
        for (final id in ids) {
          final trip = await db.getPendingTrip(id, userId: _owner);
          final chunks = await db.getPendingChunksForTrip(id, userId: _owner);
          expect(trip!.endReason, 'user');
          expect(trip.lastSampleTsMs, expectedPoints[id]!.last['timestamp_ms']);
          expect(trip.endedAtMs, trip.lastSampleTsMs);
          expect(chunks.single.sequence, 0);
          expect(jsonDecode(chunks.single.gpsSamples!), expectedPoints[id]);
        }
      },
    );

    test('recovery resumes after durable chunk count without a downtime segment', () async {
      const id = 'recovered-session';
      await db.insertActiveTrip(_active(id));
      for (var sequence = 0; sequence < 2; sequence++) {
        final point = _gps(_epoch + sequence * 1000, speed: 10);
        await db.insertChunk(
          ActiveTripChunkRow(
            sessionId: id,
            sequence: sequence,
            telemetryStream: '[]',
            gpsSamples: jsonEncode([point.toJson()]),
            motionSamples: '[]',
            minTimestampMs: point.timestampMs,
            maxTimestampMs: point.timestampMs,
            pointCount: 1,
            createdAt: point.timestampMs,
          ),
          userId: _owner,
        );
      }
      // A newer UI checkpoint must not create fictitious recovered distance/time.
      await db.updateActiveTrip(
        {'live_distance_km': 999, 'accumulated_active_ms': 999000},
        id,
        userId: _owner,
      );
      final recovered = await db.getActiveTrip(id, userId: _owner);
      now += const Duration(hours: 1).inMilliseconds;
      bridge.startup = (session) => [
        _batch(session, now, gps: [_gps(now, speed: 20)]),
      ];
      bridge.finalBatch = (session) =>
          _batch(session, now, gps: [_gps(now, speed: 20)], isFinal: true);

      expect(
        await controller.startTrip(
          userId: _owner,
          carId: 'car',
          recovered: recovered,
        ),
        id,
      );
      expect(state().metrics.distanceKm, closeTo(0.01, 1e-12));
      expect(state().metrics.elapsedSeconds, 1);
      final motion = List.generate(
        499,
        (i) => MotionPoint(
          timestampMs: now + i,
          az: 0,
          accelerationIncludesGravity: false,
        ),
      );
      bridge.emit(_batch(id, now, motion: motion));
      // The immediate startup GPS + 499 motion samples force the resumed write.
      final deadline = DateTime.now().add(const Duration(seconds: 3));
      while (await db.countChunksForTrip(id, userId: _owner) != 3) {
        if (DateTime.now().isAfter(deadline)) {
          fail('Resumed chunk was not written');
        }
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(
        (await db.getChunksForTrip(id, userId: _owner)).map((c) => c.sequence),
        [0, 1, 2],
      );
      now += 1000;
      final observedMetrics = <TripMetrics>[];
      final subscription = container.listen(recordingSessionProvider, (
        previous,
        next,
      ) {
        if (next.sessionId == id) observedMetrics.add(next.metrics);
      });
      addTearDown(subscription.close);
      await controller.stopTrip();
      expect(observedMetrics.last.distanceKm, closeTo(0.03, 1e-12));
      expect(observedMetrics.last.elapsedSeconds, 2);
      expect(observedMetrics.last.estimatedSavingsRub, 0);

      final chunks = await db.getPendingChunksForTrip(id, userId: _owner);
      expect(chunks.map((c) => c.sequence), [0, 1, 2, 3]);
      expect(
        _samples(chunks.map((c) => c.gpsSamples))
            .map((p) => (p as Map)['timestamp_ms']),
        [_epoch, _epoch + 1000, _epoch + 3600000, _epoch + 3601000],
      );
      expect(
        _samples(chunks.map((c) => c.motionSamples)),
        motion.map((p) => p.toJson()).toList(),
      );
      expect(
        (await db.getPendingTrip(id, userId: _owner))!.lastSampleTsMs,
        _epoch + 3601000,
      );
      expect(await db.getAnyActiveTrip(_owner), isNull);
      expect(await (await db.db).query('active_trip_chunks'), isEmpty);
    });
  });
}
