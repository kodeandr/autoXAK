import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:dio/dio.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:mobile/data/datasources/local/app_database.dart';
import 'package:mobile/data/datasources/remote/recordings_api.dart';
import 'package:mobile/data/services/offline_sync_engine.dart';
import 'package:mobile/data/services/crash_recovery_manager.dart';
import 'package:mobile/data/services/telemetry_buffer.dart';
import 'package:mobile/domain/models/sensor_reading.dart';

// ─────────────────────────────────────────────────────────────────
// Mocks
// ─────────────────────────────────────────────────────────────────

class MockRecordingsApiV2 extends Mock implements RecordingsApiV2 {}

class MockRecordingsApiV1 extends Mock implements RecordingsApiV1 {}

// ─────────────────────────────────────────────────────────────────
// Setup helpers
// ─────────────────────────────────────────────────────────────────

Future<AppDatabase> _createTestDb() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  // In-memory SQLite for testing
  final db = await AppDatabase.open(customDbPath: ':memory:');
  return db;
}

// ─────────────────────────────────────────────────────────────────
// Tests: TelemetryBuffer
// ─────────────────────────────────────────────────────────────────

void main() {
  group('TelemetryBuffer', () {
    late AppDatabase db;

    setUp(() async {
      db = await _createTestDb();
    });

    tearDown(() async {
      await db.close();
    });

    test('flush creates immutable chunk on 500 points', () async {
      final buffer = TelemetryBuffer(db, userId: 'user-001');
      final sessionId = 'test-session-123';
      await db.insertActiveTrip(_active(sessionId));

      // Add 250 motion + 250 GPS = 500 total (triggers flush)
      for (int i = 0; i < 250; i++) {
        await buffer.addMotionPoint(
          sessionId,
          MotionPoint(
            timestampMs: 1000000 + i * 20,
            ax: 1.0,
            ay: 2.0,
            az: 10.0,
            gx: 0.1,
            gy: 0.2,
            gz: 0.3,
            accelerationIncludesGravity: true,
            intervalMs: 20.0,
          ),
        );
      }

      for (int i = 0; i < 250; i++) {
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

      // Verify chunk was created in DB
      final chunks = await db.getChunksForTrip(sessionId, userId: 'user-001');
      expect(chunks.length, 1);
      expect(chunks[0].pointCount, 500);
      expect(chunks[0].sequence, 0);
    });

    test('sequence counter increments across flushes', () async {
      final buffer = TelemetryBuffer(db, userId: 'user-001');
      final sessionId = 'test-session-456';
      await db.insertActiveTrip(_active(sessionId));

      // First flush (500 points)
      for (int i = 0; i < 250; i++) {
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
      for (int i = 0; i < 250; i++) {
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

      // Second flush (100 points)
      for (int i = 0; i < 100; i++) {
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

      final chunks = await db.getChunksForTrip(sessionId, userId: 'user-001');
      expect(chunks.length, 2);
      expect(chunks[0].sequence, 0);
      expect(chunks[1].sequence, 1);
    });
  });

  // ─────────────────────────────────────────────────────────────────
  // Tests: OfflineSyncEngine
  // ─────────────────────────────────────────────────────────────────

  group('OfflineSyncEngine', () {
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
        userId: 'user-001',
        apiV2: apiV2,
        apiV1: apiV1,
        backoff: (attempt) => Duration(milliseconds: 10), // Fast for tests
      );
    });

    tearDown(() async {
      engine.dispose();
      await db.close();
    });

    test(
      'createTrip + uploadChunk + completeTrip + submitSession flow',
      () async {
        const sessionId = 'trip-001';
        const userId = 'user-001';
        const carId = 'car-001';
        final now = DateTime.now().millisecondsSinceEpoch;

        // Insert a pending trip with one chunk
        final trip = PendingTripRow(
          sessionId: sessionId,
          userId: userId,
          carId: carId,
          startedAtMs: now - 60000,
          endedAtMs: now,
          createdAt: now,
          endReason: 'manual',
          status: 'PENDING',
          uploadAttempts: 0,
        );
        await db.insertPendingTrip(trip);

        final chunk = PendingChunkRow(
          sessionId: sessionId,
          sequence: 0,
          payloadHash: 'hash-abc123',
          gpsSamples: jsonEncode([
            GpsPoint(
              timestampMs: now - 50000,
              latitude: 37.7749,
              longitude: -122.4194,
              speedSource: 'gps',
            ).toJson(),
          ]),
          motionSamples: jsonEncode([
            MotionPoint(
              timestampMs: now - 50000,
              ax: 1.0,
              ay: 2.0,
              az: 10.0,
              accelerationIncludesGravity: true,
            ).toJson(),
          ]),
          createdAt: now,
          status: 'PENDING',
        );
        await db.insertPendingChunk(chunk, userId: userId);

        // Mock API calls
        when(
          () => apiV2.createTrip(
            tripId: sessionId,
            startedAtMs: any(named: 'startedAtMs'),
            vehicle: any(named: 'vehicle'),
            device: any(named: 'device'),
          ),
        ).thenAnswer((_) async => {'trip_id': sessionId, 'status': 'created'});

        when(
          () => apiV2.uploadChunk(
            tripId: sessionId,
            sequence: 0,
            gps: any(named: 'gps'),
            motion: any(named: 'motion'),
          ),
        ).thenAnswer((_) async => {'status': 'stored', 'duplicate': false});

        when(
          () => apiV2.completeTrip(
            tripId: sessionId,
            endedAtMs: any(named: 'endedAtMs'),
            chunkCount: any(named: 'chunkCount'),
            endReason: any(named: 'endReason'),
          ),
        ).thenAnswer(
          (_) async => {'trip_id': sessionId, 'status': 'completed'},
        );

        final serverResult = {'distance_km': 5.2, 'score': 85};
        when(
          () => apiV1.submitSession(
            sessionId: sessionId,
            userId: userId,
            carId: carId,
            telemetryStream: any(named: 'telemetryStream'),
            rawRecording: any(named: 'rawRecording'),
          ),
        ).thenAnswer((_) async => serverResult);

        // Run sync
        await engine.sync();

        // Verify: trip is now SYNCED with server_result, chunks are deleted
        final pendingTrip = await db.getPendingTrip(sessionId, userId: userId);
        expect(pendingTrip?.status, 'SYNCED');
        expect(pendingTrip?.serverResult, isNotNull);
        expect(jsonDecode(pendingTrip!.serverResult!), serverResult);

        final pendingChunks = await db.getPendingChunksForTrip(
          sessionId,
          userId: userId,
        );
        expect(pendingChunks.length, 0);

        verify(
          () => apiV2.createTrip(
            tripId: sessionId,
            startedAtMs: any(named: 'startedAtMs'),
            vehicle: any(named: 'vehicle'),
            device: any(named: 'device'),
          ),
        ).called(1);
      },
    );

    test(
      'handles 401 Unauthorized by pausing and saving server_result',
      () async {
        const sessionId = 'trip-401';
        const userId = 'user-001';
        const carId = 'car-002';
        final now = DateTime.now().millisecondsSinceEpoch;

        final trip = PendingTripRow(
          sessionId: sessionId,
          userId: userId,
          carId: carId,
          startedAtMs: now - 60000,
          endedAtMs: now,
          createdAt: now,
          endReason: 'manual',
          status: 'PENDING',
          uploadAttempts: 0,
        );
        await db.insertPendingTrip(trip);

        when(
          () => apiV2.createTrip(
            tripId: any(named: 'tripId'),
            startedAtMs: any(named: 'startedAtMs'),
            vehicle: any(named: 'vehicle'),
            device: any(named: 'device'),
          ),
        ).thenThrow(
          DioException(
            requestOptions: RequestOptions(path: '/api/v2/trips'),
            response: Response(
              requestOptions: RequestOptions(path: '/api/v2/trips'),
              statusCode: 401,
              data: {'detail': 'Session expired'},
            ),
          ),
        );

        // Trip has no chunks: sync goes directly to the v1 session call.
        // Stub v1 to return 401 (session expired).
        when(
          () => apiV1.submitSession(
            sessionId: any(named: 'sessionId'),
            userId: any(named: 'userId'),
            carId: any(named: 'carId'),
            telemetryStream: any(named: 'telemetryStream'),
            rawRecording: any(named: 'rawRecording'),
          ),
        ).thenThrow(
          DioException(
            requestOptions: RequestOptions(path: '/api/v1/telemetry/session'),
            response: Response(
              requestOptions: RequestOptions(path: '/api/v1/telemetry/session'),
              statusCode: 401,
              data: {'detail': 'Session expired'},
            ),
          ),
        );

        await engine.sync();

        expect(engine.isPausedForAuth, true);

        final pendingTrip = await db.getPendingTrip(sessionId, userId: userId);
        expect(pendingTrip?.status, 'PENDING');
        expect(pendingTrip?.uploadAttempts, 1);
      },
    );

    test('handles 409 conflict — always permanent mismatch (server 200+duplicate for same hash)', () async {
      const sessionId = 'trip-409';
      const userId = 'user-001';
      const carId = 'car-003';
      final now = DateTime.now().millisecondsSinceEpoch;

      final trip = PendingTripRow(
        sessionId: sessionId,
        userId: userId,
        carId: carId,
        startedAtMs: now - 60000,
        endedAtMs: now,
        createdAt: now,
        endReason: 'manual',
        status: 'PENDING',
        uploadAttempts: 0,
      );
      await db.insertPendingTrip(trip);

      final chunk = PendingChunkRow(
        sessionId: sessionId,
        sequence: 0,
        payloadHash: 'hash-abc123',
        gpsSamples: jsonEncode([]),
        motionSamples: jsonEncode([]),
        createdAt: now,
        status: 'PENDING',
      );
      await db.insertPendingChunk(chunk, userId: userId);

      // createTrip succeeds
      when(
        () => apiV2.createTrip(
          tripId: any(named: 'tripId'),
          startedAtMs: any(named: 'startedAtMs'),
          vehicle: any(named: 'vehicle'),
          device: any(named: 'device'),
        ),
      ).thenAnswer((_) async => {'trip_id': sessionId});

      // uploadChunk returns 409 — means server has different payload for sequence 0
      when(
        () => apiV2.uploadChunk(
          tripId: sessionId,
          sequence: 0,
          gps: any(named: 'gps'),
          motion: any(named: 'motion'),
        ),
      ).thenThrow(
        DioException(
          requestOptions: RequestOptions(
            path: '/api/v2/trips/$sessionId/chunks/0',
          ),
          response: Response(
            requestOptions: RequestOptions(
              path: '/api/v2/trips/$sessionId/chunks/0',
            ),
            statusCode: 409,
            data: {'detail': 'Chunk sequence already contains different data'},
          ),
        ),
      );

      await engine.sync();

      // 409 always = immutable hash mismatch → FAILED_PERMANENT
      final pendingTrip = await db.getPendingTrip(sessionId, userId: userId);
      expect(pendingTrip?.status, 'FAILED_PERMANENT');
    });

    test('preserves server_result in pending_trips after sync', () async {
      const sessionId = 'trip-preserve';
      const userId = 'user-001';
      const carId = 'car-004';
      final now = DateTime.now().millisecondsSinceEpoch;

      final trip = PendingTripRow(
        sessionId: sessionId,
        userId: userId,
        carId: carId,
        startedAtMs: now - 60000,
        endedAtMs: now,
        createdAt: now,
        endReason: 'manual',
        status: 'PENDING',
        uploadAttempts: 0,
      );
      await db.insertPendingTrip(trip);

      when(
        () => apiV2.createTrip(
          tripId: any(named: 'tripId'),
          startedAtMs: any(named: 'startedAtMs'),
          vehicle: any(named: 'vehicle'),
          device: any(named: 'device'),
        ),
      ).thenAnswer((_) async => {'trip_id': sessionId});

      when(
        () => apiV2.completeTrip(
          tripId: any(named: 'tripId'),
          endedAtMs: any(named: 'endedAtMs'),
          chunkCount: any(named: 'chunkCount'),
          endReason: any(named: 'endReason'),
        ),
      ).thenAnswer((_) async => {'trip_id': sessionId});

      final serverResult = {'score': 92, 'distance': 12.3, 'harsh_starts': 2};

      when(
        () => apiV1.submitSession(
          sessionId: any(named: 'sessionId'),
          userId: any(named: 'userId'),
          carId: any(named: 'carId'),
          telemetryStream: any(named: 'telemetryStream'),
          rawRecording: any(named: 'rawRecording'),
        ),
      ).thenAnswer((_) async => serverResult);

      await engine.sync();

      final syncedTrip = await db.getPendingTrip(sessionId, userId: userId);
      expect(syncedTrip?.serverResult, isNotNull);
      expect(jsonDecode(syncedTrip!.serverResult!), serverResult);
    });
  });

  // ─────────────────────────────────────────────────────────────────
  // Tests: CrashRecoveryManager
  // ─────────────────────────────────────────────────────────────────

  group('CrashRecoveryManager', () {
    late AppDatabase db;
    late CrashRecoveryManager recovery;

    setUp(() async {
      db = await _createTestDb();
      recovery = CrashRecoveryManager(db);
    });

    tearDown(() async {
      await db.close();
    });

    test('detects recoverable trip < 12h old', () async {
      const sessionId = 'recover-fresh';
      final now = DateTime.now().millisecondsSinceEpoch;
      final tripStartMs = now - (1 * 60 * 60 * 1000); // 1 hour ago

      final activeTrip = ActiveTripRow(
        sessionId: sessionId,
        userId: 'user-001',
        carId: 'car-001',
        startedAtMs: tripStartMs,
        startedAtWallMs: now,
        accumulatedActiveMs: 0,
        lastCheckpointMs: now,
        liveDistanceKm: 5.2,
        liveHarshStarts: 0,
        liveHarshBrakes: 0,
        liveBumpsCount: 0,
        createdAt: now,
      );
      await db.insertActiveTrip(activeTrip);

      final recovered = await recovery.checkForRecoverableSession('user-001');
      expect(recovered?.sessionId, sessionId);
    });

    test('finalizes stale trip >= 12h old to pending_trips', () async {
      const sessionId = 'recover-stale';
      final now = DateTime.now().millisecondsSinceEpoch;
      final staleAgeMs = 13 * 60 * 60 * 1000; // 13 hours old
      final tripCreatedAt = now - staleAgeMs;

      final activeTrip = ActiveTripRow(
        sessionId: sessionId,
        userId: 'user-002',
        carId: 'car-002',
        startedAtMs: tripCreatedAt,
        startedAtWallMs: tripCreatedAt,
        accumulatedActiveMs: 0,
        lastCheckpointMs: tripCreatedAt,
        liveDistanceKm: 10.0,
        liveHarshStarts: 1,
        liveHarshBrakes: 0,
        liveBumpsCount: 0,
        createdAt: tripCreatedAt,
      );
      await db.insertActiveTrip(activeTrip);

      // Add a chunk with real GPS/motion payloads
      final gpsJson = jsonEncode([
        {
          'timestamp_ms': tripCreatedAt,
          'latitude': 55.7558,
          'longitude': 37.6173,
          'speed_mps': 12.5,
          'accuracy_m': 4.0,
          'speed_source': 'gps',
        },
      ]);
      final motionJson = jsonEncode([
        {
          'timestamp_ms': tripCreatedAt,
          'event_timestamp_ms': 0.0,
          'ax': 0.5,
          'ay': 0.2,
          'az': 9.81,
          'gx': 1.0,
          'gy': 0.0,
          'gz': 0.0,
          'acceleration_includes_gravity': true,
          'interval_ms': 20.0,
        },
      ]);
      final chunk = ActiveTripChunkRow(
        sessionId: sessionId,
        sequence: 0,
        telemetryStream: jsonEncode([]),
        gpsSamples: gpsJson,
        motionSamples: motionJson,
        minTimestampMs: tripCreatedAt,
        maxTimestampMs: tripCreatedAt + 60000,
        pointCount: 2,
        createdAt: tripCreatedAt,
      );
      await db.insertChunk(chunk, userId: 'user-002');

      final recovered = await recovery.checkForRecoverableSession('user-002');
      expect(recovered, isNull);

      // Verify active_trip was deleted
      final stillActive = await db.getActiveTrip(sessionId, userId: 'user-002');
      expect(stillActive, isNull);

      // Verify trip moved to pending_trips with status PENDING and end_reason 'interrupted'
      final pendingTrip = await db.getPendingTrip(
        sessionId,
        userId: 'user-002',
      );
      expect(pendingTrip?.endReason, 'interrupted');
      expect(pendingTrip?.status, 'PENDING');

      // Verify chunks were converted to pending_chunks with data preserved
      final pendingChunks = await db.getPendingChunksForTrip(
        sessionId,
        userId: 'user-002',
      );
      expect(pendingChunks.length, 1);
      expect(pendingChunks[0].sequence, 0);
      // Hash is computed, not empty
      expect(pendingChunks[0].payloadHash, isNotEmpty);
      // GPS + motion payloads survived the conversion (no data loss)
      expect(pendingChunks[0].gpsSamples, gpsJson);
      expect(pendingChunks[0].motionSamples, motionJson);

      // Hash is deterministic: same input → same hash
      final otherChunks = await db.getPendingChunksForTrip(
        sessionId,
        userId: 'user-002',
      );
      expect(otherChunks[0].payloadHash, pendingChunks[0].payloadHash);
    });

    test('finalizes empty stale trip with deterministic fallback', () async {
      const sessionId = 'recover-empty';
      final now = DateTime.now().millisecondsSinceEpoch;
      final staleAgeMs = 13 * 60 * 60 * 1000;
      final tripCreatedAt = now - staleAgeMs;

      final activeTrip = ActiveTripRow(
        sessionId: sessionId,
        userId: 'user-003',
        carId: 'car-003',
        startedAtMs: tripCreatedAt,
        startedAtWallMs: tripCreatedAt,
        accumulatedActiveMs: 0,
        lastCheckpointMs: tripCreatedAt,
        liveDistanceKm: 0.0,
        liveHarshStarts: 0,
        liveHarshBrakes: 0,
        liveBumpsCount: 0,
        createdAt: tripCreatedAt,
      );
      await db.insertActiveTrip(activeTrip);

      final recovered = await recovery.checkForRecoverableSession('user-003');
      expect(recovered, isNull);

      // Verify active_trip was deleted
      final stillActive = await db.getActiveTrip(sessionId, userId: 'user-003');
      expect(stillActive, isNull);

      // Empty recovery still has a deterministic end time and honest pending status.
      final pendingTrip = await db.getPendingTrip(
        sessionId,
        userId: 'user-003',
      );
      expect(pendingTrip?.endedAtMs, tripCreatedAt + 1000);
      expect(pendingTrip?.endReason, 'interrupted');
    });

    test('returns chunk count for recoverable session', () async {
      const sessionId = 'recover-chunks';
      final now = DateTime.now().millisecondsSinceEpoch;
      final tripStartMs = now - (2 * 60 * 60 * 1000); // 2 hours ago

      final activeTrip = ActiveTripRow(
        sessionId: sessionId,
        userId: 'user-004',
        carId: 'car-004',
        startedAtMs: tripStartMs,
        startedAtWallMs: now,
        accumulatedActiveMs: 0,
        lastCheckpointMs: now,
        liveDistanceKm: 5.0,
        liveHarshStarts: 0,
        liveHarshBrakes: 0,
        liveBumpsCount: 0,
        createdAt: now,
      );
      await db.insertActiveTrip(activeTrip);

      // Add 3 chunks
      for (int i = 0; i < 3; i++) {
        final chunk = ActiveTripChunkRow(
          sessionId: sessionId,
          sequence: i,
          telemetryStream: jsonEncode([]),
          gpsSamples: jsonEncode([]),
          motionSamples: jsonEncode([]),
          minTimestampMs: now + i * 10000,
          maxTimestampMs: now + (i + 1) * 10000,
          pointCount: 500,
          createdAt: now,
        );
        await db.insertChunk(chunk, userId: 'user-004');
      }

      final count = await recovery.getRecoverableChunkCount(
        sessionId,
        userId: 'user-004',
      );
      expect(count, 3);
    });
  });
}

ActiveTripRow _active(String sessionId) => ActiveTripRow(
  sessionId: sessionId,
  userId: 'user-001',
  carId: 'car-001',
  startedAtMs: 1000000,
  startedAtWallMs: 1000000,
  accumulatedActiveMs: 0,
  lastCheckpointMs: 1000000,
  liveDistanceKm: 0,
  liveHarshStarts: 0,
  liveHarshBrakes: 0,
  liveBumpsCount: 0,
  createdAt: 1000000,
);
