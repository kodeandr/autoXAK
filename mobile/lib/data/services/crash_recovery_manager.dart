/// Crash Recovery Manager: handles incomplete trips after app crash
/// - On launch, check active_trip table
/// - If trip < 12h old: return recoverable session + chunk count
/// - If trip >= 12h old: finalize as interrupted or clean up if empty
library;

import 'dart:async';

import '../datasources/local/app_database.dart';

class CrashRecoveryManager {
  final AppDatabase _db;
  static const int recoveryWindowMs = 12 * 60 * 60 * 1000; // 12 hours

  CrashRecoveryManager(this._db);

  /// Check for recoverable session on app launch.
  /// Returns a recoverable ActiveTripRow if < 12h old and has chunks.
  /// Finalizes or cleans up old trips (>= 12h).
  Future<ActiveTripRow?> checkForRecoverableSession() async {
    final activeTrip = await _db.getAnyActiveTrip();
    if (activeTrip == null) return null;

    final now = DateTime.now().millisecondsSinceEpoch;
    final ageMs = now - activeTrip.createdAt;

    if (ageMs < recoveryWindowMs) {
      // Recoverable: trip is fresh
      return activeTrip;
    } else {
      // Stale: finalize or clean up
      await _finalizeStaleTrip(activeTrip);
      return null;
    }
  }

  /// Get the chunk count for a recoverable trip (before resuming).
  Future<int> getRecoverableChunkCount(String sessionId) async {
    return _db.countChunksForTrip(sessionId);
  }

  /// Finalize a stale trip (>= 12h old):
  /// - Move persisted chunks to pending_trips with end_reason='interrupted'
  /// - Or delete if no chunks
  Future<void> _finalizeStaleTrip(ActiveTripRow trip) async {
    final chunks = await _db.getChunksForTrip(trip.sessionId);

    if (chunks.isNotEmpty) {
      // Convert active_trip_chunks to pending_chunks and pending_trip
      // with end_reason = 'interrupted'
      final now = DateTime.now().millisecondsSinceEpoch;

      final pendingTrip = PendingTripRow(
        sessionId: trip.sessionId,
        userId: trip.userId,
        carId: trip.carId,
        startedAtMs: trip.startedAtMs,
        endedAtMs: now,
        createdAt: now,
        telemetryStream: null,
        gpsSamples: null,
        motionSamples: null,
        endReason: 'interrupted',
        status: 'PENDING',
        uploadAttempts: 0,
        lastError: 'Recovered from crash after ${(now - trip.createdAt) ~/ 1000}s',
        lastAttemptAt: null,
        serverResult: null,
      );

      await _db.insertPendingTrip(pendingTrip);

      // Convert active_trip_chunks to pending_chunks
      for (final activeChunk in chunks) {
        final pendingChunk = PendingChunkRow(
          sessionId: activeChunk.sessionId,
          sequence: activeChunk.sequence,
          payloadHash: '', // Will be computed on sync
          gpsSamples: activeChunk.gpsSamples,
          motionSamples: activeChunk.motionSamples,
          minTimestampMs: activeChunk.minTimestampMs,
          maxTimestampMs: activeChunk.maxTimestampMs,
          createdAt: now,
          status: 'PENDING',
        );
        await _db.insertPendingChunk(pendingChunk);
      }
    }

    // Clean up active_trip and its chunks
    await _db.deleteActiveTrip(trip.sessionId);
    await _db.deleteChunksForTrip(trip.sessionId);
  }
}
