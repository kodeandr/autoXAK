/// SQLite database — plain sqflite, no code generation required.
/// Tables: active_trip, active_trip_chunks, pending_trips, pending_chunks,
///         recording_vehicles
///
/// Uses sqflite on Android/iOS and sqflite_common_ffi on Windows/Linux desktop.
library;

import 'dart:io';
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
        'created_at': createdAt,
      };
}

class ActiveTripChunkRow {
  final String sessionId;
  final int sequence;
  final String telemetryStream; // JSON
  final String gpsSamples;      // JSON
  final String motionSamples;   // JSON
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
        'created_at': createdAt,
        'updated_at': updatedAt,
      };
}

// ─────────────────────────────────────────────────────────────────
// AppDatabase  (plain sqflite, no Drift codegen needed)
// ─────────────────────────────────────────────────────────────────

class AppDatabase {
  static const _dbName = 'autoXAK_recording.db';
  static const _schemaVersion = 1;

  final String? _customDbPath;
  Database? _db;

  AppDatabase({String? customDbPath}) : _customDbPath = customDbPath;

  /// Open (or create) the database.
  Future<Database> get db async {
    if (_db != null) return _db!;
    _db = await _open();
    return _db!;
  }

  static Future<AppDatabase> open({String? customDbPath}) async {
    final instance = AppDatabase(customDbPath: customDbPath);
    await instance.db; // force open
    return instance;
  }

  Future<Database> _open() async {
    // Desktop (Windows/Linux) uses sqflite_common_ffi.
    if (!kIsWeb && (Platform.isWindows || Platform.isLinux)) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }

    final dbPath = _customDbPath ?? await _getDefaultPath();
    return openDatabase(
      dbPath,
      version: _schemaVersion,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  Future<String> _getDefaultPath() async {
    final path = await getDatabasesPath();
    return '$path/$_dbName';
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
        created_at INTEGER NOT NULL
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
        server_result TEXT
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
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    // Future migrations go here.
  }

  Future<void> close() async => (await db).close();

  // ── active_trip ──────────────────────────────────────────────

  Future<ActiveTripRow?> getActiveTrip(String sessionId) async {
    final rows = await (await db).query(
      'active_trip',
      where: 'session_id = ?',
      whereArgs: [sessionId],
    );
    return rows.isEmpty ? null : ActiveTripRow.fromMap(rows.first);
  }

  Future<ActiveTripRow?> getAnyActiveTrip() async {
    final rows = await (await db).query('active_trip', limit: 1);
    return rows.isEmpty ? null : ActiveTripRow.fromMap(rows.first);
  }

  Future<void> insertActiveTrip(ActiveTripRow row) async =>
      (await db).insert('active_trip', row.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace);

  Future<void> updateActiveTrip(Map<String, dynamic> values, String sessionId) async =>
      (await db).update('active_trip', values,
          where: 'session_id = ?', whereArgs: [sessionId]);

  Future<void> deleteActiveTrip(String sessionId) async =>
      (await db).delete('active_trip',
          where: 'session_id = ?', whereArgs: [sessionId]);

  // ── active_trip_chunks ───────────────────────────────────────

  Future<void> insertChunk(ActiveTripChunkRow row) async =>
      (await db).insert('active_trip_chunks', row.toMap(),
          conflictAlgorithm: ConflictAlgorithm.ignore);

  Future<List<ActiveTripChunkRow>> getChunksForTrip(String sessionId) async {
    final rows = await (await db).query(
      'active_trip_chunks',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'sequence ASC',
    );
    return rows.map(ActiveTripChunkRow.fromMap).toList();
  }

  Future<int> countChunksForTrip(String sessionId) async {
    final r = await (await db).rawQuery(
        'SELECT COUNT(*) AS c FROM active_trip_chunks WHERE session_id = ?',
        [sessionId]);
    return (r.first['c'] as int?) ?? 0;
  }

  Future<void> deleteChunksForTrip(String sessionId) async =>
      (await db).delete('active_trip_chunks',
          where: 'session_id = ?', whereArgs: [sessionId]);

  // ── pending_trips ────────────────────────────────────────────

  Future<void> insertPendingTrip(PendingTripRow row) async =>
      (await db).insert('pending_trips', row.toMap(),
          conflictAlgorithm: ConflictAlgorithm.ignore);

  Future<List<PendingTripRow>> getPendingTrips() async {
    final rows = await (await db).query(
      'pending_trips',
      where: "status = 'PENDING'",
      orderBy: 'created_at ASC',
    );
    return rows.map(PendingTripRow.fromMap).toList();
  }

  Future<PendingTripRow?> getPendingTrip(String sessionId) async {
    final rows = await (await db).query(
      'pending_trips',
      where: 'session_id = ?',
      whereArgs: [sessionId],
    );
    return rows.isEmpty ? null : PendingTripRow.fromMap(rows.first);
  }

  Future<void> updatePendingTripStatus(String sessionId, String status) async =>
      (await db).update(
        'pending_trips',
        {'status': status},
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );

  Future<void> updatePendingTrip(
      String sessionId, Map<String, dynamic> values) async =>
      (await db).update(
        'pending_trips',
        values,
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );

  Future<void> deletePendingTrip(String sessionId) async =>
      (await db).delete('pending_trips',
          where: 'session_id = ?', whereArgs: [sessionId]);

  // ── pending_chunks ───────────────────────────────────────────

  Future<void> insertPendingChunk(PendingChunkRow row) async =>
      (await db).insert('pending_chunks', row.toMap(),
          conflictAlgorithm: ConflictAlgorithm.ignore);

  Future<PendingChunkRow?> getPendingChunk(
      String sessionId, int sequence) async {
    final rows = await (await db).query(
      'pending_chunks',
      where: 'session_id = ? AND sequence = ?',
      whereArgs: [sessionId, sequence],
    );
    return rows.isEmpty ? null : PendingChunkRow.fromMap(rows.first);
  }

  Future<List<PendingChunkRow>> getPendingChunksForTrip(
      String sessionId) async {
    final rows = await (await db).query(
      'pending_chunks',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'sequence ASC',
    );
    return rows.map(PendingChunkRow.fromMap).toList();
  }

  Future<void> updatePendingChunkStatus(
      String sessionId, int sequence, String status) async =>
      (await db).update(
        'pending_chunks',
        {'status': status},
        where: 'session_id = ? AND sequence = ?',
        whereArgs: [sessionId, sequence],
      );

  Future<void> deletePendingChunksForTrip(String sessionId) async =>
      (await db).delete('pending_chunks',
          where: 'session_id = ?', whereArgs: [sessionId]);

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
      (await db).insert('recording_vehicles', row.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace);
}
