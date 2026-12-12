/// Recovery reads only the authenticated owner's persisted recording.
library;

import '../datasources/local/app_database.dart';

class CrashRecoveryManager {
  final AppDatabase _db;
  final int Function() _nowMs;
  static const int recoveryWindowMs = 12 * 60 * 60 * 1000;

  CrashRecoveryManager(this._db, {int Function()? nowMs})
    : _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  Future<ActiveTripRow?> checkForRecoverableSession(String userId) async {
    final trip = await _db.getAnyActiveTrip(userId);
    if (trip == null) return null;
    if (_nowMs() - trip.createdAt < recoveryWindowMs) return trip;
    await finishRecoveredTrip(trip.sessionId, userId: userId);
    return null;
  }

  Future<int> getRecoverableChunkCount(
    String sessionId, {
    required String userId,
  }) => _db.countChunksForTrip(sessionId, userId: userId);

  Future<PendingTripRow> finishRecoveredTrip(
    String sessionId, {
    required String userId,
  }) => _db.finalizeActiveTripToPending(
    sessionId: sessionId,
    userId: userId,
    endReason: 'interrupted',
  );
}
