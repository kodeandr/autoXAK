import 'helpers/test_jwt.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:mobile/data/datasources/local/app_database.dart';
import 'package:mobile/data/datasources/remote/recordings_api.dart';
import 'package:mobile/data/datasources/remote/dio_client.dart';
import 'package:mobile/data/services/chunk_stream_builder.dart';
import 'package:mobile/data/services/crash_recovery_manager.dart';
import 'package:mobile/data/services/offline_sync_engine.dart';
import 'package:mobile/data/services/telemetry_buffer.dart';
import 'package:mobile/domain/models/sensor_reading.dart';

class _GateAdapter implements HttpClientAdapter {
  final entered = Completer<void>();
  final release = Completer<void>();
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (!entered.isCompleted) entered.complete();
    await release.future;
    return ResponseBody.fromString(
      jsonEncode({
        'session_id': (options.data as Map)['session_id'],
        'status': 'RECORDED',
      }),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class MockRecordingsApiV2 extends Mock implements RecordingsApiV2 {}

class MockRecordingsApiV1 extends Mock implements RecordingsApiV1 {}

const _user = 'user-001';
const _car = 'car-001';

Future<AppDatabase> _createTestDb() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  return AppDatabase.open(customDbPath: ':memory:');
}

final _epoch = DateTime.now().millisecondsSinceEpoch;

DioException _dioError(int status, {Object? data, String? retryAfter}) {
  final options = RequestOptions(path: '/api');
  return DioException(
    requestOptions: options,
    response: Response(
      requestOptions: options,
      statusCode: status,
      data: data ?? {'detail': 'error $status'},
      headers: retryAfter == null
          ? null
          : Headers.fromMap({
              'retry-after': [retryAfter],
            }),
    ),
  );
}

String _gpsJson(int startMs, int count, {int stepMs = 1000}) => jsonEncode(
  List.generate(
    count,
    (i) => GpsPoint(
      timestampMs: startMs + i * stepMs,
      latitude: 55.7558 + i * 0.0001,
      longitude: 37.6173 + i * 0.0001,
      speedMps: 10.0 + i % 5,
      accuracyM: 5.0,
      speedSource: 'gps',
    ).toJson(),
  ),
);

String _motionJson(int startMs, int count, {int stepMs = 20}) => jsonEncode(
  List.generate(
    count,
    (i) => MotionPoint(
      timestampMs: startMs + i * stepMs,
      ax: 0.5,
      ay: -0.2,
      az: 9.81,
      gx: 1.0,
      gy: 0.0,
      gz: 0.0,
      accelerationIncludesGravity: true,
      intervalMs: 20.0,
    ).toJson(),
  ),
);

/// Queue a trip with real, self-consistent chunks whose stored hash matches.
Future<PendingTripRow> _queueTrip(
  AppDatabase db, {
  String sessionId = 'trip-001',
  String userId = _user,
  String carId = _car,
  String endReason = 'user',
  String? vehicleSnapshot,
  int chunkCount = 3,
  int motionPerChunk = 40,
  int gpsPerChunk = 5,
  bool corruptHash = false,
}) async {
  final startedAt = _epoch - 120000;
  final endedAt = _epoch;
  final trip = PendingTripRow(
    sessionId: sessionId,
    userId: userId,
    carId: carId,
    startedAtMs: startedAt,
    endedAtMs: endedAt,
    createdAt: endedAt,
    endReason: endReason,
    status: 'PENDING',
    uploadAttempts: 0,
    vehicleSnapshot: vehicleSnapshot,
  );
  await db.insertPendingTrip(trip);
  for (var sequence = 0; sequence < chunkCount; sequence++) {
    final chunkStart = startedAt + sequence * 2000;
    final gpsJson = _gpsJson(chunkStart, gpsPerChunk);
    final motionJson = _motionJson(chunkStart, motionPerChunk);
    await db.insertPendingChunk(
      PendingChunkRow(
        sessionId: sessionId,
        sequence: sequence,
        payloadHash: corruptHash && sequence == 0
            ? 'deadbeef' * 8
            : ChunkStreamBuilder.hashChunk(gpsJson, motionJson),
        gpsSamples: gpsJson,
        motionSamples: motionJson,
        minTimestampMs: chunkStart,
        maxTimestampMs: chunkStart + 5000,
        createdAt: endedAt,
        status: 'PENDING',
      ),
      userId: userId,
    );
  }
  return trip;
}

void _stubHappyPath(MockRecordingsApiV2 apiV2, MockRecordingsApiV1 apiV1) {
  when(() => apiV2.putVehicle(any()))
      .thenAnswer((_) async => {'vehicle': <String, dynamic>{}});
  when(
    () => apiV2.createTrip(
      tripId: any(named: 'tripId'),
      startedAtMs: any(named: 'startedAtMs'),
      vehicle: any(named: 'vehicle'),
      device: any(named: 'device'),
    ),
  ).thenAnswer((_) async => {'trip_id': 'trip', 'status': 'recording'});
  when(
    () => apiV2.uploadChunk(
      tripId: any(named: 'tripId'),
      sequence: any(named: 'sequence'),
      payload: any(named: 'payload'),
    ),
  ).thenAnswer((_) async => {'status': 'stored', 'duplicate': false});
  when(
    () => apiV2.completeTrip(
      tripId: any(named: 'tripId'),
      endedAtMs: any(named: 'endedAtMs'),
      chunkCount: any(named: 'chunkCount'),
      endReason: any(named: 'endReason'),
    ),
  ).thenAnswer((_) async => {'trip_id': 'trip', 'status': 'completed'});
  when(
    () => apiV1.submitSession(
      sessionId: any(named: 'sessionId'),
      userId: any(named: 'userId'),
      carId: any(named: 'carId'),
      telemetryStream: any(named: 'telemetryStream'),
      rawRecording: any(named: 'rawRecording'),
    ),
  ).thenAnswer(
    (invocation) async => {
      'session_id': invocation.namedArguments[#sessionId],
      'status': 'PROCESSED',
      'distance_km': 5.2,
    },
  );
}

void main() {
  group('TelemetryBuffer', () {
    late AppDatabase db;

    setUp(() async => db = await _createTestDb());
    tearDown(() async => db.close());

    test('flush creates immutable chunk on 500 points', () async {
      final buffer = TelemetryBuffer(db, userId: _user);
      const sessionId = 'test-session-123';
      await db.insertActiveTrip(_active(sessionId));

      for (var i = 0; i < 250; i++) {
        await buffer.addMotionPoint(
          sessionId,
          MotionPoint(
            timestampMs: 1000000 + i * 20,
            ax: 1.0,
            ay: 2.0,
            az: 10.0,
            accelerationIncludesGravity: true,
            intervalMs: 20.0,
          ),
        );
      }
      for (var i = 0; i < 250; i++) {
        await buffer.addGpsPoint(
          sessionId,
          GpsPoint(
            timestampMs: 1000000 + i * 1000,
            latitude: 37.7749 + i * 0.001,
            longitude: -122.4194 + i * 0.001,
            speedMps: 10.0,
            accuracyM: 5.0,
            speedSource: 'gps',
          ),
        );
      }

      final chunks = await db.getChunksForTrip(sessionId, userId: _user);
      expect(chunks.length, 1);
      expect(chunks[0].pointCount, 500);
      expect(chunks[0].sequence, 0);
    });

    test('sequence counter increments across flushes', () async {
      final buffer = TelemetryBuffer(db, userId: _user);
      const sessionId = 'test-session-456';
      await db.insertActiveTrip(_active(sessionId));

      for (var i = 0; i < 250; i++) {
        await buffer.addMotionPoint(
          sessionId,
          MotionPoint(
            timestampMs: 1000000 + i * 20,
            ax: 1.0,
            ay: 2.0,
            az: 10.0,
            accelerationIncludesGravity: true,
          ),
        );
      }
      for (var i = 0; i < 250; i++) {
        await buffer.addGpsPoint(
          sessionId,
          GpsPoint(
            timestampMs: 1000000 + i * 1000,
            latitude: 37.7749,
            longitude: -122.4194,
            speedSource: 'gps',
          ),
        );
      }
      for (var i = 0; i < 100; i++) {
        await buffer.addMotionPoint(
          sessionId,
          MotionPoint(
            timestampMs: 2000000 + i * 20,
            ax: 1.0,
            ay: 2.0,
            az: 10.0,
            accelerationIncludesGravity: true,
          ),
        );
      }
      await buffer.flush(sessionId);

      final chunks = await db.getChunksForTrip(sessionId, userId: _user);
      expect(chunks.map((c) => c.sequence), [0, 1]);
    });
  });

  group('OfflineSyncEngine — v2 + v1 flows', () {
    late AppDatabase db;
    late MockRecordingsApiV2 apiV2;
    late MockRecordingsApiV1 apiV1;
    late OfflineSyncEngine engine;

    setUp(() async {
      db = await _createTestDb();
      apiV2 = MockRecordingsApiV2();
      apiV1 = MockRecordingsApiV1();
      engine = OfflineSyncEngine(
        db: db,
        userId: _user,
        token: testJwt(_user),
        apiV2: apiV2,
        apiV1: apiV1,
        backoff: (_) => const Duration(milliseconds: 5),
      );
    });

    tearDown(() async {
      engine.dispose();
      await db.close();
    });

    test('normal v2 upload resumes after acknowledged chunks', () async {
      _stubHappyPath(apiV2, apiV1);
      await _queueTrip(db, chunkCount: 3, motionPerChunk: 40);
      await db.updatePendingChunkStatus(
        'trip-001',
        0,
        'ACKNOWLEDGED',
        userId: _user,
      );
      await engine.sync();
      verifyNever(
        () => apiV2.uploadChunk(
          tripId: 'trip-001',
          sequence: 0,
          payload: any(named: 'payload'),
        ),
      );
      verify(
        () => apiV2.uploadChunk(
          tripId: 'trip-001',
          sequence: 1,
          payload: any(named: 'payload'),
        ),
      ).called(1);
      verify(
        () => apiV2.uploadChunk(
          tripId: 'trip-001',
          sequence: 2,
          payload: any(named: 'payload'),
        ),
      ).called(1);
    });

    test(
      '>=50 fused samples: putVehicle -> createTrip -> chunk -> complete -> v1',
      () async {
        _stubHappyPath(apiV2, apiV1);
        await _queueTrip(db, chunkCount: 3, motionPerChunk: 40);

        await engine.sync();

        // A valid VehicleProfile derived from the trip car id — never `{}`.
        verifyNever(() => apiV2.putVehicle(any()));
        final vehicle = ChunkStreamBuilder.minimalVehicleProfile(
          carId: _car,
          owner: _user,
        );
        expect(vehicle['vehicle_id'], _car);
        expect(vehicle['fuel_type'], 'unknown');
        expect(
          vehicle.keys,
          everyElement(
            isIn(const [
              'vehicle_id',
              'make',
              'model',
              'year',
              'transmission',
              'fuel_type',
              'mass_kg',
              'displacement_l',
              'turbo',
            ]),
          ),
        );

        final createVehicle =
            verify(
                  () => apiV2.createTrip(
                    tripId: any(named: 'tripId'),
                    startedAtMs: any(named: 'startedAtMs'),
                    vehicle: captureAny(named: 'vehicle'),
                    device: any(named: 'device'),
                  ),
                ).captured.single
                as Map<String, dynamic>;
        expect(createVehicle, vehicle);

        // Chunks are real TripChunk bodies with 1..1000 points each.
        final payloads = verify(
          () => apiV2.uploadChunk(
            tripId: any(named: 'tripId'),
            sequence: captureAny(named: 'sequence'),
            payload: captureAny(named: 'payload'),
          ),
        ).captured;
        final chunkBodies = <Map<String, dynamic>>[];
        for (var i = 0; i < payloads.length; i += 2) {
          chunkBodies.add(payloads[i + 1] as Map<String, dynamic>);
        }
        expect(chunkBodies.length, 3);
        for (final body in chunkBodies) {
          final total =
              (body['gps'] as List).length + (body['motion'] as List).length;
          expect(total, inInclusiveRange(1, 1000));
          for (final gps in body['gps'] as List) {
            final map = gps as Map<String, dynamic>;
            expect(map['speed_source'], isIn(['gps', 'derived']));
            expect(map['speed_mps'], isNotNull);
          }
        }

        verify(
          () => apiV2.completeTrip(
            tripId: 'trip-001',
            endedAtMs: any(named: 'endedAtMs'),
            chunkCount: 3,
            endReason: 'user',
          ),
        ).called(1);

        // v1 gets a strictly increasing, schema-valid stream and NO raw data.
        final telemetry = verify(
          () => apiV1.submitSession(
            sessionId: 'trip-001',
            userId: _user,
            carId: _car,
            telemetryStream: captureAny(named: 'telemetryStream'),
            rawRecording: captureAny(named: 'rawRecording'),
          ),
        ).captured;
        final stream = (telemetry[0] as List).cast<Map<String, dynamic>>();
        final raw = telemetry[1] as Map<String, dynamic>?;
        expect(raw, isNull);
        expect(stream.length, greaterThanOrEqualTo(50));
        for (var i = 0; i < stream.length; i++) {
          final point = stream[i];
          expect(point['ax'], isA<double>());
          expect(point['ay'], isA<double>());
          expect(point['az'], isA<double>());
          expect(point['speed'], isA<double>());
          expect(point['gx'], isNotNull);
          if (i > 0) {
            expect(
              point['t'] as double,
              greaterThan(stream[i - 1]['t'] as double),
            );
          }
        }

        final saved = await db.getPendingTrip('trip-001', userId: _user);
        expect(saved?.status, 'SYNCED');
        expect(saved?.serverResult, isNotNull);
      },
    );

    test('<50 fused samples: skips v2/trips and sends a valid raw_recording', () async {
      _stubHappyPath(apiV2, apiV1);
      await _queueTrip(db, chunkCount: 1, motionPerChunk: 10, gpsPerChunk: 2);

      await engine.sync();

      // The v1 raw path owns the durable recording: no v2 trip may be created.
      verifyNever(
        () => apiV2.createTrip(
          tripId: any(named: 'tripId'),
          startedAtMs: any(named: 'startedAtMs'),
          vehicle: any(named: 'vehicle'),
          device: any(named: 'device'),
        ),
      );
      verifyNever(
        () => apiV2.uploadChunk(
          tripId: any(named: 'tripId'),
          sequence: any(named: 'sequence'),
          payload: any(named: 'payload'),
        ),
      );
      verifyNever(
        () => apiV2.completeTrip(
          tripId: any(named: 'tripId'),
          endedAtMs: any(named: 'endedAtMs'),
          chunkCount: any(named: 'chunkCount'),
          endReason: any(named: 'endReason'),
        ),
      );
      verifyNever(() => apiV2.putVehicle(any()));

      final captured = verify(
        () => apiV1.submitSession(
          sessionId: 'trip-001',
          userId: _user,
          carId: _car,
          telemetryStream: captureAny(named: 'telemetryStream'),
          rawRecording: captureAny(named: 'rawRecording'),
        ),
      ).captured;
      final raw = captured[1] as Map<String, dynamic>;
      expect(raw['started_at_ms'], isA<int>());
      expect(raw['ended_at_ms'], greaterThanOrEqualTo(raw['started_at_ms']));
      expect(raw['end_reason'], 'user');
      expect(raw['gps'], isA<List>());
      expect(raw['motion'], isA<List>());
      for (final point in raw['gps'] as List) {
        final map = point as Map<String, dynamic>;
        expect(map['speed_source'], isIn(['gps', 'derived', 'missing']));
      }

      final saved = await db.getPendingTrip('trip-001', userId: _user);
      expect(saved?.status, 'SYNCED');
    });

    test('legacy end_reason is normalized to a backend literal', () async {
      _stubHappyPath(apiV2, apiV1);
      await _queueTrip(db, endReason: 'manual', motionPerChunk: 40);

      await engine.sync();

      verify(
        () => apiV2.completeTrip(
          tripId: 'trip-001',
          endedAtMs: any(named: 'endedAtMs'),
          chunkCount: any(named: 'chunkCount'),
          endReason: 'user',
        ),
      ).called(1);
    });

    test(
      'vehicle snapshot reaches the wire without local-only columns',
      () async {
        _stubHappyPath(apiV2, apiV1);
        await db.upsertVehicleProfile(
          RecordingVehicleRow(
            userId: _user,
            vehicleId: 'haval_jolion',
            make: 'Haval',
            model: 'Jolion',
            year: 2023,
            fuelType: 'gasoline',
            massKg: 1550,
            displacementL: 1.5,
            turbo: 1,
            displayName: 'Джолик',
            fuelConsumptionL100Km: 8.7,
            createdAt: _epoch,
            updatedAt: _epoch,
          ),
        );
        final saved = await db.getVehicleProfile(_user);
        await _queueTrip(
          db,
          vehicleSnapshot: jsonEncode(
            ChunkStreamBuilder.vehicleSnapshotFor(
              saved,
              carId: _car,
              owner: _user,
            ),
          ),
          motionPerChunk: 40,
        );

        await engine.sync();

        verifyNever(() => apiV2.putVehicle(any()));
        final vehicle =
            verify(
                  () => apiV2.createTrip(
                    tripId: any(named: 'tripId'),
                    startedAtMs: any(named: 'startedAtMs'),
                    vehicle: captureAny(named: 'vehicle'),
                    device: any(named: 'device'),
                  ),
                ).captured.single
                as Map<String, dynamic>;
        expect(vehicle['vehicle_id'], 'haval_jolion');
        expect(vehicle['turbo'], true);
        expect(vehicle.containsKey('display_name'), isFalse);
        expect(vehicle.containsKey('fuel_consumption_l_100km'), isFalse);
        expect(vehicle.containsKey('engine_volume_l'), isFalse);
      },
    );
  });

  group('OfflineSyncEngine — HTTP state machine', () {
    late AppDatabase db;
    late MockRecordingsApiV2 apiV2;
    late MockRecordingsApiV1 apiV1;
    late OfflineSyncEngine engine;
    var authRequiredCount = 0;

    setUp(() async {
      db = await _createTestDb();
      apiV2 = MockRecordingsApiV2();
      apiV1 = MockRecordingsApiV1();
      authRequiredCount = 0;
      engine = OfflineSyncEngine(
        db: db,
        userId: _user,
        token: testJwt(_user),
        apiV2: apiV2,
        apiV1: apiV1,
        backoff: (_) => const Duration(milliseconds: 5),
        onAuthRequired: () => authRequiredCount++,
      );
    });

    tearDown(() async {
      engine.dispose();
      await db.close();
    });

    for (final code in [403, 404]) {
      for (final operation in ['create', 'chunk', 'complete', 'v1']) {
        test(
          'HTTP $code at $operation is terminal and never auto-retries',
          () async {
            _stubHappyPath(apiV2, apiV1);
            final error = _dioError(
              code,
              data: {'detail': 'Access denied for this trip'},
            );
            switch (operation) {
              case 'create':
                when(
                  () => apiV2.createTrip(
                    tripId: any(named: 'tripId'),
                    startedAtMs: any(named: 'startedAtMs'),
                    vehicle: any(named: 'vehicle'),
                    device: any(named: 'device'),
                  ),
                ).thenThrow(error);
              case 'chunk':
                when(
                  () => apiV2.uploadChunk(
                    tripId: any(named: 'tripId'),
                    sequence: any(named: 'sequence'),
                    payload: any(named: 'payload'),
                  ),
                ).thenThrow(error);
              case 'complete':
                when(
                  () => apiV2.completeTrip(
                    tripId: any(named: 'tripId'),
                    endedAtMs: any(named: 'endedAtMs'),
                    chunkCount: any(named: 'chunkCount'),
                    endReason: any(named: 'endReason'),
                  ),
                ).thenThrow(error);
              case 'v1':
                when(
                  () => apiV1.submitSession(
                    sessionId: any(named: 'sessionId'),
                    userId: any(named: 'userId'),
                    carId: any(named: 'carId'),
                    telemetryStream: any(named: 'telemetryStream'),
                    rawRecording: any(named: 'rawRecording'),
                  ),
                ).thenThrow(error);
            }
            await _queueTrip(db);
            await engine.sync();
            final failed = await db.getPendingTrip('trip-001', userId: _user);
            expect(failed!.status, 'FAILED_PERMANENT');
            expect(failed.lastError, contains('HTTP $code'));
            await Future<void>.delayed(const Duration(milliseconds: 25));
            await engine.sync();
            expect(
              (await db.getPendingTrip(
                'trip-001',
                userId: _user,
              ))!.uploadAttempts,
              1,
            );
          },
        );
      }
    }

    for (final code in [422, 500]) {
      for (final format in ['detail', 'message', 'validation']) {
        test('HTTP $code preserves bounded redacted $format server reason', () async {
          engine.dispose();
          engine = OfflineSyncEngine(
            db: db,
            userId: _user,
            token: testJwt(_user),
            apiV2: apiV2,
            apiV1: apiV1,
            backoff: (_) => const Duration(hours: 1),
          );
          const reason = 'Point timestamp is outside the recording interval';
          final data = format == 'validation'
              ? {
                  'detail': [
                    {
                      'loc': ['body', 'gps', 0, 'timestamp_ms'],
                      'msg': reason,
                      'input': {
                        'latitude': 55.7558123,
                        'token': 'raw-input-secret',
                      },
                      'ctx': {'secret': 'raw-context-secret'},
                    },
                  ],
                }
              : {
                  format:
                      '$reason; token=private-token; Bearer private-bearer; '
                      'latitude=55.7558123 longitude=37.6173456; ${'x' * 1000}',
                };
          _stubHappyPath(apiV2, apiV1);
          when(
            () => apiV1.submitSession(
              sessionId: any(named: 'sessionId'),
              userId: any(named: 'userId'),
              carId: any(named: 'carId'),
              telemetryStream: any(named: 'telemetryStream'),
              rawRecording: any(named: 'rawRecording'),
            ),
          ).thenThrow(_dioError(code, data: data));
          await _queueTrip(db, chunkCount: 1, motionPerChunk: 1);
          await engine.sync();
          final failed = await db.getPendingTrip('trip-001', userId: _user);
          final diagnostic = failed!.lastError!;
          expect(diagnostic, contains(reason));
          expect(diagnostic, contains('HTTP $code'));
          expect(diagnostic.length, lessThanOrEqualTo(600));
          for (final secret in [
            'private-token',
            'private-bearer',
            '55.7558123',
            '37.6173456',
            'raw-input-secret',
            'raw-context-secret',
          ]) {
            expect(diagnostic, isNot(contains(secret)));
          }
          if (format == 'validation') {
            expect(diagnostic, contains('body.gps.0.timestamp_ms'));
          }
          expect(failed.status, code == 422 ? 'FAILED_PERMANENT' : 'PENDING');
          expect(
            diagnostic,
            isNot(contains('синхронизируется при появлении сети')),
          );
        });
      }
    }

    for (final reconcile in [false, true]) {
      test(
        '409 completion keeps server reason after reconcile=$reconcile',
        () async {
          _stubHappyPath(apiV2, apiV1);
          final reason = reconcile
              ? 'Upload every chunk from 0 through chunk_count - 1 before completion'
              : 'Completion conflicts with the stored end timestamp';
          when(
            () => apiV2.completeTrip(
              tripId: any(named: 'tripId'),
              endedAtMs: any(named: 'endedAtMs'),
              chunkCount: any(named: 'chunkCount'),
              endReason: any(named: 'endReason'),
            ),
          ).thenThrow(_dioError(409, data: {'detail': reason}));
          await _queueTrip(db);
          await engine.sync();
          final failed = await db.getPendingTrip('trip-001', userId: _user);
          expect(failed!.lastError, contains(reason));
          expect(failed.lastError, contains('HTTP 409'));
          expect(failed.status, 'FAILED_PERMANENT');
          verify(
            () => apiV2.completeTrip(
              tripId: any(named: 'tripId'),
              endedAtMs: any(named: 'endedAtMs'),
              chunkCount: any(named: 'chunkCount'),
              endReason: any(named: 'endReason'),
            ),
          ).called(reconcile ? 2 : 1);
        },
      );
    }

    test('raw 409 reconciliation 404 keeps server status and reason', () async {
      _stubHappyPath(apiV2, apiV1);
      when(
        () => apiV1.submitSession(
          sessionId: any(named: 'sessionId'),
          userId: any(named: 'userId'),
          carId: any(named: 'carId'),
          telemetryStream: any(named: 'telemetryStream'),
          rawRecording: any(named: 'rawRecording'),
        ),
      ).thenThrow(_dioError(409));
      when(() => apiV2.getTripDetails(any())).thenThrow(
        _dioError(
          404,
          data: {'message': 'Recording not found for this account'},
        ),
      );
      await _queueTrip(db, chunkCount: 1, motionPerChunk: 1);
      await engine.sync();
      final failed = await db.getPendingTrip('trip-001', userId: _user);
      expect(
        failed!.lastError,
        contains('Recording not found for this account'),
      );
      expect(failed.lastError, contains('HTTP 404'));
      expect(failed.status, 'FAILED_PERMANENT');
    });

    test('oversized JSON response never leaks raw validation input', () async {
      _stubHappyPath(apiV2, apiV1);
      when(
        () => apiV1.submitSession(
          sessionId: any(named: 'sessionId'),
          userId: any(named: 'userId'),
          carId: any(named: 'carId'),
          telemetryStream: any(named: 'telemetryStream'),
          rawRecording: any(named: 'rawRecording'),
        ),
      ).thenThrow(
        _dioError(
          422,
          data: jsonEncode({
            'input': {'recording': 'private-recording-data'},
            'detail': 'x' * 9000,
          }),
        ),
      );
      await _queueTrip(db, chunkCount: 1, motionPerChunk: 1);
      await engine.sync();
      final failed = await db.getPendingTrip('trip-001', userId: _user);
      expect(failed!.lastError, isNot(contains('private-recording-data')));
      expect(failed.lastError, contains('HTTP 422'));
      expect(failed.lastError!.length, lessThanOrEqualTo(600));
    });

    test(
      '401 pauses the queue, keeps PENDING, and resumes after auth',
      () async {
        when(
          () => apiV2.createTrip(
            tripId: any(named: 'tripId'),
            startedAtMs: any(named: 'startedAtMs'),
            vehicle: any(named: 'vehicle'),
            device: any(named: 'device'),
          ),
        ).thenThrow(_dioError(401, data: {'detail': 'Session expired'}));
        await _queueTrip(db);

        await engine.sync();

        expect(engine.isPausedForAuth, isTrue);
        expect(authRequiredCount, 1);
        final paused = await db.getPendingTrip('trip-001', userId: _user);
        expect(paused?.status, 'PENDING');
        expect(paused?.lastError, contains('Сессия истекла'));

        // A further sync is a no-op while paused.
        await engine.sync();
        verify(
          () => apiV2.createTrip(
            tripId: any(named: 'tripId'),
            startedAtMs: any(named: 'startedAtMs'),
            vehicle: any(named: 'vehicle'),
            device: any(named: 'device'),
          ),
        ).called(1);

        // After re-login the queue resumes and completes normally.
        _stubHappyPath(apiV2, apiV1);
        await engine.resumeAfterAuth();

        expect(engine.isPausedForAuth, isFalse);
        final resumed = await db.getPendingTrip('trip-001', userId: _user);
        expect(resumed?.status, 'SYNCED');
      },
    );

    test('429 honours Retry-After and never fails permanently', () async {
      when(
        () => apiV2.createTrip(
          tripId: any(named: 'tripId'),
          startedAtMs: any(named: 'startedAtMs'),
          vehicle: any(named: 'vehicle'),
          device: any(named: 'device'),
        ),
      ).thenThrow(
        _dioError(429, data: {'detail': 'Too many requests'}, retryAfter: '42'),
      );
      await _queueTrip(db);

      await engine.sync();

      final trip = await db.getPendingTrip('trip-001', userId: _user);
      expect(trip?.status, 'PENDING');
      expect(trip?.status, isNot('FAILED_PERMANENT'));
      expect(engine.lastRetryAfter, const Duration(seconds: 42));
    });

    test('429 on a chunk upload backs off without FAILED_PERMANENT', () async {
      when(() => apiV2.putVehicle(any()))
          .thenAnswer((_) async => {'vehicle': <String, dynamic>{}});
      when(
        () => apiV2.createTrip(
          tripId: any(named: 'tripId'),
          startedAtMs: any(named: 'startedAtMs'),
          vehicle: any(named: 'vehicle'),
          device: any(named: 'device'),
        ),
      ).thenAnswer((_) async => {'trip_id': 'trip'});
      when(
        () => apiV2.uploadChunk(
          tripId: any(named: 'tripId'),
          sequence: any(named: 'sequence'),
          payload: any(named: 'payload'),
        ),
      ).thenThrow(_dioError(429, retryAfter: '5'));
      await _queueTrip(db, motionPerChunk: 40);

      await engine.sync();

      final trip = await db.getPendingTrip('trip-001', userId: _user);
      expect(trip?.status, 'PENDING');
      final chunks = await db.getPendingChunksForTrip(
        'trip-001',
        userId: _user,
      );
      expect(chunks.every((c) => c.status != 'FAILED_PERMANENT'), isTrue);
    });

    test('409 on createTrip is a permanent conflict, not a success', () async {
      when(() => apiV2.putVehicle(any()))
          .thenAnswer((_) async => {'vehicle': <String, dynamic>{}});
      when(
        () => apiV2.createTrip(
          tripId: any(named: 'tripId'),
          startedAtMs: any(named: 'startedAtMs'),
          vehicle: any(named: 'vehicle'),
          device: any(named: 'device'),
        ),
      ).thenThrow(
        _dioError(
          409,
          data: {
            'detail': 'Trip identifier already exists with a different request',
          },
        ),
      );
      await _queueTrip(db, motionPerChunk: 40);

      await engine.sync();

      final trip = await db.getPendingTrip('trip-001', userId: _user);
      expect(trip?.status, 'FAILED_PERMANENT');
      expect(trip?.lastError, contains('409'));
      verifyNever(
        () => apiV2.uploadChunk(
          tripId: any(named: 'tripId'),
          sequence: any(named: 'sequence'),
          payload: any(named: 'payload'),
        ),
      );
      verifyNever(
        () => apiV1.submitSession(
          sessionId: any(named: 'sessionId'),
          userId: any(named: 'userId'),
          carId: any(named: 'carId'),
          telemetryStream: any(named: 'telemetryStream'),
          rawRecording: any(named: 'rawRecording'),
        ),
      );
    });

    test(
      '409 missing-chunks on complete reconciles once then completes',
      () async {
        when(() => apiV2.putVehicle(any()))
            .thenAnswer((_) async => {'vehicle': <String, dynamic>{}});
        when(
          () => apiV2.createTrip(
            tripId: any(named: 'tripId'),
            startedAtMs: any(named: 'startedAtMs'),
            vehicle: any(named: 'vehicle'),
            device: any(named: 'device'),
          ),
        ).thenAnswer((_) async => {'trip_id': 'trip'});
        when(
          () => apiV2.uploadChunk(
            tripId: any(named: 'tripId'),
            sequence: any(named: 'sequence'),
            payload: any(named: 'payload'),
          ),
        ).thenAnswer((_) async => {'status': 'stored', 'duplicate': false});
        var completeCalls = 0;
        when(
          () => apiV2.completeTrip(
            tripId: any(named: 'tripId'),
            endedAtMs: any(named: 'endedAtMs'),
            chunkCount: any(named: 'chunkCount'),
            endReason: any(named: 'endReason'),
          ),
        ).thenAnswer((_) async {
          completeCalls++;
          if (completeCalls == 1) {
            throw _dioError(
              409,
              data: {
                'detail': 'Upload every chunk from 0 through chunk_count - 1 before completion',
              },
            );
          }
          return {'trip_id': 'trip', 'status': 'completed'};
        });
        when(
          () => apiV1.submitSession(
            sessionId: any(named: 'sessionId'),
            userId: any(named: 'userId'),
            carId: any(named: 'carId'),
            telemetryStream: any(named: 'telemetryStream'),
            rawRecording: any(named: 'rawRecording'),
          ),
        ).thenAnswer(
          (invocation) async => {
            'session_id': invocation.namedArguments[#sessionId],
            'status': 'PROCESSED',
          },
        );
        await _queueTrip(db, motionPerChunk: 40);

        await engine.sync();

        // Chunks were uploaded twice (initial + reconciliation) and completion
        // retried exactly once.
        verify(
          () => apiV2.uploadChunk(
            tripId: any(named: 'tripId'),
            sequence: 0,
            payload: any(named: 'payload'),
          ),
        ).called(2);
        verify(
          () => apiV2.completeTrip(
            tripId: any(named: 'tripId'),
            endedAtMs: any(named: 'endedAtMs'),
            chunkCount: any(named: 'chunkCount'),
            endReason: any(named: 'endReason'),
          ),
        ).called(2);
        final trip = await db.getPendingTrip('trip-001', userId: _user);
        expect(trip?.status, 'SYNCED');
      },
    );

    test(
      '422 on a chunk fails permanently with a Russian diagnostic',
      () async {
        when(() => apiV2.putVehicle(any()))
            .thenAnswer((_) async => {'vehicle': <String, dynamic>{}});
        when(
          () => apiV2.createTrip(
            tripId: any(named: 'tripId'),
            startedAtMs: any(named: 'startedAtMs'),
            vehicle: any(named: 'vehicle'),
            device: any(named: 'device'),
          ),
        ).thenAnswer((_) async => {'trip_id': 'trip'});
        when(
          () => apiV2.uploadChunk(
            tripId: any(named: 'tripId'),
            sequence: any(named: 'sequence'),
            payload: any(named: 'payload'),
          ),
        ).thenThrow(
          _dioError(
            422,
            data: {
              'detail':
                  'Point timestamp is outside the maximum recording interval',
            },
          ),
        );
        await _queueTrip(db, motionPerChunk: 40);

        await engine.sync();

        final trip = await db.getPendingTrip('trip-001', userId: _user);
        expect(trip?.status, 'FAILED_PERMANENT');
        expect(trip?.lastError, contains('отклонены'));
      },
    );

    test('corrupted local SHA-256 fails before any upload', () async {
      when(() => apiV2.putVehicle(any()))
          .thenAnswer((_) async => {'vehicle': <String, dynamic>{}});
      when(
        () => apiV2.createTrip(
          tripId: any(named: 'tripId'),
          startedAtMs: any(named: 'startedAtMs'),
          vehicle: any(named: 'vehicle'),
          device: any(named: 'device'),
        ),
      ).thenAnswer((_) async => {'trip_id': 'trip'});
      await _queueTrip(db, motionPerChunk: 40, corruptHash: true);

      await engine.sync();

      final trip = await db.getPendingTrip('trip-001', userId: _user);
      expect(trip?.status, 'FAILED_PERMANENT');
      expect(trip?.lastError, contains('повреждены'));
      // The corruption is caught before any chunk reaches the network.
      verifyNever(
        () => apiV2.uploadChunk(
          tripId: any(named: 'tripId'),
          sequence: any(named: 'sequence'),
          payload: any(named: 'payload'),
        ),
      );
      final chunks = await db.getPendingChunksForTrip(
        'trip-001',
        userId: _user,
      );
      expect(chunks.first.status, 'PENDING');
    });

    test('retryTrip(id) re-arms and syncs only the targeted trip', () async {
      // Target trip fails permanently on a 422 from an early chunk.
      when(() => apiV2.putVehicle(any()))
          .thenAnswer((_) async => {'vehicle': <String, dynamic>{}});
      when(
        () => apiV2.createTrip(
          tripId: any(named: 'tripId'),
          startedAtMs: any(named: 'startedAtMs'),
          vehicle: any(named: 'vehicle'),
          device: any(named: 'device'),
        ),
      ).thenAnswer((_) async => {'trip_id': 'trip'});
      when(
        () => apiV2.uploadChunk(
          tripId: any(named: 'tripId'),
          sequence: any(named: 'sequence'),
          payload: any(named: 'payload'),
        ),
      ).thenThrow(_dioError(422, data: {'detail': 'bad point'}));
      await _queueTrip(db, sessionId: 'trip-a', motionPerChunk: 40);
      await _queueTrip(db, sessionId: 'trip-b', motionPerChunk: 40);

      await engine.sync();
      expect(
        (await db.getPendingTrip('trip-a', userId: _user))?.status,
        'FAILED_PERMANENT',
      );

      // The server recovers; only trip-a may be touched by a targeted retry.
      when(
        () => apiV2.uploadChunk(
          tripId: any(named: 'tripId'),
          sequence: any(named: 'sequence'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async => {'status': 'stored', 'duplicate': false});
      when(
        () => apiV2.completeTrip(
          tripId: any(named: 'tripId'),
          endedAtMs: any(named: 'endedAtMs'),
          chunkCount: any(named: 'chunkCount'),
          endReason: any(named: 'endReason'),
        ),
      ).thenAnswer((_) async => {'trip_id': 'trip'});
      when(
        () => apiV1.submitSession(
          sessionId: any(named: 'sessionId'),
          userId: any(named: 'userId'),
          carId: any(named: 'carId'),
          telemetryStream: any(named: 'telemetryStream'),
          rawRecording: any(named: 'rawRecording'),
        ),
      ).thenAnswer(
        (invocation) async => {
          'session_id': invocation.namedArguments[#sessionId],
          'status': 'PROCESSED',
        },
      );

      clearInteractions(apiV2);
      await engine.retryTrip('trip-a');

      expect(
        (await db.getPendingTrip('trip-a', userId: _user))?.status,
        'SYNCED',
      );
      verify(
        () => apiV2.createTrip(
          tripId: 'trip-a',
          startedAtMs: any(named: 'startedAtMs'),
          vehicle: any(named: 'vehicle'),
          device: any(named: 'device'),
        ),
      ).called(1);
      verifyNever(
        () => apiV2.createTrip(
          tripId: 'trip-b',
          startedAtMs: any(named: 'startedAtMs'),
          vehicle: any(named: 'vehicle'),
          device: any(named: 'device'),
        ),
      );
    });
  });

  group('SQLite migration', () {
    test('v2 -> v3 adds the local-only vehicle columns', () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final dir = await Directory.systemTemp.createTemp('autoxak-migrate');
      final path = '${dir.path}/legacy.db';
      final legacy = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 2,
          onCreate: (db, version) async {
            await db.execute('''
              CREATE TABLE recording_vehicles (
                user_id TEXT PRIMARY KEY,
                vehicle_id TEXT NOT NULL,
                make TEXT, model TEXT, year INTEGER, transmission TEXT,
                fuel_type TEXT, mass_kg REAL, displacement_l REAL, turbo INTEGER,
                created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL
              )
            ''');
            await db.execute('''
              CREATE TABLE active_trip (
                session_id TEXT PRIMARY KEY, user_id TEXT NOT NULL,
                car_id TEXT NOT NULL, started_at_ms INTEGER NOT NULL,
                started_at_wall_ms INTEGER NOT NULL,
                accumulated_active_ms INTEGER NOT NULL DEFAULT 0,
                last_checkpoint_ms INTEGER NOT NULL,
                live_distance_km REAL NOT NULL DEFAULT 0.0,
                live_harsh_starts INTEGER NOT NULL DEFAULT 0,
                live_harsh_brakes INTEGER NOT NULL DEFAULT 0,
                live_bumps_count INTEGER NOT NULL DEFAULT 0,
                created_at INTEGER NOT NULL, last_sample_ts_ms INTEGER,
                vehicle_snapshot TEXT
              )
            ''');
            await db.execute('''
              CREATE TABLE active_trip_chunks (
                session_id TEXT NOT NULL, sequence INTEGER NOT NULL,
                telemetry_stream TEXT NOT NULL, gps_samples TEXT NOT NULL,
                motion_samples TEXT NOT NULL, min_timestamp_ms INTEGER NOT NULL,
                max_timestamp_ms INTEGER NOT NULL, point_count INTEGER NOT NULL,
                created_at INTEGER NOT NULL, PRIMARY KEY (session_id, sequence)
              )
            ''');
            await db.execute('''
              CREATE TABLE pending_trips (
                session_id TEXT PRIMARY KEY, user_id TEXT NOT NULL,
                car_id TEXT NOT NULL, started_at_ms INTEGER NOT NULL,
                ended_at_ms INTEGER NOT NULL, created_at INTEGER NOT NULL,
                telemetry_stream TEXT, gps_samples TEXT, motion_samples TEXT,
                end_reason TEXT NOT NULL, status TEXT NOT NULL,
                upload_attempts INTEGER NOT NULL DEFAULT 0, last_error TEXT,
                last_attempt_at INTEGER, server_result TEXT,
                last_sample_ts_ms INTEGER, vehicle_snapshot TEXT
              )
            ''');
            await db.execute('''
              CREATE TABLE pending_chunks (
                session_id TEXT NOT NULL, sequence INTEGER NOT NULL,
                payload_hash TEXT NOT NULL, gps_samples TEXT,
                motion_samples TEXT, min_timestamp_ms INTEGER,
                max_timestamp_ms INTEGER, created_at INTEGER NOT NULL,
                status TEXT NOT NULL DEFAULT "PENDING",
                PRIMARY KEY (session_id, sequence)
              )
            ''');
          },
        ),
      );
      await legacy.insert('recording_vehicles', {
        'user_id': _user,
        'vehicle_id': 'legacy_car',
        'created_at': _epoch,
        'updated_at': _epoch,
      });
      await legacy.close();

      final upgraded = await AppDatabase.open(customDbPath: path);
      final row = await upgraded.getVehicleProfile(_user);
      expect(row?.vehicleId, 'legacy_car');
      expect(row?.displayName, isNull);
      expect(row?.fuelConsumptionL100Km, isNull);

      await upgraded.upsertVehicleProfile(
        RecordingVehicleRow(
          userId: _user,
          vehicleId: 'legacy_car',
          displayName: 'Legacy',
          fuelConsumptionL100Km: 9.1,
          createdAt: _epoch,
          updatedAt: _epoch,
        ),
      );
      final saved = await upgraded.getVehicleProfile(_user);
      expect(saved?.displayName, 'Legacy');
      expect(saved?.fuelConsumptionL100Km, 9.1);

      final version = await (await upgraded.db).getVersion();
      expect(version, 3);
      await upgraded.close();
      await dir.delete(recursive: true);
    });
  });

  group('Stage E1 queue regressions', () {
    late AppDatabase db;
    late MockRecordingsApiV2 v2;
    late MockRecordingsApiV1 v1;
    late OfflineSyncEngine engine;

    setUp(() async {
      db = await _createTestDb();
      v2 = MockRecordingsApiV2();
      v1 = MockRecordingsApiV1();
      _stubHappyPath(v2, v1);
      engine = OfflineSyncEngine(
        db: db,
        userId: _user,
        token: testJwt(_user),
        apiV2: v2,
        apiV1: v1,
      );
    });
    tearDown(() async {
      engine.dispose();
      await db.close();
    });

    test(
      'owner switch cancels A and never sends B token on A requests',
      () async {
        await _queueTrip(
          db,
          sessionId: 'trip-a',
          userId: 'A',
          chunkCount: 1,
          motionPerChunk: 1,
        );
        await _queueTrip(
          db,
          sessionId: 'trip-b',
          userId: 'B',
          chunkCount: 1,
          motionPerChunk: 1,
        );
        final gateA = _GateAdapter();
        final gateB = _GateAdapter()..release.complete();
        final cancelA = CancelToken();
        final cancelB = CancelToken();
        final dioA = DioClientFactory.createForSync(
          baseUrl: 'https://example.test',
          token: testJwt('A'),
          cancelToken: cancelA,
        )..httpClientAdapter = gateA;
        final dioB = DioClientFactory.createForSync(
          baseUrl: 'https://example.test',
          token: testJwt('B'),
          cancelToken: cancelB,
        )..httpClientAdapter = gateB;
        final engineA = OfflineSyncEngine(
          db: db,
          userId: 'A',
          token: testJwt('A'),
          apiV2: RecordingsApiV2(dioA),
          apiV1: RecordingsApiV1(dioA),
          cancelToken: cancelA,
        );
        final engineB = OfflineSyncEngine(
          db: db,
          userId: 'B',
          token: testJwt('B'),
          apiV2: RecordingsApiV2(dioB),
          apiV1: RecordingsApiV1(dioB),
          cancelToken: cancelB,
        );
        final pendingA = engineA.sync();
        await gateA.entered.future;
        engineA.dispose();
        await engineB.sync();
        gateA.release.complete();
        await pendingA;
        expect(gateA.requests, hasLength(1));
        expect(
          gateA.requests.single.headers['Authorization'],
          'Bearer ${testJwt('A')}',
        );
        expect((gateA.requests.single.data as Map)['user_id'], 'A');
        expect(
          gateB.requests.single.headers['Authorization'],
          'Bearer ${testJwt('B')}',
        );
        expect((gateB.requests.single.data as Map)['user_id'], 'B');
        expect(
          (await db.getPendingTrip('trip-a', userId: 'A'))?.status,
          'PENDING',
        );
        expect(
          (await db.getPendingTrip('trip-b', userId: 'B'))?.status,
          'SYNCED',
        );
        engineB.dispose();
      },
    );

    test(
      'guest migration moves parents and keeps chunks and vehicle',
      () async {
        await _queueTrip(
          db,
          sessionId: 'guest-pending',
          userId: 'guest',
          chunkCount: 1,
          motionPerChunk: 1,
        );
        await db.insertActiveTrip(_active('guest-active', userId: 'guest'));
        await db.insertChunk(
          const ActiveTripChunkRow(
            sessionId: 'guest-active',
            sequence: 0,
            telemetryStream: '[]',
            gpsSamples: '[]',
            motionSamples: '[]',
            minTimestampMs: 1,
            maxTimestampMs: 1,
            pointCount: 0,
            createdAt: 1,
          ),
          userId: 'guest',
        );
        await db.upsertVehicleProfile(
          const RecordingVehicleRow(
            userId: 'guest',
            vehicleId: 'car-guest',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
        await db.migrateGuestData('guest', 'account');
        expect(
          await db.getPendingTrip('guest-pending', userId: 'guest'),
          isNull,
        );
        expect(
          await db.getPendingTrip('guest-pending', userId: 'account'),
          isNotNull,
        );
        expect(
          (await db.getPendingChunksForTrip(
            'guest-pending',
            userId: 'account',
          )).length,
          1,
        );
        expect(
          await db.getActiveTrip('guest-active', userId: 'account'),
          isNotNull,
        );
        expect(
          (await db.getChunksForTrip('guest-active', userId: 'account')).length,
          1,
        );
        expect((await db.getVehicleProfile('account'))?.vehicleId, 'car-guest');
      },
    );

    test(
      'guest vehicle cannot overwrite an existing account vehicle',
      () async {
        await db.upsertVehicleProfile(
          const RecordingVehicleRow(
            userId: 'guest',
            vehicleId: 'car-guest',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
        await db.upsertVehicleProfile(
          const RecordingVehicleRow(
            userId: 'account',
            vehicleId: 'car-current',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
        await db.migrateGuestData('guest', 'account');
        expect(
          (await db.getVehicleProfile('account'))?.vehicleId,
          'car-current',
        );
      },
    );

    test(
      'gap over two seconds selects raw v1 without v2 or garage update',
      () async {
        final trip = await _queueTrip(db, chunkCount: 2, motionPerChunk: 40);
        final chunks = await db.getPendingChunksForTrip(
          trip.sessionId,
          userId: _user,
        );
        final second = chunks.last;
        final motion = _motionJson(trip.startedAtMs + 6000, 40);
        final gps = _gpsJson(trip.startedAtMs + 6000, 5);
        await (await db.db).update(
          'pending_chunks',
          {
            'motion_samples': motion,
            'gps_samples': gps,
            'payload_hash': ChunkStreamBuilder.hashChunk(gps, motion),
          },
          where: 'session_id = ? AND sequence = ?',
          whereArgs: [trip.sessionId, second.sequence],
        );
        await engine.sync();
        verifyNever(() => v2.putVehicle(any()));
        verifyNever(
          () => v2.createTrip(
            tripId: any(named: 'tripId'),
            startedAtMs: any(named: 'startedAtMs'),
            vehicle: any(named: 'vehicle'),
            device: any(named: 'device'),
          ),
        );
        final raw = verify(
          () => v1.submitSession(
            sessionId: trip.sessionId,
            userId: _user,
            carId: _car,
            telemetryStream: any(named: 'telemetryStream'),
            rawRecording: captureAny(named: 'rawRecording'),
          ),
        ).captured.single;
        expect(raw, isA<Map<String, dynamic>>());
        expect(
          (await db.getPendingTrip(trip.sessionId, userId: _user))?.status,
          'SYNCED',
        );
      },
    );

    test('mismatched JWT owner cannot drain the queue', () async {
      await _queueTrip(
        db,
        sessionId: 'wrong-owner',
        chunkCount: 1,
        motionPerChunk: 1,
      );
      final payload = base64Url
          .encode(utf8.encode(jsonEncode({'sub': 'another-user'})))
          .replaceAll('=', '');
      final mismatched = OfflineSyncEngine(
        db: db,
        userId: _user,
        token: 'header.$payload.signature',
        apiV2: v2,
        apiV1: v1,
      );
      addTearDown(mismatched.dispose);
      await mismatched.sync();
      expect(
        (await db.getPendingTrip('wrong-owner', userId: _user))?.status,
        'PENDING',
      );
      verifyNever(
        () => v1.submitSession(
          sessionId: any(named: 'sessionId'),
          userId: any(named: 'userId'),
          carId: any(named: 'carId'),
          telemetryStream: any(named: 'telemetryStream'),
          rawRecording: any(named: 'rawRecording'),
        ),
      );
    });

    test('HTTP 500 backs off only its own trip', () async {
      await _queueTrip(
        db,
        sessionId: 'trip-a',
        chunkCount: 1,
        motionPerChunk: 1,
      );
      await _queueTrip(
        db,
        sessionId: 'trip-b',
        chunkCount: 1,
        motionPerChunk: 1,
      );
      when(
        () => v1.submitSession(
          sessionId: any(named: 'sessionId'),
          userId: any(named: 'userId'),
          carId: any(named: 'carId'),
          telemetryStream: any(named: 'telemetryStream'),
          rawRecording: any(named: 'rawRecording'),
        ),
      ).thenAnswer((call) async {
        final id = call.namedArguments[#sessionId] as String;
        if (id == 'trip-a') throw _dioError(500);
        return {'session_id': id, 'status': 'RECORDED'};
      });
      await engine.sync();
      expect(
        (await db.getPendingTrip('trip-a', userId: _user))?.status,
        'PENDING',
      );
      expect(
        (await db.getPendingTrip('trip-b', userId: _user))?.status,
        'SYNCED',
      );
    });

    test('raw v1 conflict reconciles a matching recording via v2', () async {
      final trip = await _queueTrip(
        db,
        sessionId: 'raw-conflict',
        chunkCount: 1,
        motionPerChunk: 1,
      );
      when(
        () => v1.submitSession(
          sessionId: any(named: 'sessionId'),
          userId: any(named: 'userId'),
          carId: any(named: 'carId'),
          telemetryStream: any(named: 'telemetryStream'),
          rawRecording: any(named: 'rawRecording'),
        ),
      ).thenThrow(_dioError(409));
      when(() => v2.getTripDetails(trip.sessionId)).thenAnswer(
        (_) async => {
          'trip_id': trip.sessionId,
          'started_at_ms': trip.startedAtMs,
          'status': 'recording',
          'chunk_count': 0,
        },
      );
      await engine.sync();
      final saved = await db.getPendingTrip(trip.sessionId, userId: _user);
      expect(saved?.status, 'SYNCED');
      expect(jsonDecode(saved!.serverResult!)['status'], 'RECORDED');
      verify(
        () => v2.uploadChunk(
          tripId: trip.sessionId,
          sequence: 0,
          payload: any(named: 'payload'),
        ),
      ).called(1);
      verify(
        () => v2.completeTrip(
          tripId: trip.sessionId,
          endedAtMs: any(named: 'endedAtMs'),
          chunkCount: 1,
          endReason: any(named: 'endReason'),
        ),
      ).called(1);
    });

    test(
      'completed v2 conflict retains chunks when server content differs',
      () async {
        final trip = await _queueTrip(
          db,
          sessionId: 'completed-conflict',
          chunkCount: 1,
          motionPerChunk: 1,
        );
        when(
          () => v1.submitSession(
            sessionId: any(named: 'sessionId'),
            userId: any(named: 'userId'),
            carId: any(named: 'carId'),
            telemetryStream: any(named: 'telemetryStream'),
            rawRecording: any(named: 'rawRecording'),
          ),
        ).thenThrow(_dioError(409));
        when(() => v2.getTripDetails(trip.sessionId)).thenAnswer(
          (_) async => {
            'trip_id': trip.sessionId,
            'started_at_ms': trip.startedAtMs,
            'status': 'completed',
            'chunk_count': 1,
          },
        );
        when(
          () => v2.uploadChunk(
            tripId: trip.sessionId,
            sequence: 0,
            payload: any(named: 'payload'),
          ),
        ).thenThrow(_dioError(409));
        await engine.sync();
        expect(
          (await db.getPendingTrip(trip.sessionId, userId: _user))?.status,
          'FAILED_PERMANENT',
        );
        expect(
          await db.getPendingChunksForTrip(trip.sessionId, userId: _user),
          hasLength(1),
        );
      },
    );

    test(
      'oversized raw recording uses v2 and preserves chunks on rejection',
      () async {
        final start = _epoch - 11000000;
        const id = 'large-raw';
        await db.insertPendingTrip(
          PendingTripRow(
            sessionId: id,
            userId: _user,
            carId: _car,
            startedAtMs: start,
            endedAtMs: _epoch,
            createdAt: _epoch,
            endReason: 'user',
            status: 'PENDING',
            uploadAttempts: 0,
          ),
        );
        for (var sequence = 0; sequence < 1001; sequence++) {
          final points = jsonEncode(
            List.generate(
              500,
              (i) => MotionPoint(
                timestampMs: start + (sequence * 500 + i) * 20,
                accelerationIncludesGravity: true,
              ).toJson(),
            ),
          );
          await db.insertPendingChunk(
            PendingChunkRow(
              sessionId: id,
              sequence: sequence,
              gpsSamples: '[]',
              motionSamples: points,
              payloadHash: ChunkStreamBuilder.hashChunk('[]', points),
              createdAt: _epoch,
            ),
            userId: _user,
          );
        }
        when(
          () => v2.createTrip(
            tripId: id,
            startedAtMs: any(named: 'startedAtMs'),
            vehicle: any(named: 'vehicle'),
            device: any(named: 'device'),
          ),
        ).thenThrow(_dioError(422));
        await engine.sync();
        expect(
          (await db.getPendingTrip(id, userId: _user))?.status,
          'FAILED_PERMANENT',
        );
        expect(
          await db.getPendingChunksForTrip(id, userId: _user),
          hasLength(1001),
        );
        verifyNever(
          () => v1.submitSession(
            sessionId: any(named: 'sessionId'),
            userId: any(named: 'userId'),
            carId: any(named: 'carId'),
            telemetryStream: any(named: 'telemetryStream'),
            rawRecording: any(named: 'rawRecording'),
          ),
        );
      },
    );

    test('retry refuses to reopen a synced trip', () async {
      final trip = await _queueTrip(db, motionPerChunk: 1, chunkCount: 1);
      await engine.sync();
      clearInteractions(v1);
      await engine.retryTrip(trip.sessionId);
      expect(
        (await db.getPendingTrip(trip.sessionId, userId: _user))?.status,
        'SYNCED',
      );
      verifyNever(
        () => v1.submitSession(
          sessionId: any(named: 'sessionId'),
          userId: any(named: 'userId'),
          carId: any(named: 'carId'),
          telemetryStream: any(named: 'telemetryStream'),
          rawRecording: any(named: 'rawRecording'),
        ),
      );
    });

    test(
      'rescan picks up a second trip finalized while first is uploading',
      () async {
        final entered = Completer<void>();
        final release = Completer<void>();
        when(
          () => v1.submitSession(
            sessionId: any(named: 'sessionId'),
            userId: any(named: 'userId'),
            carId: any(named: 'carId'),
            telemetryStream: any(named: 'telemetryStream'),
            rawRecording: any(named: 'rawRecording'),
          ),
        ).thenAnswer((invocation) async {
          final id = invocation.namedArguments[#sessionId] as String;
          if (id == 'first') {
            entered.complete();
            await release.future;
          }
          return {'session_id': id, 'status': 'RECORDED'};
        });
        await _queueTrip(
          db,
          sessionId: 'first',
          chunkCount: 1,
          motionPerChunk: 1,
        );
        final first = engine.sync();
        await entered.future;
        await _queueTrip(
          db,
          sessionId: 'second',
          chunkCount: 1,
          motionPerChunk: 1,
        );
        final rescan = engine.sync();
        release.complete();
        await Future.wait([first, rescan]);
        expect(
          (await db.getPendingTrip('second', userId: _user))?.status,
          'SYNCED',
        );
      },
    );

    test(
      'corrupt short trip remains intact and does not block next trip',
      () async {
        await _queueTrip(
          db,
          sessionId: 'bad',
          chunkCount: 1,
          motionPerChunk: 1,
          corruptHash: true,
        );
        await _queueTrip(
          db,
          sessionId: 'good',
          chunkCount: 1,
          motionPerChunk: 1,
        );
        await engine.sync();
        expect(
          (await db.getPendingTrip('bad', userId: _user))?.status,
          'FAILED_PERMANENT',
        );
        expect(
          (await db.getPendingChunksForTrip(
            'bad',
            userId: _user,
          )).single.status,
          'PENDING',
        );
        expect(
          (await db.getPendingTrip('good', userId: _user))?.status,
          'SYNCED',
        );
      },
    );

    test('malformed JSON is isolated from next trip', () async {
      await _queueTrip(
        db,
        sessionId: 'bad-json',
        chunkCount: 1,
        motionPerChunk: 1,
      );
      await (await db.db).update(
        'pending_chunks',
        {'gps_samples': '{'},
        where: 'session_id = ?',
        whereArgs: ['bad-json'],
      );
      await _queueTrip(
        db,
        sessionId: 'good-json',
        chunkCount: 1,
        motionPerChunk: 1,
      );
      await engine.sync();
      expect(
        (await db.getPendingTrip('bad-json', userId: _user))?.status,
        'FAILED_PERMANENT',
      );
      expect(
        (await db.getPendingChunksForTrip('bad-json', userId: _user)).length,
        1,
      );
      expect(
        (await db.getPendingTrip('good-json', userId: _user))?.status,
        'SYNCED',
      );
    });

    test('mismatched v1 receipt keeps chunks', () async {
      when(
        () => v1.submitSession(
          sessionId: any(named: 'sessionId'),
          userId: any(named: 'userId'),
          carId: any(named: 'carId'),
          telemetryStream: any(named: 'telemetryStream'),
          rawRecording: any(named: 'rawRecording'),
        ),
      ).thenAnswer((_) async => {'session_id': 'other', 'status': 'PROCESSED'});
      await _queueTrip(
        db,
        sessionId: 'receipt',
        chunkCount: 1,
        motionPerChunk: 1,
      );
      await engine.sync();
      expect(
        (await db.getPendingTrip('receipt', userId: _user))?.status,
        'PENDING',
      );
      expect(
        (await db.getPendingChunksForTrip('receipt', userId: _user)).length,
        1,
      );
    });

    test('429 prevents manual retry and next trip until deadline', () async {
      var calls = 0;
      when(
        () => v1.submitSession(
          sessionId: any(named: 'sessionId'),
          userId: any(named: 'userId'),
          carId: any(named: 'carId'),
          telemetryStream: any(named: 'telemetryStream'),
          rawRecording: any(named: 'rawRecording'),
        ),
      ).thenAnswer((_) async {
        calls++;
        throw _dioError(429, retryAfter: '42');
      });
      await _queueTrip(
        db,
        sessionId: 'limited',
        chunkCount: 1,
        motionPerChunk: 1,
      );
      await _queueTrip(
        db,
        sessionId: 'waiting',
        chunkCount: 1,
        motionPerChunk: 1,
      );
      await engine.sync();
      await engine.retryTrip('limited');
      await engine.sync();
      expect(calls, 1);
      expect(
        (await db.getPendingTrip('waiting', userId: _user))?.status,
        'PENDING',
      );
    });
  });

  group('Pydantic export', () {
    test('dumps exact wire payloads for the real Python models', () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final db = await AppDatabase.open(customDbPath: ':memory:');
      final apiV2 = MockRecordingsApiV2();
      final apiV1 = MockRecordingsApiV1();
      _stubHappyPath(apiV2, apiV1);
      final engine = OfflineSyncEngine(
        db: db,
        userId: _user,
        token: testJwt(_user),
        apiV2: apiV2,
        apiV1: apiV1,
        backoff: (_) => const Duration(milliseconds: 5),
      );
      await db.upsertVehicleProfile(
        RecordingVehicleRow(
          userId: _user,
          vehicleId: 'haval_jolion_15t',
          make: 'Haval',
          model: 'Jolion',
          year: 2023,
          transmission: 'Automatic',
          fuelType: 'gasoline',
          massKg: 1550,
          displacementL: 1.5,
          turbo: 1,
          displayName: 'Джолик',
          fuelConsumptionL100Km: 8.7,
          createdAt: _epoch,
          updatedAt: _epoch,
        ),
      );
      final snapshot = jsonEncode(
        ChunkStreamBuilder.vehicleSnapshotFor(
          await db.getVehicleProfile(_user),
          carId: _car,
          owner: _user,
        ),
      );
      await _queueTrip(
        db,
        sessionId: '11111111-2222-4333-8444-555555555555',
        vehicleSnapshot: snapshot,
        motionPerChunk: 40,
        chunkCount: 3,
      );
      await _queueTrip(
        db,
        sessionId: '11111111-2222-4333-8444-666666666666',
        vehicleSnapshot: snapshot,
        motionPerChunk: 10,
        gpsPerChunk: 2,
        chunkCount: 1,
      );

      await engine.sync();

      verifyNever(() => apiV2.putVehicle(any()));
      final createCalls = verify(
        () => apiV2.createTrip(
          tripId: captureAny(named: 'tripId'),
          startedAtMs: captureAny(named: 'startedAtMs'),
          vehicle: captureAny(named: 'vehicle'),
          device: any(named: 'device'),
        ),
      ).captured;
      final uploadCalls = verify(
        () => apiV2.uploadChunk(
          tripId: captureAny(named: 'tripId'),
          sequence: captureAny(named: 'sequence'),
          payload: captureAny(named: 'payload'),
        ),
      ).captured;
      final completeCalls = verify(
        () => apiV2.completeTrip(
          tripId: captureAny(named: 'tripId'),
          endedAtMs: captureAny(named: 'endedAtMs'),
          chunkCount: captureAny(named: 'chunkCount'),
          endReason: captureAny(named: 'endReason'),
        ),
      ).captured;
      final sessionCalls = verify(
        () => apiV1.submitSession(
          sessionId: captureAny(named: 'sessionId'),
          userId: any(named: 'userId'),
          carId: any(named: 'carId'),
          telemetryStream: captureAny(named: 'telemetryStream'),
          rawRecording: captureAny(named: 'rawRecording'),
        ),
      ).captured;

      // The session call with raw_recording is the short trip (<50 samples).
      // Captured per call: sessionId, telemetryStream, rawRecording.
      final sessions = <Map<String, dynamic>>[];
      for (var i = 0; i < sessionCalls.length; i += 3) {
        sessions.add({
          'session_id': sessionCalls[i],
          'telemetry_stream': sessionCalls[i + 1],
          'raw_recording': sessionCalls[i + 2],
        });
      }
      final longSession = sessions.firstWhere(
        (s) => s['raw_recording'] == null,
      );
      final shortSession = sessions.firstWhere(
        (s) => s['raw_recording'] != null,
      );

      final export = {
        'vehicle': createCalls[2],
        // Captured per call: tripId, startedAtMs, vehicle.
        'trip_create': {
          'trip_id': createCalls[0],
          'started_at_ms': createCalls[1],
          'vehicle': createCalls[2],
        },
        'trips_create_count': createCalls.length ~/ 3,
        'chunks': [
          for (var i = 0; i < uploadCalls.length; i += 3)
            {'sequence': uploadCalls[i + 1], 'body': uploadCalls[i + 2]},
        ],
        // Captured per call: tripId, endedAtMs, chunkCount, endReason.
        'trip_complete': {
          'ended_at_ms': completeCalls[1],
          'chunk_count': completeCalls[2],
          'end_reason': completeCalls[3],
        },
        'session_long': {
          'session_id': longSession['session_id'],
          'user_id': _user,
          'car_id': _car,
          'telemetry_stream': longSession['telemetry_stream'],
          'raw_recording': longSession['raw_recording'],
        },
        'session_short': {
          'session_id': shortSession['session_id'],
          'user_id': _user,
          'car_id': _car,
          'telemetry_stream': shortSession['telemetry_stream'],
          'raw_recording': shortSession['raw_recording'],
        },
      };

      final target = File(
        Platform.environment['C2_EXPORT'] ??
            '${Directory.systemTemp.path}/c2_payloads.json',
      );
      await target.writeAsString(jsonEncode(export));

      engine.dispose();
      await db.close();
    });
  });

  group('CrashRecoveryManager', () {
    late AppDatabase db;
    late CrashRecoveryManager recovery;

    setUp(() async {
      db = await _createTestDb();
      recovery = CrashRecoveryManager(db);
    });
    tearDown(() async => db.close());

    test('detects recoverable trip < 12h old', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await db.insertActiveTrip(
        _active('recover-fresh', startedAt: now - 3600000),
      );
      final recovered = await recovery.checkForRecoverableSession(_user);
      expect(recovered?.sessionId, 'recover-fresh');
    });

    test('finalizes stale trip >= 12h old to pending_trips', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final stale = now - 13 * 3600000;
      await db.insertActiveTrip(_active('recover-stale', startedAt: stale));
      final gpsJson = _gpsJson(stale, 1);
      final motionJson = _motionJson(stale, 1);
      await db.insertChunk(
        ActiveTripChunkRow(
          sessionId: 'recover-stale',
          sequence: 0,
          telemetryStream: jsonEncode([]),
          gpsSamples: gpsJson,
          motionSamples: motionJson,
          minTimestampMs: stale,
          maxTimestampMs: stale + 60000,
          pointCount: 2,
          createdAt: stale,
        ),
        userId: _user,
      );

      expect(await recovery.checkForRecoverableSession(_user), isNull);
      expect(await db.getActiveTrip('recover-stale', userId: _user), isNull);

      final pending = await db.getPendingTrip('recover-stale', userId: _user);
      expect(pending?.endReason, 'interrupted');
      expect(pending?.status, 'PENDING');

      final chunks = await db.getPendingChunksForTrip(
        'recover-stale',
        userId: _user,
      );
      expect(chunks.single.gpsSamples, gpsJson);
      expect(chunks.single.motionSamples, motionJson);
      // The stored hash is what the sync engine re-verifies before upload.
      expect(
        chunks.single.payloadHash,
        ChunkStreamBuilder.hashChunk(gpsJson, motionJson),
      );
    });

    test('finalizes empty stale trip with deterministic fallback', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final stale = now - 13 * 3600000;
      await db.insertActiveTrip(_active('recover-empty', startedAt: stale));

      expect(await recovery.checkForRecoverableSession(_user), isNull);

      final pending = await db.getPendingTrip('recover-empty', userId: _user);
      expect(pending?.endedAtMs, stale + 1000);
      expect(pending?.endReason, 'interrupted');
    });

    test('returns chunk count for recoverable session', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await db.insertActiveTrip(
        _active('recover-chunks', startedAt: now - 7200000),
      );
      for (var i = 0; i < 3; i++) {
        await db.insertChunk(
          ActiveTripChunkRow(
            sessionId: 'recover-chunks',
            sequence: i,
            telemetryStream: jsonEncode([]),
            gpsSamples: jsonEncode([]),
            motionSamples: jsonEncode([]),
            minTimestampMs: now + i * 10000,
            maxTimestampMs: now + (i + 1) * 10000,
            pointCount: 500,
            createdAt: now,
          ),
          userId: _user,
        );
      }
      expect(
        await recovery.getRecoverableChunkCount(
          'recover-chunks',
          userId: _user,
        ),
        3,
      );
    });
  });

  group('ChunkStreamBuilder', () {
    test('sanitizes speed_source to match speed_mps presence', () {
      final points = ChunkStreamBuilder.sanitizeGps(
        [
          GpsPoint(
            timestampMs: _epoch,
            latitude: 55,
            longitude: 37,
            speedMps: null,
            speedSource: 'gps', // inconsistent on the wire
          ),
          GpsPoint(
            timestampMs: _epoch + 1000,
            latitude: 55,
            longitude: 37,
            speedMps: 12,
            speedSource: 'missing', // inconsistent on the wire
          ),
        ],
        startedAtMs: _epoch,
        endedAtMs: _epoch + 60000,
      );
      expect(points.length, 2);
      expect(points[0].speedSource, 'missing');
      expect(points[1].speedSource, 'gps');
    });

    test('drops points outside the recording interval and duplicates', () {
      final points = ChunkStreamBuilder.sanitizeGps(
        [
          GpsPoint(
            timestampMs: _epoch - 5000,
            latitude: 55,
            longitude: 37,
            speedMps: 1,
            speedSource: 'gps',
          ),
          GpsPoint(
            timestampMs: _epoch + 100,
            latitude: 55,
            longitude: 37,
            speedMps: 1,
            speedSource: 'gps',
          ),
          GpsPoint(
            timestampMs: _epoch + 100,
            latitude: 55,
            longitude: 37,
            speedMps: 1,
            speedSource: 'gps',
          ),
        ],
        startedAtMs: _epoch,
        endedAtMs: _epoch + 60000,
      );
      expect(points.length, 1);
    });

    test('normalizes end_reason to a backend literal', () {
      expect(ChunkStreamBuilder.normalizeEndReason('manual'), 'user');
      expect(
        ChunkStreamBuilder.normalizeEndReason('interrupted'),
        'interrupted',
      );
      expect(
        ChunkStreamBuilder.normalizeEndReason('duration_limit'),
        'duration_limit',
      );
    });

    test('oversized wire chunks are rejected instead of losing points', () {
      final chunk = PendingChunkRow(
        sessionId: 'x',
        sequence: 0,
        payloadHash: 'h',
        gpsSamples: _gpsJson(_epoch, 900),
        motionSamples: _motionJson(_epoch, 900),
        createdAt: _epoch,
      );
      expect(
        () => ChunkStreamBuilder.wireChunkPayload(
          chunk,
          startedAtMs: _epoch,
          endedAtMs: _epoch + 86400000,
        ),
        throwsFormatException,
      );
    });
  });
}

ActiveTripRow _active(
  String sessionId, {
  String userId = _user,
  int startedAt = 1000000,
}) => ActiveTripRow(
  sessionId: sessionId,
  userId: userId,
  carId: _car,
  startedAtMs: startedAt,
  startedAtWallMs: startedAt,
  accumulatedActiveMs: 0,
  lastCheckpointMs: startedAt,
  liveDistanceKm: 0,
  liveHarshStarts: 0,
  liveHarshBrakes: 0,
  liveBumpsCount: 0,
  createdAt: startedAt,
);
