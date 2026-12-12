import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/datasources/local/app_database.dart';
import '../data/services/offline_sync_engine.dart';
import '../data/datasources/remote/recordings_api.dart';
import '../providers/dashboard_provider.dart';
import 'auth_provider.dart';

/// Offline sync engine provider
final offlineSyncEngineProvider = FutureProvider<OfflineSyncEngine>((
  ref,
) async {
  final userId = ref.watch(authProvider).asData?.value?.userId;
  final db = await ref.watch(appDatabaseProvider.future);
  final dio = ref.watch(dioClientProvider);
  final apiV2 = RecordingsApiV2(dio);
  final apiV1 = RecordingsApiV1(dio);
  if (userId == null) throw StateError('Authentication required');
  final engine = OfflineSyncEngine(
    userId: userId,
    db: db,
    apiV2: apiV2,
    apiV1: apiV1,
  );
  ref.onDispose(engine.dispose);
  return engine;
});

/// Offline sync queue count — the number of PENDING trips (for HUD badge)
final syncQueueCountProvider = FutureProvider<int>((ref) async {
  final userId = ref.watch(authProvider).asData?.value?.userId;
  final db = await ref.watch(appDatabaseProvider.future);
  final trips = userId == null
      ? <PendingTripRow>[]
      : await db.getPendingTrips(
          userId,
          statuses: ['PENDING', 'FAILED_PERMANENT'],
        );
  return trips.length;
});

/// Offline sync queue list — all PENDING and FAILED_PERMANENT trips
final syncQueueProvider = FutureProvider<List<PendingTripRow>>((ref) async {
  final userId = ref.watch(authProvider).asData?.value?.userId;
  final db = await ref.watch(appDatabaseProvider.future);
  return userId == null
      ? []
      : db.getPendingTrips(userId, statuses: ['PENDING', 'FAILED_PERMANENT']);
});

/// Sync status badge text — mirrors the PWA's offline sync badge
/// Returns one of: 'Готов', 'Офлайн: N', 'Синхронизация', 'Требуется вход', 'Ошибка отправки'
final syncStatusLabelProvider = FutureProvider<String>((ref) async {
  final userId = ref.watch(authProvider).asData?.value?.userId;
  final db = await ref.watch(appDatabaseProvider.future);
  final trips = userId == null
      ? <PendingTripRow>[]
      : await db.getPendingTrips(
          userId,
          statuses: ['PENDING', 'FAILED_PERMANENT'],
        );
  final pending = trips.where((t) => t.status == 'PENDING').length;
  final failed = trips.where((t) => t.status == 'FAILED_PERMANENT').length;
  final authError = trips
      .where(
        (t) => t.lastError != null && t.lastError!.contains('re-authenticate'),
      )
      .isNotEmpty;

  if (authError) return 'Требуется вход';
  if (failed > 0) return 'Ошибка отправки';
  if (pending > 0) return 'Офлайн: $pending';
  return 'Готов';
});

/// Delete a trip from the local queue
Future<void> deleteQueuedTrip(WidgetRef ref, String sessionId) async {
  final db = await ref.read(appDatabaseProvider.future);
  final userId = ref.read(authProvider).asData?.value?.userId;
  if (userId == null) return;
  await db.deletePendingTrip(sessionId, userId: userId);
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
