import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/data/datasources/local/app_database.dart';
import 'package:mobile/data/services/crash_recovery_manager.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _alice = 'alice';
const _bob = 'bob';
const _epoch = 1700000000000;

ActiveTripRow _active(
  String id, {
  String owner = _alice,
  int createdAt = _epoch,
  String? snapshot,
}) => ActiveTripRow(
  sessionId: id,
  userId: owner,
  carId: 'car-$owner',
  startedAtMs: createdAt,
  startedAtWallMs: createdAt,
  accumulatedActiveMs: 0,
  lastCheckpointMs: createdAt,
  liveDistanceKm: 0,
  liveHarshStarts: 0,
  liveHarshBrakes: 0,
  liveBumpsCount: 0,
  createdAt: createdAt,
  vehicleSnapshot: snapshot,
);

ActiveTripChunkRow _chunk(String id, int sequence, int timestamp) =>
    ActiveTripChunkRow(
      sessionId: id,
      sequence: sequence,
      telemetryStream: jsonEncode([
        {'t': (timestamp - _epoch) / 1000, 'speed': 10.0},
      ]),
      gpsSamples: jsonEncode([
        {
          'timestamp_ms': timestamp,
          'latitude': 55.7558,
          'longitude': 37.6173,
          'speed_source': 'gps',
          'accuracy_m': 5.0,
          'speed_mps': 10.0,
        },
      ]),
      motionSamples: jsonEncode([
        {
          'timestamp_ms': timestamp + 10,
          'az': 0.25,
          'acceleration_includes_gravity': false,
        },
      ]),
      minTimestampMs: timestamp,
      maxTimestampMs: timestamp + 10,
      pointCount: 3,
      createdAt: timestamp + 20,
    );

PendingTripRow _pending(
  String id, {
  String owner = _alice,
  String status = 'PENDING',
  int createdAt = _epoch,
}) => PendingTripRow(
  sessionId: id,
  userId: owner,
  carId: 'car-$owner',
  startedAtMs: createdAt - 2000,
  endedAtMs: createdAt - 1000,
  createdAt: createdAt,
  endReason: 'user',
  status: status,
  uploadAttempts: 2,
  lastError: 'previous network error',
);

PendingChunkRow _pendingChunk(String id, int sequence) => PendingChunkRow(
  sessionId: id,
  sequence: sequence,
  payloadHash: 'fixture-hash-$id-$sequence',
  gpsSamples: '[{"timestamp_ms":1700000000000}]',
  motionSamples: '[]',
  minTimestampMs: _epoch,
  maxTimestampMs: _epoch,
  createdAt: _epoch + sequence,
);

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('AppDatabase v2 with real in-memory SQLite', () {
    late AppDatabase db;

    setUp(() async {
      db = await AppDatabase.open(customDbPath: ':memory:');
    });

    tearDown(() async {
      await db.close();
    });

    test(
      'active reads, mutations, finalization and child rows are owner-scoped',
      () async {
        await db.insertActiveTrip(_active('alice-active'));
        await db.insertActiveTrip(_active('bob-active', owner: _bob));
        await db.insertChunk(
          _chunk('alice-active', 0, _epoch + 1000),
          userId: _alice,
        );
        await db.insertChunk(
          _chunk('bob-active', 0, _epoch + 2000),
          userId: _bob,
        );
        final aliceBefore = (await db.getActiveTrip(
          'alice-active',
          userId: _alice,
        ))!;
        final bobBefore = (await db.getActiveTrip('bob-active', userId: _bob))!;

        expect((await db.getAnyActiveTrip(_alice))!.sessionId, 'alice-active');
        expect((await db.getAnyActiveTrip(_bob))!.sessionId, 'bob-active');
        expect(await db.getAnyActiveTrip('nobody'), isNull);
        expect(await db.getActiveTrip('alice-active', userId: _bob), isNull);
        expect(
          await db.getChunksForTrip('alice-active', userId: _bob),
          isEmpty,
        );
        expect(await db.countChunksForTrip('alice-active', userId: _bob), 0);
        expect(await db.countChunksForTrip('alice-active', userId: _alice), 1);

        await expectLater(
          db.insertActiveTrip(_active('second-alice')),
          throwsStateError,
        );
        await expectLater(
          db.insertChunk(
            _chunk('alice-active', 1, _epoch + 3000),
            userId: _bob,
          ),
          throwsStateError,
        );
        await db.updateActiveTrip(
          {'live_distance_km': 900.0},
          'alice-active',
          userId: _bob,
        );
        await expectLater(
          db.updateActiveTrip(
            {'user_id': _bob},
            'alice-active',
            userId: _alice,
          ),
          throwsArgumentError,
        );
        await expectLater(
          db.updateActiveTrip(
            {'session_id': 'stolen'},
            'alice-active',
            userId: _alice,
          ),
          throwsArgumentError,
        );
        await db.deleteChunksForTrip('alice-active', userId: _bob);
        await db.deleteActiveTrip('alice-active', userId: _bob);
        await expectLater(
          db.finalizeActiveTripToPending(
            sessionId: 'alice-active',
            userId: _bob,
            endReason: 'user',
          ),
          throwsStateError,
        );

        expect(
          (await db.getActiveTrip('alice-active', userId: _alice))!.toMap(),
          aliceBefore.toMap(),
        );
        expect(await db.countChunksForTrip('alice-active', userId: _alice), 1);
        expect(await db.getPendingTrip('alice-active', userId: _alice), isNull);
        await db.updateActiveTrip(
          {'live_distance_km': 1.25},
          'alice-active',
          userId: _alice,
        );
        expect(
          (await db.getActiveTrip(
            'alice-active',
            userId: _alice,
          ))!.liveDistanceKm,
          1.25,
        );
        await db.deleteChunksForTrip('alice-active', userId: _alice);
        expect(await db.countChunksForTrip('alice-active', userId: _alice), 0);
        await db.insertChunk(
          _chunk('alice-active', 0, _epoch + 4000),
          userId: _alice,
        );
        await db.deleteActiveTrip('alice-active', userId: _alice);
        expect(await db.getActiveTrip('alice-active', userId: _alice), isNull);
        // Check the raw table as owner-filtered reads could conceal orphaned rows.
        expect(
          await (await db.db).query(
            'active_trip_chunks',
            where: 'session_id = ?',
            whereArgs: ['alice-active'],
          ),
          isEmpty,
        );
        expect(
          (await db.getActiveTrip('bob-active', userId: _bob))!.toMap(),
          bobBefore.toMap(),
        );
        expect(await db.countChunksForTrip('bob-active', userId: _bob), 1);
      },
    );

    test(
      'pending reads, statuses, chunk access and deletes isolate owners',
      () async {
        await db.insertPendingTrip(
          _pending('alice-pending', createdAt: _epoch + 2),
        );
        await db.insertPendingTrip(
          _pending(
            'alice-failed',
            status: 'FAILED_PERMANENT',
            createdAt: _epoch + 1,
          ),
        );
        await db.insertPendingTrip(_pending('bob-pending', owner: _bob));
        await db.insertPendingChunk(
          _pendingChunk('alice-pending', 0),
          userId: _alice,
        );
        await db.insertPendingChunk(
          _pendingChunk('bob-pending', 0),
          userId: _bob,
        );
        final aliceBefore = (await db.getPendingTrip(
          'alice-pending',
          userId: _alice,
        ))!;
        final bobBefore = (await db.getPendingTrip(
          'bob-pending',
          userId: _bob,
        ))!;

        expect((await db.getPendingTrips(_alice)).map((p) => p.sessionId), [
          'alice-pending',
        ]);
        expect(
          (await db.getPendingTrips(
            _alice,
            statuses: ['PENDING', 'FAILED_PERMANENT'],
          )).map((p) => p.sessionId),
          ['alice-failed', 'alice-pending'],
        );
        expect(await db.getPendingTrips(_alice, statuses: []), isEmpty);
        expect(
          await db.getPendingTrips(_alice, statuses: ["' OR 1=1 --"]),
          isEmpty,
        );
        expect(await db.getPendingTrip('alice-pending', userId: _bob), isNull);
        expect(
          await db.getPendingChunk('alice-pending', 0, userId: _bob),
          isNull,
        );
        expect(
          await db.getPendingChunksForTrip('alice-pending', userId: _bob),
          isEmpty,
        );
        await expectLater(
          db.insertPendingChunk(
            _pendingChunk('alice-pending', 1),
            userId: _bob,
          ),
          throwsStateError,
        );
        await db.updatePendingTripStatus(
          'alice-pending',
          'SYNCED',
          userId: _bob,
        );
        await db.updatePendingTrip('alice-pending', {
          'upload_attempts': 99,
        }, userId: _bob);
        await expectLater(
          db.updatePendingTrip('alice-pending', {
            'user_id': _bob,
          }, userId: _alice),
          throwsArgumentError,
        );
        await expectLater(
          db.updatePendingTrip('alice-pending', {
            'car_id': 'stolen',
          }, userId: _alice),
          throwsArgumentError,
        );
        await db.updatePendingChunkStatus(
          'alice-pending',
          0,
          'UPLOADED',
          userId: _bob,
        );
        await db.deletePendingChunksForTrip('alice-pending', userId: _bob);
        await db.deletePendingTrip('alice-pending', userId: _bob);
        await db.markTripSynced(
          'alice-pending',
          userId: _bob,
          serverResult: '{"stolen":true}',
        );

        expect(
          (await db.getPendingTrip('alice-pending', userId: _alice))!.toMap(),
          aliceBefore.toMap(),
        );
        expect(
          (await db.getPendingChunk(
            'alice-pending',
            0,
            userId: _alice,
          ))!.toMap(),
          _pendingChunk('alice-pending', 0).toMap(),
        );
        await db.updatePendingTripStatus(
          'alice-pending',
          'UPLOADING',
          userId: _alice,
        );
        await db.updatePendingTrip('alice-pending', {
          'upload_attempts': 3,
        }, userId: _alice);
        await db.updatePendingChunkStatus(
          'alice-pending',
          0,
          'UPLOADED',
          userId: _alice,
        );
        expect(
          (await db.getPendingTrip('alice-pending', userId: _alice))!.status,
          'UPLOADING',
        );
        expect(
          (await db.getPendingTrip(
            'alice-pending',
            userId: _alice,
          ))!.uploadAttempts,
          3,
        );
        expect(
          (await db.getPendingChunk(
            'alice-pending',
            0,
            userId: _alice,
          ))!.status,
          'UPLOADED',
        );
        await db.deletePendingChunksForTrip('alice-pending', userId: _alice);
        expect(
          await db.getPendingChunksForTrip('alice-pending', userId: _alice),
          isEmpty,
        );
        await db.insertPendingChunk(
          _pendingChunk('alice-pending', 1),
          userId: _alice,
        );
        await db.deletePendingTrip('alice-pending', userId: _alice);
        expect(
          await db.getPendingTrip('alice-pending', userId: _alice),
          isNull,
        );
        expect(
          await (await db.db).query(
            'pending_chunks',
            where: 'session_id = ?',
            whereArgs: ['alice-pending'],
          ),
          isEmpty,
        );
        expect(
          (await db.getPendingTrip('bob-pending', userId: _bob))!.toMap(),
          bobBefore.toMap(),
        );
        expect(
          (await db.getPendingChunksForTrip(
            'bob-pending',
            userId: _bob,
          )).single.toMap(),
          _pendingChunk('bob-pending', 0).toMap(),
        );
      },
    );

    test(
      'finalization rolls back header and partial chunks on SQLite abort',
      () async {
        const id = 'atomic-finalize';
        const snapshot = '{"vehicle_id":"original-car","mass_kg":1450}';
        await db.insertActiveTrip(_active(id, snapshot: snapshot));
        final sourceChunks = [
          _chunk(id, 0, _epoch + 1000),
          _chunk(id, 1, _epoch + 2000),
        ];
        for (final chunk in sourceChunks) {
          await db.insertChunk(chunk, userId: _alice);
        }
        final sqlite = await db.db;
        final activeBefore = await sqlite.query('active_trip');
        final chunksBefore = await sqlite.query(
          'active_trip_chunks',
          orderBy: 'sequence',
        );
        await sqlite.execute('''
        CREATE TRIGGER reject_second_pending BEFORE INSERT ON pending_chunks
        WHEN NEW.session_id = 'atomic-finalize' AND NEW.sequence = 1
        BEGIN SELECT RAISE(ABORT, 'injected pending chunk failure'); END
      ''');

        await expectLater(
          db.finalizeActiveTripToPending(
            sessionId: id,
            userId: _alice,
            endReason: 'user',
          ),
          throwsA(isA<DatabaseException>()),
        );
        expect(await sqlite.query('active_trip'), activeBefore);
        expect(
          await sqlite.query('active_trip_chunks', orderBy: 'sequence'),
          chunksBefore,
        );
        expect(await sqlite.query('pending_trips'), isEmpty);
        expect(await sqlite.query('pending_chunks'), isEmpty);

        await sqlite.execute('DROP TRIGGER reject_second_pending');
        final pending = await db.finalizeActiveTripToPending(
          sessionId: id,
          userId: _alice,
          endReason: 'user',
          endedAtMs: _epoch + 3000,
        );
        expect(pending.sessionId, id);
        expect(pending.userId, _alice);
        expect(pending.carId, 'car-alice');
        expect(pending.vehicleSnapshot, snapshot);
        expect(pending.startedAtMs, _epoch);
        expect(pending.endedAtMs, _epoch + 3000);
        expect(pending.lastSampleTsMs, _epoch + 2010);
        expect(pending.status, 'PENDING');
        expect(pending.uploadAttempts, 0);
        expect(jsonDecode(pending.telemetryStream!), [
          {'t': 1, 'speed': 10.0},
          {'t': 2, 'speed': 10.0},
        ]);
        final persisted = await db.getPendingTrip(id, userId: _alice);
        expect(persisted!.toMap(), pending.toMap());
        final chunks = await db.getPendingChunksForTrip(id, userId: _alice);
        expect(chunks.map((c) => c.sequence), [0, 1]);
        for (var i = 0; i < chunks.length; i++) {
          expect(chunks[i].gpsSamples, sourceChunks[i].gpsSamples);
          expect(chunks[i].motionSamples, sourceChunks[i].motionSamples);
          expect(chunks[i].minTimestampMs, sourceChunks[i].minTimestampMs);
          expect(chunks[i].maxTimestampMs, sourceChunks[i].maxTimestampMs);
          expect(chunks[i].createdAt, sourceChunks[i].createdAt);
          expect(chunks[i].status, 'PENDING');
          final expectedHash = sha256
              .convert(
                utf8.encode(
                  jsonEncode({
                    'gps': jsonDecode(sourceChunks[i].gpsSamples),
                    'motion': jsonDecode(sourceChunks[i].motionSamples),
                  }),
                ),
              )
              .toString();
          expect(chunks[i].payloadHash, expectedHash);
        }
        expect(await sqlite.query('active_trip'), isEmpty);
        expect(await sqlite.query('active_trip_chunks'), isEmpty);
      },
    );

    test(
      'markTripSynced atomically saves result and removes all chunks',
      () async {
        const id = 'atomic-sync';
        await db.insertPendingTrip(_pending(id));
        await db.insertPendingChunk(_pendingChunk(id, 0), userId: _alice);
        await db.insertPendingChunk(_pendingChunk(id, 1), userId: _alice);
        await db.insertPendingTrip(_pending('bob-untouched', owner: _bob));
        await db.insertPendingChunk(
          _pendingChunk('bob-untouched', 0),
          userId: _bob,
        );
        final sqlite = await db.db;
        final headersBefore = await sqlite.query(
          'pending_trips',
          orderBy: 'session_id',
        );
        final chunksBefore = await sqlite.query(
          'pending_chunks',
          orderBy: 'session_id, sequence',
        );
        await sqlite.execute('''
        CREATE TRIGGER reject_second_delete BEFORE DELETE ON pending_chunks
        WHEN OLD.session_id = 'atomic-sync' AND OLD.sequence = 1
        BEGIN SELECT RAISE(ABORT, 'injected chunk deletion failure'); END
      ''');
        const result = '{"distance_km":1.25,"savings_rub":0}';

        await expectLater(
          db.markTripSynced(id, userId: _alice, serverResult: result),
          throwsA(isA<DatabaseException>()),
        );
        expect(
          await sqlite.query('pending_trips', orderBy: 'session_id'),
          headersBefore,
        );
        expect(
          await sqlite.query('pending_chunks', orderBy: 'session_id, sequence'),
          chunksBefore,
        );

        await sqlite.execute('DROP TRIGGER reject_second_delete');
        await db.markTripSynced(id, userId: _alice, serverResult: result);
        final synced = (await db.getPendingTrip(id, userId: _alice))!;
        expect(synced.status, 'SYNCED');
        expect(synced.serverResult, result);
        expect(synced.lastError, isNull);
        expect(synced.uploadAttempts, 2);
        expect(
          await sqlite.query(
            'pending_chunks',
            where: 'session_id = ?',
            whereArgs: [id],
          ),
          isEmpty,
        );
        expect(
          (await db.getPendingTrip('bob-untouched', userId: _bob))!.status,
          'PENDING',
        );
        expect(
          (await db.getPendingChunksForTrip(
            'bob-untouched',
            userId: _bob,
          )).length,
          1,
        );
      },
    );

    test(
      'retention keeps newest 100 even when old and isolates owner/status',
      () async {
        const now = _epoch + 100 * 86400000;
        for (var i = 0; i < 105; i++) {
          final id = 'synced-${i.toString().padLeft(3, '0')}';
          await db.insertPendingTrip(
            _pending(id, status: 'SYNCED', createdAt: _epoch + i),
          );
        }
        await db.insertPendingChunk(
          _pendingChunk('synced-000', 0),
          userId: _alice,
        );
        await db.insertPendingChunk(
          _pendingChunk('synced-104', 0),
          userId: _alice,
        );
        await db.insertPendingTrip(_pending('keep-pending'));
        await db.insertPendingTrip(
          _pending('keep-failed', status: 'FAILED_PERMANENT'),
        );
        await db.insertPendingTrip(
          _pending('bob-old-result', owner: _bob, status: 'SYNCED'),
        );
        await db.insertPendingChunk(
          _pendingChunk('bob-old-result', 0),
          userId: _bob,
        );

        expect(await db.pruneSyncedTrips(_alice, nowMs: now), 5);
        final remaining = await db.getPendingTrips(
          _alice,
          statuses: ['SYNCED'],
        );
        expect(remaining.map((p) => p.sessionId), [
          for (var i = 5; i < 105; i++)
            'synced-${i.toString().padLeft(3, '0')}',
        ]);
        expect(
          await (await db.db).query(
            'pending_chunks',
            where: 'session_id = ?',
            whereArgs: ['synced-000'],
          ),
          isEmpty,
        );
        expect(
          (await db.getPendingChunksForTrip(
            'synced-104',
            userId: _alice,
          )).length,
          1,
        );
        expect(
          (await db.getPendingTrip('keep-pending', userId: _alice))!.status,
          'PENDING',
        );
        expect(
          (await db.getPendingTrip('keep-failed', userId: _alice))!.status,
          'FAILED_PERMANENT',
        );
        expect(
          (await db.getPendingTrip('bob-old-result', userId: _bob))!.status,
          'SYNCED',
        );
        expect(
          (await db.getPendingChunksForTrip(
            'bob-old-result',
            userId: _bob,
          )).length,
          1,
        );
        expect(await db.pruneSyncedTrips(_alice, nowMs: now), 0);
      },
    );

    test(
      'retention also keeps recent and exactly-30-day results beyond 100',
      () async {
        const now = _epoch + 100 * 86400000;
        const cutoff = now - 30 * 86400000;
        for (var i = 0; i < 101; i++) {
          await db.insertPendingTrip(
            _pending('recent-$i', status: 'SYNCED', createdAt: now - i),
          );
        }
        await db.insertPendingTrip(
          _pending('at-cutoff', status: 'SYNCED', createdAt: cutoff),
        );
        await db.insertPendingTrip(
          _pending('before-cutoff', status: 'SYNCED', createdAt: cutoff - 1),
        );

        expect(await db.pruneSyncedTrips(_alice, nowMs: now), 1);
        expect(
          (await db.getPendingTrips(_alice, statuses: ['SYNCED'])).length,
          102,
        );
        expect(
          await db.getPendingTrip('recent-100', userId: _alice),
          isNotNull,
        );
        expect(await db.getPendingTrip('at-cutoff', userId: _alice), isNotNull);
        expect(
          await db.getPendingTrip('before-cutoff', userId: _alice),
          isNull,
        );
      },
    );

    test(
      'fresh recovery returns the owner row and durable count below 12h',
      () async {
        const now = _epoch + 12 * 60 * 60 * 1000 - 1;
        await db.insertActiveTrip(_active('fresh'));
        await db.insertActiveTrip(_active('bob-fresh', owner: _bob));
        await db.insertChunk(_chunk('fresh', 0, _epoch + 1000), userId: _alice);
        await db.insertChunk(_chunk('fresh', 1, _epoch + 2000), userId: _alice);
        final manager = CrashRecoveryManager(db, nowMs: () => now);
        final before = (await db.getActiveTrip('fresh', userId: _alice))!;

        final recovered = await manager.checkForRecoverableSession(_alice);
        expect(recovered!.toMap(), before.toMap());
        expect(
          await manager.getRecoverableChunkCount('fresh', userId: _alice),
          2,
        );
        expect(
          await manager.getRecoverableChunkCount('fresh', userId: _bob),
          0,
        );
        expect(
          (await manager.checkForRecoverableSession(_bob))!.sessionId,
          'bob-fresh',
        );
        expect(await manager.checkForRecoverableSession('nobody'), isNull);
        expect(await db.getPendingTrip('fresh', userId: _alice), isNull);
        expect(await db.countChunksForTrip('fresh', userId: _alice), 2);
      },
    );

    for (final extraMs in [0, 1]) {
      test(
        'stale recovery at 12h + ${extraMs}ms ends at durable sample, not now',
        () async {
          const id = 'stale';
          final now = _epoch + 12 * 60 * 60 * 1000 + extraMs;
          await db.insertActiveTrip(_active(id));
          await db.insertActiveTrip(
            _active('other-active', owner: _bob, createdAt: now - 1000),
          );
          await db.insertChunk(_chunk(id, 0, _epoch + 1000), userId: _alice);
          await db.insertChunk(_chunk(id, 1, _epoch + 4000), userId: _alice);
          // A UI/header timestamp is not proof of persisted sensor coverage.
          await db.updateActiveTrip(
            {'last_checkpoint_ms': now, 'last_sample_ts_ms': now - 1000},
            id,
            userId: _alice,
          );
          final manager = CrashRecoveryManager(db, nowMs: () => now);

          expect(await manager.checkForRecoverableSession(_alice), isNull);
          final pending = (await db.getPendingTrip(id, userId: _alice))!;
          expect(pending.endedAtMs, _epoch + 4010);
          expect(pending.lastSampleTsMs, _epoch + 4010);
          expect(pending.endedAtMs, isNot(now));
          expect(pending.endReason, 'interrupted');
          expect(pending.status, 'PENDING');
          expect(
            (await db.getPendingChunksForTrip(
              id,
              userId: _alice,
            )).map((c) => c.sequence),
            [0, 1],
          );
          expect(await db.getAnyActiveTrip(_alice), isNull);
          expect(
            await (await db.db).query(
              'active_trip_chunks',
              where: 'session_id = ?',
              whereArgs: [id],
            ),
            isEmpty,
          );
          expect((await db.getAnyActiveTrip(_bob))!.sessionId, 'other-active');
          expect(await manager.checkForRecoverableSession(_alice), isNull);
          expect((await db.getPendingTrips(_alice)).length, 1);
        },
      );
    }
  });

  test(
    'opens a real v1 file, migrates columns/indexes, and preserves all data',
    () async {
      final directory = await Directory.systemTemp.createTemp('autoxak-v1-');
      final path = '${directory.path}/recording-v1.sqlite';
      AppDatabase? migrated;
      Database? legacy;
      addTearDown(() async {
        await legacy?.close();
        await migrated?.close();
        await directory.delete(recursive: true);
      });

      // This is an independent old-schema fixture, not a v2 database relabelled v1.
      legacy = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (sqlite, version) async {
            await _createV1Schema(sqlite);
          },
        ),
      );
      final activeV1 = _active('legacy-active').toMap()
        ..remove('last_sample_ts_ms')
        ..remove('vehicle_snapshot');
      final pendingV1 = _pending('legacy-pending').toMap()
        ..remove('last_sample_ts_ms')
        ..remove('vehicle_snapshot');
      final activeChunk = _chunk('legacy-active', 0, _epoch + 1000).toMap();
      final pendingChunk = _pendingChunk('legacy-pending', 0).toMap();
      const vehicle = RecordingVehicleRow(
        userId: _alice,
        vehicleId: 'legacy-car',
        make: 'Lada',
        model: 'Vesta',
        year: 2020,
        massKg: 1350,
        createdAt: _epoch,
        updatedAt: _epoch + 1,
      );
      await legacy.insert('active_trip', activeV1);
      await legacy.insert('active_trip_chunks', activeChunk);
      await legacy.insert('pending_trips', pendingV1);
      await legacy.insert('pending_chunks', pendingChunk);
      // A v1 row predates the local-only display columns.
      await legacy.insert('recording_vehicles', vehicle.toMap()
        ..remove('display_name')
        ..remove('fuel_consumption_l_100km'));
      expect(await legacy.getVersion(), 1);
      for (final table in ['active_trip', 'pending_trips']) {
        final columns = await legacy.rawQuery('PRAGMA table_info($table)');
        expect(
          columns.map((c) => c['name']),
          isNot(contains('last_sample_ts_ms')),
        );
        expect(
          columns.map((c) => c['name']),
          isNot(contains('vehicle_snapshot')),
        );
      }
      await legacy.close();
      legacy = null;

      final opened = await AppDatabase.open(customDbPath: path);
      migrated = opened;
      final sqlite = await opened.db;
      expect(await sqlite.getVersion(), 3);
      for (final table in ['active_trip', 'pending_trips']) {
        final columns = await sqlite.rawQuery('PRAGMA table_info($table)');
        expect(
          columns.singleWhere((c) => c['name'] == 'last_sample_ts_ms')['type'],
          'INTEGER',
        );
        expect(
          columns.singleWhere((c) => c['name'] == 'vehicle_snapshot')['type'],
          'TEXT',
        );
      }
      const indexes = {
        'idx_pending_trips_user_status_created': [
          'user_id',
          'status',
          'created_at',
        ],
        'idx_active_chunks_session_seq': ['session_id', 'sequence'],
        'idx_pending_chunks_session_seq': ['session_id', 'sequence'],
      };
      for (final entry in indexes.entries) {
        final columns = await sqlite.rawQuery(
          'PRAGMA index_info(${entry.key})',
        );
        expect(columns.map((c) => c['name']), entry.value);
      }
      final active = (await opened.getActiveTrip(
        'legacy-active',
        userId: _alice,
      ))!;
      final pending = (await opened.getPendingTrip(
        'legacy-pending',
        userId: _alice,
      ))!;
      expect(active.toMap(), {
        ...activeV1,
        'last_sample_ts_ms': null,
        'vehicle_snapshot': null,
      });
      expect(pending.toMap(), {
        ...pendingV1,
        'last_sample_ts_ms': null,
        'vehicle_snapshot': null,
      });
      expect(
        (await opened.getChunksForTrip(
          'legacy-active',
          userId: _alice,
        )).single.toMap(),
        activeChunk,
      );
      expect(
        (await opened.getPendingChunksForTrip(
          'legacy-pending',
          userId: _alice,
        )).single.toMap(),
        pendingChunk,
      );
      expect(
        (await opened.getVehicleProfile(_alice))!.toMap(),
        {...vehicle.toMap(), 'display_name': null, 'fuel_consumption_l_100km': null},
      );
      final vehicleColumns = await sqlite.rawQuery(
        'PRAGMA table_info(recording_vehicles)',
      );
      expect(
        vehicleColumns.singleWhere((c) => c['name'] == 'display_name')['type'],
        'TEXT',
      );
      expect(
        vehicleColumns.singleWhere(
          (c) => c['name'] == 'fuel_consumption_l_100km',
        )['type'],
        'REAL',
      );

      // Migrated columns must be usable, not merely present in PRAGMA output.
      await opened.updateActiveTrip(
        {'last_sample_ts_ms': _epoch + 1010},
        'legacy-active',
        userId: _alice,
      );
      final finalized = await opened.finalizeActiveTripToPending(
        sessionId: 'legacy-active',
        userId: _alice,
        endReason: 'interrupted',
      );
      expect(finalized.endedAtMs, _epoch + 1010);
      expect(finalized.lastSampleTsMs, _epoch + 1010);
      await opened.close();
      final reopened = await AppDatabase.open(customDbPath: path);
      migrated = reopened;
      expect(
        (await reopened.getPendingTrip(
          'legacy-active',
          userId: _alice,
        ))!.lastSampleTsMs,
        _epoch + 1010,
      );
      expect(
        (await reopened.getPendingTrip(
          'legacy-pending',
          userId: _alice,
        ))!.toMap(),
        pending.toMap(),
      );
    },
  );
}

Future<void> _createV1Schema(Database sqlite) async {
  await sqlite.execute('''
    CREATE TABLE active_trip (
      session_id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      car_id TEXT NOT NULL,
      started_at_ms INTEGER NOT NULL,
      started_at_wall_ms INTEGER NOT NULL,
      accumulated_active_ms INTEGER NOT NULL DEFAULT 0,
      last_checkpoint_ms INTEGER NOT NULL,
      live_distance_km REAL NOT NULL DEFAULT 0.0,
      live_harsh_starts INTEGER NOT NULL DEFAULT 0,
      live_harsh_brakes INTEGER NOT NULL DEFAULT 0,
      live_bumps_count INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL
    )
  ''');
  await sqlite.execute('''
    CREATE TABLE active_trip_chunks (
      session_id TEXT NOT NULL,
      sequence INTEGER NOT NULL,
      telemetry_stream TEXT NOT NULL,
      gps_samples TEXT NOT NULL,
      motion_samples TEXT NOT NULL,
      min_timestamp_ms INTEGER NOT NULL,
      max_timestamp_ms INTEGER NOT NULL,
      point_count INTEGER NOT NULL,
      created_at INTEGER NOT NULL,
      PRIMARY KEY (session_id, sequence)
    )
  ''');
  await sqlite.execute('''
    CREATE TABLE pending_trips (
      session_id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      car_id TEXT NOT NULL,
      started_at_ms INTEGER NOT NULL,
      ended_at_ms INTEGER NOT NULL,
      created_at INTEGER NOT NULL,
      telemetry_stream TEXT,
      gps_samples TEXT,
      motion_samples TEXT,
      end_reason TEXT NOT NULL,
      status TEXT NOT NULL,
      upload_attempts INTEGER NOT NULL DEFAULT 0,
      last_error TEXT,
      last_attempt_at INTEGER,
      server_result TEXT
    )
  ''');
  await sqlite.execute('''
    CREATE TABLE pending_chunks (
      session_id TEXT NOT NULL,
      sequence INTEGER NOT NULL,
      payload_hash TEXT NOT NULL,
      gps_samples TEXT,
      motion_samples TEXT,
      min_timestamp_ms INTEGER,
      max_timestamp_ms INTEGER,
      created_at INTEGER NOT NULL,
      status TEXT NOT NULL DEFAULT 'PENDING',
      PRIMARY KEY (session_id, sequence)
    )
  ''');
  await sqlite.execute('''
    CREATE TABLE recording_vehicles (
      user_id TEXT PRIMARY KEY,
      vehicle_id TEXT NOT NULL,
      make TEXT,
      model TEXT,
      year INTEGER,
      transmission TEXT,
      fuel_type TEXT,
      mass_kg REAL,
      displacement_l REAL,
      turbo INTEGER,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    )
  ''');
}
