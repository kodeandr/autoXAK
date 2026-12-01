import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/datasources/local/app_database.dart';
import '../data/services/offline_sync_engine.dart';
import '../data/datasources/remote/recordings_api.dart';
import '../providers/dashboard_provider.dart';
import 'auth_provider.dart';

/// Offline sync engine provider
final offlineSyncEngineProvider = FutureProvider<OfflineSyncEngine>((ref) async {
  final db = await ref.watch(appDatabaseProvider.future);
  final dio = ref.watch(dioClientProvider);
  final apiV2 = RecordingsApiV2(dio);
  final apiV1 = RecordingsApiV1(dio);
  return OfflineSyncEngine(db: db, apiV2: apiV2, apiV1: apiV1);
});

/// Offline sync queue count — the number of PENDING trips (for HUD badge)
final syncQueueCountProvider = FutureProvider<int>((ref) async {
  final db = await ref.watch(appDatabaseProvider.future);
  final trips = await db.getPendingTrips();
  return trips.length;
});

/// Offline sync queue list — all PENDING and FAILED_PERMANENT trips
final syncQueueProvider = FutureProvider<List<PendingTripRow>>((ref) async {
  final db = await ref.watch(appDatabaseProvider.future);
  return db.getPendingTrips();
});

/// Sync status badge text — mirrors the PWA's offline sync badge
/// Returns one of: 'Готов', 'Офлайн: N', 'Синхронизация', 'Требуется вход', 'Ошибка отправки'
final syncStatusLabelProvider = FutureProvider<String>((ref) async {
  final db = await ref.watch(appDatabaseProvider.future);
  final trips = await db.getPendingTrips();
  final pending = trips.where((t) => t.status == 'PENDING').length;
  final failed = trips.where((t) => t.status == 'FAILED_PERMANENT').length;
  final authError = trips
      .where((t) =>
          t.lastError != null && t.lastError!.contains('re-authenticate'))
      .isNotEmpty;

  if (authError) return 'Требуется вход';
  if (failed > 0) return 'Ошибка отправки';
  if (pending > 0) return 'Офлайн: $pending';
  return 'Готов';
});

/// Delete a trip from the local queue
Future<void> deleteQueuedTrip(WidgetRef ref, String sessionId) async {
  final db = await ref.read(appDatabaseProvider.future);
  await db.deletePendingTrip(sessionId);
  await db.deletePendingChunksForTrip(sessionId);
  ref.invalidate(syncQueueProvider);
  ref.invalidate(syncQueueCountProvider);
  ref.invalidate(syncStatusLabelProvider);
}

/// Trigger a sync retry for a specific trip
Future<void> retryQueuedTrip(WidgetRef ref, String sessionId) async {
  final engine = await ref.read(offlineSyncEngineProvider.future);
  await engine.sync();
  ref.invalidate(syncQueueProvider);
  ref.invalidate(syncQueueCountProvider);
  ref.invalidate(syncStatusLabelProvider);
}
