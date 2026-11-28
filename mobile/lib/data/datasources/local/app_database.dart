/// SQLite database schema using Drift (async, type-safe)
/// Tables: active_trip, active_trip_chunks, pending_trips, pending_chunks, recording_vehicle
import 'dart:async';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

part 'app_database.g.dart';

// ============================================================================
// TABLE DEFINITIONS
// ============================================================================

@DataClassName("ActiveTripRow")
class ActiveTrip extends Table {
  TextColumn get sessionId => text()();
  TextColumn get userId => text()();
  TextColumn get carId => text()();
  IntColumn get startedAtMs => integer()(); // monotonic elapsed ms
  IntColumn get startedAtWallMs => integer()(); // wall clock ms
  IntColumn get accumulatedActiveMs => integer().withDefault(Constant(0))();
  IntColumn get lastCheckpointMs => integer()();
  RealColumn get liveDistanceKm => real().withDefault(Constant(0.0))();
  IntColumn get liveHarshStarts => integer().withDefault(Constant(0))();
  IntColumn get liveHarshBrakes => integer().withDefault(Constant(0))();
  IntColumn get liveBumpsCount => integer().withDefault(Constant(0))();
  IntColumn get createdAt => integer()();

  @override
  Set<Column> get primaryKey => {sessionId};
}

@DataClassName("ActiveTripChunkRow")
class ActiveTripChunks extends Table {
  TextColumn get sessionId => text()();
  IntColumn get sequence => integer()();
  TextColumn get telemetryStream => text()(); // JSON
  TextColumn get gpsSamples => text()(); // JSON
  TextColumn get motionSamples => text()(); // JSON
  IntColumn get minTimestampMs => integer()();
  IntColumn get maxTimestampMs => integer()();
  IntColumn get pointCount => integer()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column> get primaryKey => {sessionId, sequence};

  @override
  List<Set<Column>> get uniqueKeys => [
    {sessionId, sequence}
  ];
}

@DataClassName("PendingTripRow")
class PendingTrips extends Table {
  TextColumn get sessionId => text()();
  TextColumn get userId => text()();
  TextColumn get carId => text()();
  IntColumn get startedAtMs => integer()();
  IntColumn get endedAtMs => integer()();
  IntColumn get createdAt => integer()();
  TextColumn get telemetryStream => text().nullable()(); // JSON for v1
  TextColumn get gpsSamples => text().nullable()(); // JSON for v2
  TextColumn get motionSamples => text().nullable()(); // JSON for v2
  TextColumn get endReason => text()(); // "user", "interrupted", "duration_limit"
  TextColumn get status =>
      text()(); // "PENDING", "UPLOADING", "SYNCED", "FAILED_PERMANENT"
  IntColumn get uploadAttempts => integer().withDefault(Constant(0))();
  TextColumn get lastError => text().nullable()();
  IntColumn get lastAttemptAt => integer().nullable()();
  TextColumn get serverResult => text().nullable()(); // JSON response

  @override
  Set<Column> get primaryKey => {sessionId};
}

@DataClassName("PendingChunkRow")
class PendingChunks extends Table {
  TextColumn get sessionId => text()();
  IntColumn get sequence => integer()();
  TextColumn get payloadHash => text()(); // SHA-256
  TextColumn get gpsSamples => text().nullable()(); // JSON
  TextColumn get motionSamples => text().nullable()(); // JSON
  IntColumn get minTimestampMs => integer().nullable()();
  IntColumn get maxTimestampMs => integer().nullable()();
  IntColumn get createdAt => integer()();
  TextColumn get status =>
      text().withDefault(Constant("PENDING"))(); // "PENDING", "UPLOADED"

  @override
  Set<Column> get primaryKey => {sessionId, sequence};
}

@DataClassName("RecordingVehicleRow")
class RecordingVehicles extends Table {
  TextColumn get userId => text()();
  TextColumn get vehicleId => text()();
  TextColumn get make => text().nullable()();
  TextColumn get model => text().nullable()();
  IntColumn get year => integer().nullable()();
  TextColumn get transmission => text().nullable()();
  TextColumn get fuelType => text().nullable()();
  RealColumn get massKg => real().nullable()();
  RealColumn get displacementL => real().nullable()();
  IntColumn get turbo => integer().nullable()(); // 0=false, 1=true
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {userId};
}

// ============================================================================
// DATABASE
// ============================================================================

@DriftDatabase(tables: [
  ActiveTrip,
  ActiveTripChunks,
  PendingTrips,
  PendingChunks,
  RecordingVehicles,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  @override
  int get schemaVersion => 1;

  // Active trip queries
  Future<ActiveTripRow?> getActiveTrip(String sessionId) =>
      (select(activeTrip)..where((t) => t.sessionId.equals(sessionId)))
          .getSingleOrNull();

  Future<void> insertActiveTrip(ActiveTripRow row) => into(activeTrip).insert(row);

  Future<void> updateActiveTrip(ActiveTripRow row) =>
      update(activeTrip).replace(row);

  Future<void> deleteActiveTrip(String sessionId) =>
      delete(activeTrip).delete(
        ActiveTrip$Table((tbl) => tbl.sessionId.equals(sessionId)),
      );

  // Active trip chunks (append-only)
  Future<void> insertChunk(ActiveTripChunkRow row) =>
      into(activeTripChunks).insert(row);

  Future<List<ActiveTripChunkRow>> getChunksForTrip(String sessionId) =>
      (select(activeTripChunks)
            ..where((c) => c.sessionId.equals(sessionId))
            ..orderBy([(c) => OrderingTerm(expression: c.sequence)]))
          .get();

  Future<void> deleteChunksForTrip(String sessionId) =>
      delete(activeTripChunks)
          .delete(ActiveTripChunks$Table((t) => t.sessionId.equals(sessionId)));

  // Pending trips (sync queue)
  Future<void> insertPendingTrip(PendingTripRow row) =>
      into(pendingTrips).insert(row);

  Future<List<PendingTripRow>> getPendingTrips() =>
      (select(pendingTrips)
            ..where((t) => t.status.equals("PENDING"))
            ..orderBy([(t) => OrderingTerm(expression: t.createdAt)]))
          .get();

  Future<PendingTripRow?> getPendingTrip(String sessionId) =>
      (select(pendingTrips)..where((t) => t.sessionId.equals(sessionId)))
          .getSingleOrNull();

  Future<void> updatePendingTripStatus(String sessionId, String newStatus) =>
      (update(pendingTrips)..where((t) => t.sessionId.equals(sessionId)))
          .write(PendingTripsCompanion(status: Value(newStatus)));

  Future<void> deletePendingTrip(String sessionId) =>
      delete(pendingTrips).delete(
        PendingTrips$Table((t) => t.sessionId.equals(sessionId)),
      );

  // Pending chunks (v2 API chunked upload)
  Future<void> insertPendingChunk(PendingChunkRow row) =>
      into(pendingChunks).insert(row);

  Future<PendingChunkRow?> getPendingChunk(String sessionId, int sequence) =>
      (select(pendingChunks)
            ..where((c) =>
                c.sessionId.equals(sessionId) & c.sequence.equals(sequence)))
          .getSingleOrNull();

  Future<List<PendingChunkRow>> getPendingChunksForTrip(String sessionId) =>
      (select(pendingChunks)
            ..where((c) => c.sessionId.equals(sessionId))
            ..orderBy([(c) => OrderingTerm(expression: c.sequence)]))
          .get();

  // Vehicle profile
  Future<RecordingVehicleRow?> getVehicleProfile(String userId) =>
      (select(recordingVehicles)..where((v) => v.userId.equals(userId)))
          .getSingleOrNull();

  Future<void> upsertVehicleProfile(RecordingVehicleRow row) =>
      into(recordingVehicles).insert(row, onConflict: DoUpdateSet(row));
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    if (kIsWeb) {
      return await openConnection();
    }
    final file = await driftDatabase("autoXAK_recording.db");
    return file;
  });
}

Future<DatabaseConnection> openConnection() async {
  // Windows/Linux desktop support via sqflite_common_ffi
  if (!kIsWeb) {
    return DatabaseConnection.delayed(Future(() async {
      final database = await openDatabaseConnection("autoXAK_recording.db");
      return database;
    }));
  }
  // Web (if needed in future)
  throw UnsupportedError("Web not yet supported");
}

// Platform-specific database opening
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<DatabaseConnection> openDatabaseConnection(String path) async {
  databaseFactory = databaseFactoryFfi;
  final db = await databaseFactory.openDatabase(path);
  return DatabaseConnection(db);
}
