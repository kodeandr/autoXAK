/// SQLite database — plain sqflite, no code generation required.
/// Tables: active_trip, active_trip_chunks, pending_trips, pending_chunks,
///         recording_vehicles
///
/// Uses sqflite on Android/iOS and sqflite_common_ffi on Windows/Linux desktop.
library;

import 'dart:io';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// ─────────────────────────────────────────────────────────────────
// Row data classes (plain Dart — no codegen)
// ─────────────────────────────────────────────────────────────────

class ActiveTripRow {
  final String sessionId;
  final String userId;
  final String carId;
  final int startedAtMs;
  final int startedAtWallMs;
  final int accumulatedActiveMs;
  final int lastCheckpointMs;
  final double liveDistanceKm;
  final int liveHarshStarts;
  final int liveHarshBrakes;
  final int liveBumpsCount;
  final int createdAt;
  final int? lastSampleTsMs;
  final String? vehicleSnapshot;

  const ActiveTripRow({
    required this.sessionId,
    required this.userId,
    required this.carId,
    required this.startedAtMs,
    required this.startedAtWallMs,
    required this.accumulatedActiveMs,
    required this.lastCheckpointMs,
    required this.liveDistanceKm,
    required this.liveHarshStarts,
    required this.liveHarshBrakes,
    required this.liveBumpsCount,
    required this.createdAt,
    this.lastSampleTsMs,
    this.vehicleSnapshot,
  });

  factory ActiveTripRow.fromMap(Map<String, dynamic> m) => ActiveTripRow(
    sessionId: m['session_id'] as String,
    userId: m['user_id'] as String,
    carId: m['car_id'] as String,
    startedAtMs: m['started_at_ms'] as int,
    startedAtWallMs: m['started_at_wall_ms'] as int,
    accumulatedActiveMs: m['accumulated_active_ms'] as int? ?? 0,
    lastCheckpointMs: m['last_checkpoint_ms'] as int,
    liveDistanceKm: (m['live_distance_km'] as num?)?.toDouble() ?? 0.0,
    liveHarshStarts: m['live_harsh_starts'] as int? ?? 0,
    liveHarshBrakes: m['live_harsh_brakes'] as int? ?? 0,
    liveBumpsCount: m['live_bumps_count'] as int? ?? 0,
    lastSampleTsMs: m['last_sample_ts_ms'] as int?,
    vehicleSnapshot: m['vehicle_snapshot'] as String?,
    createdAt: m['created_at'] as int,
  );

  Map<String, dynamic> toMap() => {
    'session_id': sessionId,
    'user_id': userId,
    'car_id': carId,
    'started_at_ms': startedAtMs,
    'started_at_wall_ms': startedAtWallMs,
    'accumulated_active_ms': accumulatedActiveMs,
    'last_checkpoint_ms': lastCheckpointMs,
    'live_distance_km': liveDistanceKm,
    'live_harsh_starts': liveHarshStarts,
    'live_harsh_brakes': liveHarshBrakes,
    'live_bumps_count': liveBumpsCount,
    'last_sample_ts_ms': lastSampleTsMs,
    'vehicle_snapshot': vehicleSnapshot,
    'created_at': createdAt,
  };
}

class ActiveTripChunkRow {
  final String sessionId;
  final int sequence;
  final String telemetryStream; // JSON
  final String gpsSamples; // JSON
  final String motionSamples; // JSON
  final int minTimestampMs;
  final int maxTimestampMs;
  final int pointCount;
  final int createdAt;

  const ActiveTripChunkRow({
    required this.sessionId,
    required this.sequence,
    required this.telemetryStream,
    required this.gpsSamples,
    required this.motionSamples,
    required this.minTimestampMs,
    required this.maxTimestampMs,
    required this.pointCount,
    required this.createdAt,
  });

  factory ActiveTripChunkRow.fromMap(Map<String, dynamic> m) =>
      ActiveTripChunkRow(
        sessionId: m['session_id'] as String,
        sequence: m['sequence'] as int,
        telemetryStream: m['telemetry_stream'] as String,
        gpsSamples: m['gps_samples'] as String,
        motionSamples: m['motion_samples'] as String,
        minTimestampMs: m['min_timestamp_ms'] as int,
        maxTimestampMs: m['max_timestamp_ms'] as int,
        pointCount: m['point_count'] as int,
        createdAt: m['created_at'] as int,
      );

  Map<String, dynamic> toMap() => {
    'session_id': sessionId,
    'sequence': sequence,
    'telemetry_stream': telemetryStream,
    'gps_samples': gpsSamples,
    'motion_samples': motionSamples,
    'min_timestamp_ms': minTimestampMs,
    'max_timestamp_ms': maxTimestampMs,
    'point_count': pointCount,
    'created_at': createdAt,
  };
}

class PendingTripRow {
  final String sessionId;
  final String userId;
  final String carId;
  final int startedAtMs;
  final int endedAtMs;
  final int createdAt;
  final int? lastSampleTsMs;
  final String? vehicleSnapshot;
  final String? telemetryStream;
  final String? gpsSamples;
  final String? motionSamples;
  final String endReason;
  final String status;
  final int uploadAttempts;
  final String? lastError;
  final int? lastAttemptAt;
  final String? serverResult;

  const PendingTripRow({
    required this.sessionId,
    required this.userId,
    required this.carId,
    required this.startedAtMs,
    required this.endedAtMs,
    required this.createdAt,
    this.lastSampleTsMs,
    this.vehicleSnapshot,
    this.telemetryStream,
    this.gpsSamples,
    this.motionSamples,
    required this.endReason,
    required this.status,
    required this.uploadAttempts,
    this.lastError,
    this.lastAttemptAt,
    this.serverResult,
  });

  factory PendingTripRow.fromMap(Map<String, dynamic> m) => PendingTripRow(
    sessionId: m['session_id'] as String,
    userId: m['user_id'] as String,
    carId: m['car_id'] as String,
    startedAtMs: m['started_at_ms'] as int,
    endedAtMs: m['ended_at_ms'] as int,
    lastSampleTsMs: m['last_sample_ts_ms'] as int?,
    vehicleSnapshot: m['vehicle_snapshot'] as String?,
    createdAt: m['created_at'] as int,
    telemetryStream: m['telemetry_stream'] as String?,
    gpsSamples: m['gps_samples'] as String?,
    motionSamples: m['motion_samples'] as String?,
    endReason: m['end_reason'] as String,
    status: m['status'] as String,
    uploadAttempts: m['upload_attempts'] as int? ?? 0,
    lastError: m['last_error'] as String?,
    lastAttemptAt: m['last_attempt_at'] as int?,
    serverResult: m['server_result'] as String?,
  );

  Map<String, dynamic> toMap() => {
    'session_id': sessionId,
    'user_id': userId,
    'car_id': carId,
    'started_at_ms': startedAtMs,
    'ended_at_ms': endedAtMs,
    'last_sample_ts_ms': lastSampleTsMs,
    'vehicle_snapshot': vehicleSnapshot,
    'created_at': createdAt,
    'telemetry_stream': telemetryStream,
    'gps_samples': gpsSamples,
    'motion_samples': motionSamples,
    'end_reason': endReason,
    'status': status,
    'upload_attempts': uploadAttempts,
    'last_error': lastError,
    'last_attempt_at': lastAttemptAt,
    'server_result': serverResult,
  };
}

class PendingChunkRow {
  final String sessionId;
  final int sequence;
  final String payloadHash;
  final String? gpsSamples;
  final String? motionSamples;
  final int? minTimestampMs;
  final int? maxTimestampMs;
  final int createdAt;
  final String status;

  const PendingChunkRow({
    required this.sessionId,
    required this.sequence,
    required this.payloadHash,
    this.gpsSamples,
    this.motionSamples,
    this.minTimestampMs,
    this.maxTimestampMs,
    required this.createdAt,
    this.status = 'PENDING',
  });

  factory PendingChunkRow.fromMap(Map<String, dynamic> m) => PendingChunkRow(
    sessionId: m['session_id'] as String,
    sequence: m['sequence'] as int,
    payloadHash: m['payload_hash'] as String,
    gpsSamples: m['gps_samples'] as String?,
    motionSamples: m['motion_samples'] as String?,
    minTimestampMs: m['min_timestamp_ms'] as int?,
    maxTimestampMs: m['max_timestamp_ms'] as int?,
    createdAt: m['created_at'] as int,
    status: m['status'] as String? ?? 'PENDING',
  );

  Map<String, dynamic> toMap() => {
    'session_id': sessionId,
    'sequence': sequence,
    'payload_hash': payloadHash,
    'gps_samples': gpsSamples,
    'motion_samples': motionSamples,
    'min_timestamp_ms': minTimestampMs,
    'max_timestamp_ms': maxTimestampMs,
    'created_at': createdAt,
    'status': status,
  };
}

class RecordingVehicleRow {
  final String userId;
  final String vehicleId;
  final String? make;
  final String? model;
  final int? year;
  final String? transmission;
  final String? fuelType;
  final double? massKg;
  final double? displacementL;
  final int? turbo; // 0=false, 1=true, null=unknown
  final String? displayName; // local UI only, never sent on the v2 wire
  final double? fuelConsumptionL100Km; // local UI only, never sent on v2
  final int createdAt;
  final int updatedAt;

  const RecordingVehicleRow({
    required this.userId,
    required this.vehicleId,
    this.make,
    this.model,
    this.year,
    this.transmission,
    this.fuelType,
    this.massKg,
    this.displacementL,
    this.turbo,
    this.displayName,
    this.fuelConsumptionL100Km,
    required this.createdAt,
    required this.updatedAt,
  });

  factory RecordingVehicleRow.fromMap(Map<String, dynamic> m) =>
      RecordingVehicleRow(
        userId: m['user_id'] as String,
        vehicleId: m['vehicle_id'] as String,
        make: m['make'] as String?,
        model: m['model'] as String?,
        year: m['year'] as int?,
        transmission: m['transmission'] as String?,
        fuelType: m['fuel_type'] as String?,
        massKg: (m['mass_kg'] as num?)?.toDouble(),
        displacementL: (m['displacement_l'] as num?)?.toDouble(),
        turbo: m['turbo'] as int?,
        displayName: m['display_name'] as String?,
        fuelConsumptionL100Km: (m['fuel_consumption_l_100km'] as num?)
            ?.toDouble(),
        createdAt: m['created_at'] as int,
        updatedAt: m['updated_at'] as int,
      );

  Map<String, dynamic> toMap() => {
    'user_id': userId,
    'vehicle_id': vehicleId,
    'make': make,
    'model': model,
    'year': year,
    'transmission': transmission,
    'fuel_type': fuelType,
    'mass_kg': massKg,
    'displacement_l': displacementL,
    'turbo': turbo,
    'display_name': displayName,
    'fuel_consumption_l_100km': fuelConsumptionL100Km,
    'created_at': createdAt,
    'updated_at': updatedAt,
  };

  /// The v2 wire profile: exactly the fields of `app.schemas.recordings.VehicleProfile`,
  /// whose model forbids extras. `display_name` and `fuel_consumption_l_100km`
  /// are local-UI columns and must never appear here.
  Map<String, dynamic> toWireProfile() {
    const allowedFuelTypes = {'gasoline', 'diesel', 'unknown'};
    final fuel = allowedFuelTypes.contains(fuelType) ? fuelType! : 'unknown';
    return {
      'vehicle_id': vehicleId,
      if (make != null && make!.isNotEmpty) 'make': make,
      if (model != null && model!.isNotEmpty) 'model': model,
      if (year != null && year! >= 1900 && year! <= 2100) 'year': year,
      if (transmission != null && transmission!.isNotEmpty)
        'transmission': transmission,
      'fuel_type': fuel,
      if (massKg != null && massKg! >= 200 && massKg! <= 10000)
        'mass_kg': massKg,
      if (displacementL != null &&
          displacementL! >= 0.3 &&
          displacementL! <= 12)
        'displacement_l': displacementL,
      if (turbo != null) 'turbo': turbo == 1,
    };
  }
}

// ─────────────────────────────────────────────────────────────────
// AppDatabase  (plain sqflite, no Drift codegen needed)
// ─────────────────────────────────────────────────────────────────

class AppDatabase {
  static const _dbName = 'autoXAK_recording.db';
  static const _schemaVersion = 3;

  final String? _customDbPath;
  Future<Database>? _opening;

  AppDatabase({String? customDbPath}) : _customDbPath = customDbPath;

  /// Open (or create) the database.
  Future<Database> get db => _opening ??= _open();

  static Future<AppDatabase> open({String? customDbPath}) async {
    final instance = AppDatabase(customDbPath: customDbPath);
    await instance.db; // force open
    return instance;
  }

  Future<Database> _open() async {
    final DatabaseFactory factory;
    if (!kIsWeb && (Platform.isWindows || Platform.isLinux)) {
      sqfliteFfiInit();
      factory = databaseFactoryFfi;
    } else {
      // Android/iOS register the native sqflite factory at plugin startup.
      factory = databaseFactory;
    }
    final dbPath =
        _customDbPath ?? '${await factory.getDatabasesPath()}/$_dbName';
    return factory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: _schemaVersion,
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
      ),
    );
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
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
        created_at INTEGER NOT NULL,
        last_sample_ts_ms INTEGER,
        vehicle_snapshot TEXT
      )
    ''');

    await db.execute('''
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

    await db.execute('''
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
        server_result TEXT,
        last_sample_ts_ms INTEGER,
        vehicle_snapshot TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE pending_chunks (
        session_id TEXT NOT NULL,
        sequence INTEGER NOT NULL,
        payload_hash TEXT NOT NULL,
        gps_samples TEXT,
        motion_samples TEXT,
        min_timestamp_ms INTEGER,
        max_timestamp_ms INTEGER,
        created_at INTEGER NOT NULL,
        status TEXT NOT NULL DEFAULT "PENDING",
        PRIMARY KEY (session_id, sequence)
      )
    ''');

    await db.execute('''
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
        display_name TEXT,
        fuel_consumption_l_100km REAL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await _createIndexes(db);
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      for (final table in ['active_trip', 'pending_trips']) {
        await db.execute(
          'ALTER TABLE $table ADD COLUMN last_sample_ts_ms INTEGER',
        );
        await db.execute('ALTER TABLE $table ADD COLUMN vehicle_snapshot TEXT');
      }
      await _createIndexes(db);
    }
    if (oldVersion < 3) {
      // Local display-only columns (Stage C3 UI). The v2 wire profile stays
      // limited to VehicleProfile fields via RecordingVehicleRow.toWireProfile.
      await db.execute(
        'ALTER TABLE recording_vehicles ADD COLUMN display_name TEXT',
      );
      await db.execute(
        'ALTER TABLE recording_vehicles ADD COLUMN fuel_consumption_l_100km REAL',
      );
    }
  }

  Future<void> _createIndexes(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_pending_trips_user_status_created '
      'ON pending_trips(user_id, status, created_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_active_chunks_session_seq '
      'ON active_trip_chunks(session_id, sequence)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_pending_chunks_session_seq '
      'ON pending_chunks(session_id, sequence)',
    );
  }

  Future<void> close() async {
    final opening = _opening;
    if (opening != null) await (await opening).close();
    _opening = null;
  }

  // Every session operation requires an owner, including child-table access.
  Future<ActiveTripRow?> getActiveTrip(
    String sessionId, {
    required String userId,
  }) async {
    final rows = await (await db).query(
      'active_trip',
      where: 'session_id = ? AND user_id = ?',
      whereArgs: [sessionId, userId],
    );
    return rows.isEmpty ? null : ActiveTripRow.fromMap(rows.first);
  }

  Future<ActiveTripRow?> getAnyActiveTrip(String userId) async {
    final rows = await (await db).query(
      'active_trip',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'created_at ASC',
      limit: 1,
    );
    return rows.isEmpty ? null : ActiveTripRow.fromMap(rows.first);
  }

  Future<void> insertActiveTrip(ActiveTripRow row) async {
    await (await db).transaction((txn) async {
      final existing = await txn.query(
        'active_trip',
        where: 'user_id = ?',
        whereArgs: [row.userId],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        throw StateError('Owner already has an active trip');
      }
      await txn.insert('active_trip', row.toMap());
    });
  }

  void _validateUpdate(Map<String, dynamic> values, Set<String> allowed) {
    if (values.keys.any((key) => !allowed.contains(key))) {
      throw ArgumentError('Cannot change trip identity or immutable data');
    }
  }

  Future<void> updateActiveTrip(
    Map<String, dynamic> values,
    String sessionId, {
    required String userId,
  }) async {
    _validateUpdate(values, {
      'accumulated_active_ms',
      'last_checkpoint_ms',
      'last_sample_ts_ms',
      'live_distance_km',
      'live_harsh_starts',
      'live_harsh_brakes',
      'live_bumps_count',
    });
    await (await db).update(
      'active_trip',
      values,
      where: 'session_id = ? AND user_id = ?',
      whereArgs: [sessionId, userId],
    );
  }

  Future<void> deleteActiveTrip(
    String sessionId, {
    required String userId,
  }) async {
    await (await db).transaction((txn) async {
      await txn.delete(
        'active_trip_chunks',
        where: _activeChunksWhere,
        whereArgs: [sessionId, userId],
      );
      await txn.delete(
        'active_trip',
        where: 'session_id = ? AND user_id = ?',
        whereArgs: [sessionId, userId],
      );
    });
  }

  static const _activeChunksWhere =
      'session_id = ? AND EXISTS '
      '(SELECT 1 FROM active_trip p WHERE p.session_id = active_trip_chunks.session_id AND p.user_id = ?)';
  static const _pendingChunksWhere =
      'session_id = ? AND EXISTS '
      '(SELECT 1 FROM pending_trips p WHERE p.session_id = pending_chunks.session_id AND p.user_id = ?)';

  Future<void> insertChunk(
    ActiveTripChunkRow row, {
    required String userId,
  }) async {
    await (await db).transaction((txn) async {
      final owner = await txn.query(
        'active_trip',
        where: 'session_id = ? AND user_id = ?',
        whereArgs: [row.sessionId, userId],
      );
      if (owner.isEmpty) throw StateError('Active trip not found for owner');
      await txn.insert('active_trip_chunks', row.toMap());
      await txn.update(
        'active_trip',
        {
          'last_checkpoint_ms': row.createdAt,
          'last_sample_ts_ms': row.maxTimestampMs,
        },
        where: 'session_id = ? AND user_id = ?',
        whereArgs: [row.sessionId, userId],
      );
    });
  }

  Future<List<ActiveTripChunkRow>> getChunksForTrip(
    String sessionId, {
    required String userId,
  }) async {
    final rows = await (await db).query(
      'active_trip_chunks',
      where: _activeChunksWhere,
      whereArgs: [sessionId, userId],
      orderBy: 'sequence ASC',
    );
    return rows.map(ActiveTripChunkRow.fromMap).toList();
  }

  Future<int> countChunksForTrip(
    String sessionId, {
    required String userId,
  }) async {
    final rows = await (await db).rawQuery(
      'SELECT COUNT(*) AS c FROM active_trip_chunks '
      'WHERE $_activeChunksWhere',
      [sessionId, userId],
    );
    return rows.first['c'] as int;
  }

  Future<void> deleteChunksForTrip(
    String sessionId, {
    required String userId,
  }) async => (await db).delete(
    'active_trip_chunks',
    where: _activeChunksWhere,
    whereArgs: [sessionId, userId],
  );

  /// Insert a queued trip, or take over an existing row for the same owner.
  ///
  /// Only a row left `SYNCED`/`FAILED_PERMANENT` is replaced: a recovered trip
  /// keeps a stable session id, and re-finalizing it through recovery must not
  /// fail on the primary key. A `PENDING` row is never overwritten.
  Future<void> insertPendingTrip(PendingTripRow row) async {
    await (await db).transaction((txn) async {
      final existing = await txn.query(
        'pending_trips',
        columns: ['user_id', 'status'],
        where: 'session_id = ?',
        whereArgs: [row.sessionId],
      );
      if (existing.isNotEmpty &&
          existing.first['user_id'] == row.userId &&
          existing.first['status'] != 'PENDING') {
        await txn.delete(
          'pending_chunks',
          where: 'session_id = ?',
          whereArgs: [row.sessionId],
        );
        await txn.delete(
          'pending_trips',
          where: 'session_id = ?',
          whereArgs: [row.sessionId],
        );
      }
      await txn.insert('pending_trips', row.toMap());
    });
  }

  Future<List<PendingTripRow>> getPendingTrips(
    String userId, {
    List<String>? statuses,
  }) async {
    final selected = statuses ?? ['PENDING'];
    if (selected.isEmpty) return [];
    final rows = await (await db).query(
      'pending_trips',
      where:
          'user_id = ? AND status IN (${List.filled(selected.length, '?').join(',')})',
      whereArgs: [userId, ...selected],
      orderBy: 'created_at ASC',
    );
    return rows.map(PendingTripRow.fromMap).toList();
  }

  /// History needs result metadata, never the potentially large sensor blobs.
  Future<List<PendingTripRow>> getSyncedPendingTrips(String userId) async {
    final rows = await (await db).query(
      'pending_trips',
      columns: [
        'session_id',
        'user_id',
        'car_id',
        'started_at_ms',
        'ended_at_ms',
        'created_at',
        'end_reason',
        'status',
        'upload_attempts',
        'server_result',
      ],
      where: 'user_id = ? AND status = ?',
      whereArgs: [userId, 'SYNCED'],
      orderBy: 'started_at_ms DESC',
    );
    return rows.map(PendingTripRow.fromMap).toList();
  }

  Future<PendingTripRow?> getPendingTrip(
    String sessionId, {
    required String userId,
  }) async {
    final rows = await (await db).query(
      'pending_trips',
      where: 'session_id = ? AND user_id = ?',
      whereArgs: [sessionId, userId],
    );
    return rows.isEmpty ? null : PendingTripRow.fromMap(rows.first);
  }

  /// Move guest-owned rows after the server has confirmed the merge. Chunk
  /// ownership follows their parent session, so their rows need no rewrite.
  Future<void> migrateGuestData(String guestId, String targetUserId) async {
    if (guestId == targetUserId) return;
    await (await db).transaction((txn) async {
      for (final table in ['pending_trips', 'active_trip']) {
        await txn.update(
          table,
          {'user_id': targetUserId},
          where: 'user_id = ?',
          whereArgs: [guestId],
        );
      }
      final targetVehicle = await txn.query(
        'recording_vehicles',
        columns: ['user_id'],
        where: 'user_id = ?',
        whereArgs: [targetUserId],
      );
      if (targetVehicle.isEmpty) {
        await txn.update(
          'recording_vehicles',
          {'user_id': targetUserId},
          where: 'user_id = ?',
          whereArgs: [guestId],
        );
      }
    });
  }

  /// Re-arm only an eligible trip and its failed chunks in one transaction.
  Future<bool> resetTripForRetry(
    String sessionId, {
    required String userId,
  }) async {
    return (await db).transaction((txn) async {
      final updated = await txn.update(
        'pending_trips',
        {'status': 'PENDING', 'last_error': null},
        where: "session_id = ? AND user_id = ? AND status IN ('PENDING', 'FAILED_PERMANENT')",
        whereArgs: [sessionId, userId],
      );
      if (updated == 0) return false;
      await txn.update(
        'pending_chunks',
        {'status': 'PENDING'},
        where: '$_pendingChunksWhere AND status = ?',
        whereArgs: [sessionId, userId, 'FAILED_PERMANENT'],
      );
      return true;
    });
  }

  Future<void> updatePendingTripStatus(
    String sessionId,
    String status, {
    required String userId,
  }) => updatePendingTrip(sessionId, {'status': status}, userId: userId);

  Future<void> updatePendingTrip(
    String sessionId,
    Map<String, dynamic> values, {
    required String userId,
  }) async {
    _validateUpdate(values, {
      'status',
      'upload_attempts',
      'last_error',
      'last_attempt_at',
      'server_result',
    });
    await (await db).update(
      'pending_trips',
      values,
      where: 'session_id = ? AND user_id = ?',
      whereArgs: [sessionId, userId],
    );
  }

  Future<void> deletePendingTrip(
    String sessionId, {
    required String userId,
  }) async {
    await (await db).transaction((txn) async {
      await txn.delete(
        'pending_chunks',
        where: _pendingChunksWhere,
        whereArgs: [sessionId, userId],
      );
      await txn.delete(
        'pending_trips',
        where: 'session_id = ? AND user_id = ?',
        whereArgs: [sessionId, userId],
      );
    });
  }

  Future<void> insertPendingChunk(
    PendingChunkRow row, {
    required String userId,
  }) async {
    await (await db).transaction((txn) async {
      final owner = await txn.query(
        'pending_trips',
        where: 'session_id = ? AND user_id = ?',
        whereArgs: [row.sessionId, userId],
      );
      if (owner.isEmpty) throw StateError('Pending trip not found for owner');
      await txn.insert('pending_chunks', row.toMap());
    });
  }

  Future<PendingChunkRow?> getPendingChunk(
    String sessionId,
    int sequence, {
    required String userId,
  }) async {
    final rows = await (await db).query(
      'pending_chunks',
      where: '$_pendingChunksWhere AND sequence = ?',
      whereArgs: [sessionId, userId, sequence],
    );
    return rows.isEmpty ? null : PendingChunkRow.fromMap(rows.first);
  }

  Future<List<PendingChunkRow>> getPendingChunksForTrip(
    String sessionId, {
    required String userId,
  }) async {
    final rows = await (await db).query(
      'pending_chunks',
      where: _pendingChunksWhere,
      whereArgs: [sessionId, userId],
      orderBy: 'sequence ASC',
    );
    return rows.map(PendingChunkRow.fromMap).toList();
  }

  /// Keyset-paginated chunk reader: never materializes a whole trip's chunks.
  ///
  /// Each call returns at most [batchSize] rows with `sequence > startAfter`,
  /// ordered by sequence. Pass the last returned sequence back in to continue.
  Future<List<PendingChunkRow>> iteratePendingChunks(
    String sessionId, {
    required String userId,
    int startAfter = -1,
    int batchSize = 50,
  }) async {
    if (batchSize < 1) throw ArgumentError.value(batchSize, 'batchSize');
    final rows = await (await db).query(
      'pending_chunks',
      where: '$_pendingChunksWhere AND sequence > ?',
      whereArgs: [sessionId, userId, startAfter],
      orderBy: 'sequence ASC',
      limit: batchSize,
    );
    return rows.map(PendingChunkRow.fromMap).toList();
  }

  /// Total pending chunk count, without decoding any payload.
  Future<int> countPendingChunksForTrip(
    String sessionId, {
    required String userId,
  }) async {
    final rows = await (await db).rawQuery(
      'SELECT COUNT(*) AS c FROM pending_chunks WHERE $_pendingChunksWhere',
      [sessionId, userId],
    );
    return rows.first['c'] as int;
  }

  /// Highest chunk sequence (or -1 when empty) without decoding any payload.
  Future<int> maxPendingChunkSequence(
    String sessionId, {
    required String userId,
  }) async {
    final rows = await (await db).rawQuery(
      'SELECT MAX(sequence) AS s FROM pending_chunks WHERE $_pendingChunksWhere',
      [sessionId, userId],
    );
    final value = rows.first['s'];
    return value == null ? -1 : value as int;
  }

  Future<void> updatePendingChunkStatus(
    String sessionId,
    int sequence,
    String status, {
    required String userId,
  }) async => (await db).update(
    'pending_chunks',
    {'status': status},
    where: '$_pendingChunksWhere AND sequence = ?',
    whereArgs: [sessionId, userId, sequence],
  );

  /// Reset acknowledged chunks so a reconciliation re-uploads them.
  Future<int> resetPendingChunkStatuses(
    String sessionId, {
    required String userId,
    String from = 'ACKNOWLEDGED',
    String to = 'PENDING',
  }) async => (await db).update(
    'pending_chunks',
    {'status': to},
    where: '$_pendingChunksWhere AND status = ?',
    whereArgs: [sessionId, userId, from],
  );

  Future<void> deletePendingChunksForTrip(
    String sessionId, {
    required String userId,
  }) async => (await db).delete(
    'pending_chunks',
    where: _pendingChunksWhere,
    whereArgs: [sessionId, userId],
  );

  /// Move the complete immutable recording and remove the active state atomically.
  /// Recovery deliberately ends at persisted data, never at the restart wall clock.
  Future<PendingTripRow> finalizeActiveTripToPending({
    required String sessionId,
    required String userId,
    required String endReason,
    int? endedAtMs,
  }) async {
    return (await db).transaction((txn) async {
      final rows = await txn.query(
        'active_trip',
        where: 'session_id = ? AND user_id = ?',
        whereArgs: [sessionId, userId],
      );
      if (rows.isEmpty) throw StateError('Active trip not found for owner');
      final active = ActiveTripRow.fromMap(rows.single);
      final chunks = await txn.query(
        'active_trip_chunks',
        where: _activeChunksWhere,
        whereArgs: [sessionId, userId],
        orderBy: 'sequence ASC',
      );
      final lastTs = chunks.isEmpty
          ? null
          : chunks.last['max_timestamp_ms'] as int;
      final legacy = <dynamic>[];
      for (final chunk in chunks) {
        legacy.addAll(jsonDecode(chunk['telemetry_stream'] as String) as List);
      }
      final pending = PendingTripRow(
        sessionId: sessionId,
        userId: userId,
        carId: active.carId,
        startedAtMs: active.startedAtMs,
        endedAtMs: endedAtMs ?? lastTs ?? active.createdAt + 1000,
        createdAt: DateTime.now().millisecondsSinceEpoch,
        // The backend accepts only user | interrupted | duration_limit.
        endReason:
            const {'user', 'interrupted', 'duration_limit'}.contains(endReason)
            ? endReason
            : 'user',
        status: 'PENDING',
        uploadAttempts: 0,
        telemetryStream: legacy.isEmpty ? null : jsonEncode(legacy),
        lastSampleTsMs: lastTs,
        vehicleSnapshot: active.vehicleSnapshot,
      );
      await txn.insert('pending_trips', pending.toMap());
      for (final chunk in chunks) {
        final gps = chunk['gps_samples'] as String;
        final motion = chunk['motion_samples'] as String;
        final hash = sha256
            .convert(
              utf8.encode(
                jsonEncode({
                  'gps': jsonDecode(gps),
                  'motion': jsonDecode(motion),
                }),
              ),
            )
            .toString();
        await txn.insert(
          'pending_chunks',
          PendingChunkRow(
            sessionId: sessionId,
            sequence: chunk['sequence'] as int,
            payloadHash: hash,
            gpsSamples: gps,
            motionSamples: motion,
            minTimestampMs: chunk['min_timestamp_ms'] as int,
            maxTimestampMs: chunk['max_timestamp_ms'] as int,
            createdAt: chunk['created_at'] as int,
          ).toMap(),
        );
      }
      await txn.delete(
        'active_trip_chunks',
        where: _activeChunksWhere,
        whereArgs: [sessionId, userId],
      );
      await txn.delete(
        'active_trip',
        where: 'session_id = ? AND user_id = ?',
        whereArgs: [sessionId, userId],
      );
      return pending;
    });
  }

  Future<void> markTripSynced(
    String sessionId, {
    required String userId,
    required String serverResult,
  }) async {
    await (await db).transaction((txn) async {
      await txn.update(
        'pending_trips',
        {'status': 'SYNCED', 'server_result': serverResult, 'last_error': null},
        where: 'session_id = ? AND user_id = ?',
        whereArgs: [sessionId, userId],
      );
      await txn.delete(
        'pending_chunks',
        where: _pendingChunksWhere,
        whereArgs: [sessionId, userId],
      );
    });
  }

  /// Keep at least the newest 100 results; prune older-than-30-day results beyond those.
  Future<int> pruneSyncedTrips(String userId, {int? nowMs}) async {
    final cutoff =
        (nowMs ?? DateTime.now().millisecondsSinceEpoch) -
        const Duration(days: 30).inMilliseconds;
    return (await db).transaction((txn) async {
      final rows = await txn.query(
        'pending_trips',
        columns: ['session_id'],
        where: 'user_id = ? AND status = ?',
        whereArgs: [userId, 'SYNCED'],
        orderBy: 'created_at DESC, session_id DESC',
        offset: 100,
        limit: -1,
      );
      var removed = 0;
      for (final row in rows) {
        final id = row['session_id'] as String;
        final old = await txn.query(
          'pending_trips',
          where: 'session_id = ? AND user_id = ? AND created_at < ?',
          whereArgs: [id, userId, cutoff],
        );
        if (old.isEmpty) continue;
        await txn.delete(
          'pending_chunks',
          where: _pendingChunksWhere,
          whereArgs: [id, userId],
        );
        removed += await txn.delete(
          'pending_trips',
          where: 'session_id = ? AND user_id = ?',
          whereArgs: [id, userId],
        );
      }
      return removed;
    });
  }

  // ── recording_vehicles ───────────────────────────────────────

  Future<RecordingVehicleRow?> getVehicleProfile(String userId) async {
    final rows = await (await db).query(
      'recording_vehicles',
      where: 'user_id = ?',
      whereArgs: [userId],
    );
    return rows.isEmpty ? null : RecordingVehicleRow.fromMap(rows.first);
  }

  Future<void> upsertVehicleProfile(RecordingVehicleRow row) async =>
      (await db).insert(
        'recording_vehicles',
        row.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
}
