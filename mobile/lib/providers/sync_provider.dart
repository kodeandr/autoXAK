import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/datasources/local/app_database.dart';
import '../data/services/offline_sync_engine.dart';
import '../data/datasources/remote/recordings_api.dart';
import '../providers/dashboard_provider.dart';
import 'analytics_provider.dart';
import 'auth_provider.dart';
import 'recovery_provider.dart';

/// The one owner-scoped sync engine.
///
/// Watching [authProvider] means a login / logout / user switch disposes the
/// previous engine (cancelling its connectivity listener and retry timer)
/// before the new owner gets their own. Signed out yields `null`.
final offlineSyncEngineProvider = FutureProvider<OfflineSyncEngine?>((ref) async {
  final userId = ref.watch(authProvider).asData?.value?.userId;
  if (userId == null) return null;
  final db = await ref.watch(appDatabaseProvider.future);
  // Re-read after the await: the session may have changed while opening.
  if (ref.read(authProvider).asData?.value?.userId != userId) return null;
  final dio = ref.watch(dioClientProvider);
  final engine = OfflineSyncEngine(
    db: db,
    userId: userId,
    apiV2: RecordingsApiV2(dio),
    apiV1: RecordingsApiV1(dio),
    connectivity: Connectivity(),
    onAuthRequired: () {
      // A 401 pauses the queue (status stays PENDING) and fires the shared
      // auth hook, so local trips survive until the owner signs in again.
      ref.read(authUnauthorizedHandlerProvider)(401);
      refreshSyncQueueRef(ref);
    },
  );
  ref.onDispose(engine.dispose);
  engine.startMonitoring();
  // Initial drain without blocking the provider.
  unawaited(engine.sync());
  return engine;
});

/// Refresh every queue-facing provider (badge count, list, status label).
/// Accepts both `Ref` and `WidgetRef`.
void refreshSyncQueueRef(dynamic ref) {
  ref.invalidate(syncQueueCountProvider);
  ref.invalidate(syncQueueProvider);
  ref.invalidate(syncStatusLabelProvider);
}

/// Offline sync queue count — the number of not-yet-synced trips (HUD badge)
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
        (t) => t.lastError != null && t.lastError!.contains('Сессия истекла'),
      )
      .isNotEmpty;

  if (authError) return 'Требуется вход';
  if (failed > 0) return 'Ошибка отправки';
  if (pending > 0) return 'Офлайн: $pending';
  return 'Готов';
});

/// Resolve the owner-scoped engine, or `null` when signed out.
/// Accepts both `Ref` (providers) and `WidgetRef` (callbacks from widgets).
Future<OfflineSyncEngine?> readSyncEngine(dynamic ref) async {
  try {
    return await ref.read(offlineSyncEngineProvider.future);
  } catch (_) {
    return null; // Signed out / still restoring: nothing to sync.
  }
}

/// Shape of the two queue actions the history screen exposes.
typedef QueuedTripAction = Future<void> Function(WidgetRef ref, String sessionId);

/// Injectable handles so widget tests can assert the exact session each button
/// targets without opening a database or starting the sync engine.
final retryQueuedTripProvider = Provider<QueuedTripAction>(
  (ref) => retryQueuedTrip,
);

final deleteQueuedTripProvider = Provider<QueuedTripAction>(
  (ref) => deleteQueuedTrip,
);

/// Delete a trip from the local queue
Future<void> deleteQueuedTrip(WidgetRef ref, String sessionId) async {
  final db = await ref.read(appDatabaseProvider.future);
  final userId = ref.read(authProvider).asData?.value?.userId;
  if (userId == null) return;
  await db.deletePendingTrip(sessionId, userId: userId);
  refreshSyncQueueRef(ref);
}

/// Re-arm and sync only the given trip.
///
/// Also refreshes the history and dashboard views: a successful retry turns a
/// local `PENDING` row into a server-synced trip with a real result.
Future<void> retryQueuedTrip(WidgetRef ref, String sessionId) async {
  final engine = await readSyncEngine(ref);
  await engine?.retryTrip(sessionId);
  refreshSyncQueueRef(ref);
  ref.invalidate(localTripProvider(sessionId));
  final userId = ref.read(authProvider).asData?.value?.userId;
  if (userId != null) {
    ref.invalidate(historyProvider);
    ref.invalidate(dashboardSnapshotProvider(userId));
    ref.invalidate(dashboardProvider(userId));
  }
}

/// One non-blocking drain attempt for a single queued trip.
///
/// `TripSummaryPage` calls this when the trip it opened is still `PENDING`: an
/// online trip then transitions to its real server result in place, without
/// the user leaving the screen. Returns `true` when the trip reached `SYNCED`.
Future<bool> attemptSyncForTrip(WidgetRef ref, String sessionId) async {
  final engine = await readSyncEngine(ref);
  if (engine == null) return false;
  try {
    await engine.retryTrip(sessionId);
  } catch (_) {
    // A failed attempt leaves the row exactly as it was; the page keeps
    // showing the honest pending state.
  }
  refreshSyncQueueRef(ref);
  ref.invalidate(localTripProvider(sessionId));
  final db = await ref.read(appDatabaseProvider.future);
  final userId = ref.read(authProvider).asData?.value?.userId;
  final row = userId == null
      ? null
      : await db.getPendingTrip(sessionId, userId: userId);
  final synced = row?.status == 'SYNCED';
  if (synced && userId != null) {
    ref.invalidate(historyProvider);
    ref.invalidate(dashboardSnapshotProvider(userId));
    ref.invalidate(dashboardProvider(userId));
  }
  return synced;
}

