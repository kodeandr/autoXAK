import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../domain/models/analytics_data.dart';
import '../data/datasources/local/app_database.dart';
import 'dashboard_provider.dart';

/// Analytics repository — trip history and stats
class AnalyticsRepository {
  final AppDatabase _db;

  AnalyticsRepository(this._db);

  /// Get all synced trips for a user and compute aggregate analytics.
  Future<AnalyticsData> getAnalytics(String userId) async {
    final db = await _db.db;

    final syncedRows = await db.query(
      'pending_trips',
      where: 'user_id = ? AND status = ?',
      whereArgs: [userId, 'SYNCED'],
      orderBy: 'created_at DESC',
    );

    final pendingRows = await db.rawQuery(
      'SELECT COUNT(*) as cnt FROM pending_trips WHERE user_id = ? AND status = ?',
      [userId, 'PENDING'],
    );
    final pendingCount = (pendingRows.isNotEmpty
        ? pendingRows.first['cnt'] as int?
        : null) ?? 0;

    final trips = syncedRows.map((row) {
      final record = PendingTripRow.fromMap(row);
      final result = record.serverResult != null
          ? jsonDecode(record.serverResult!) as Map<String, dynamic>
          : <String, dynamic>{};

      return TripSummary(
        id: record.sessionId,
        savings: (result['savings'] as num?)?.toDouble() ?? 0.0,
        date: DateTime.fromMillisecondsSinceEpoch(record.startedAtMs),
        durationSeconds:
            ((record.endedAtMs - record.startedAtMs) / 1000).toInt(),
        distanceKm: (result['distance_km'] as num?)?.toDouble() ?? 0.0,
        harshStarts: result['harsh_starts'] as int? ?? 0,
        harshBrakes: result['harsh_brakes'] as int? ?? 0,
        idleSeconds: result['idle_seconds'] as int? ?? 0,
        bumpCount: result['bump_count'] as int? ?? 0,
        smoothnessScore:
            (result['smoothness_score'] as num?)?.toDouble() ?? 0.0,
        syncStatus: 'synced',
      );
    }).toList();

    final totalSavings =
        trips.fold<double>(0.0, (sum, trip) => sum + trip.savings);

    return AnalyticsData(
      totalSavings: totalSavings,
      totalTrips: trips.length,
      trips: trips,
      offlineQueueCount: pendingCount,
    );
  }
}

final analyticsRepositoryProvider = Provider((ref) {
  final dbAsync = ref.watch(appDatabaseProvider);
  return dbAsync.maybeWhen(
    data: (db) => AnalyticsRepository(db),
    orElse: () => AnalyticsRepository(AppDatabase()),
  );
});

/// Analytics data provider
final analyticsProvider =
    FutureProvider.family<AnalyticsData, String>((ref, userId) async {
  final repo = ref.watch(analyticsRepositoryProvider);
  return repo.getAnalytics(userId);
});
