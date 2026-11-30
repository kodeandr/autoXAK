/// Crash Recovery Manager: handles incomplete trips after app crash
/// - On launch, check active_trip table
/// - If trip < 12h old: return recoverable session + chunk count
/// - If trip >= 12h old: finalize as interrupted or clean up if empty
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../datasources/local/app_database.dart';

class CrashRecoveryManager {
  final AppDatabase _db;
  static const int recoveryWindowMs = 12 * 60 * 60 * 1000; // 12 hours

  CrashRecoveryManager(this._db);

  /// Check for recoverable session on app launch.
  /// Returns the ActiveTripRow if < 12h old; finalizes or cleans up otherwise.
  Future<ActiveTripRow?> checkForRecoverableSession() async {
    final activeTrip = await _db.getAnyActiveTrip();
    if (activeTrip == null) return null;

    final now = DateTime.now().millisecondsSinceEpoch;
    final ageMs = now - activeTrip.createdAt;

    if (ageMs < recoveryWindowMs) {
      return activeTrip;
    } else {
      await _finalizeStaleTrip(activeTrip);
      return null;
    }
  }

  /// Chunk count for a recoverable trip (before the caller decides to resume).
  Future<int> getRecoverableChunkCount(String sessionId) async {
    return _db.countChunksForTrip(sessionId);
  }

  /// Finalize a stale trip (>= 12h old):
  /// - If it has chunks: convert them to pending_chunks (with computed SHA-256)
  ///   and create a pending_trip with end_reason='interrupted' so the sync engine
  ///   can upload them. No data is silently lost.
  /// - If empty: clean up without creating a pending_trip.
  Future<void> _finalizeStaleTrip(ActiveTripRow trip) async {
    final chunks = await _db.getChunksForTrip(trip.sessionId);

    if (chunks.isNotEmpty) {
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
        lastError:
            'Recovered from crash after ${(now - trip.createdAt) ~/ 1000}s',
        lastAttemptAt: null,
        serverResult: null,
      );
      await _db.insertPendingTrip(pendingTrip);

      // Convert each active chunk to a pending chunk with a proper SHA-256 hash
      // so the sync engine can verify idempotency on upload.
      for (final activeChunk in chunks) {
        final hash = _computeChunkHash(
          activeChunk.gpsSamples,
          activeChunk.motionSamples,
        );
        final pendingChunk = PendingChunkRow(
          sessionId: activeChunk.sessionId,
          sequence: activeChunk.sequence,
          payloadHash: hash,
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

    // Clean up active_trip and its chunks (data is now in pending_* tables)
    await _db.deleteActiveTrip(trip.sessionId);
    await _db.deleteChunksForTrip(trip.sessionId);
  }

  /// Compute a stable SHA-256 hash of the chunk payload JSON.
  /// Mirrors the client-side hash used by ChunkBuilder so the sync engine
  /// can detect duplicates before retrying uploads.
  static String _computeChunkHash(String gpsSamplesJson, String motionSamplesJson) {
    // Reconstruct the canonical payload map and hash its JSON representation.
    final gps = jsonDecode(gpsSamplesJson) as List;
    final motion = jsonDecode(motionSamplesJson) as List;
    final payload = {'gps': gps, 'motion': motion};
    final bytes = utf8.encode(jsonEncode(payload));
    return sha256.convert(bytes).toString();
  }
}
