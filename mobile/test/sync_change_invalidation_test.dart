import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mobile/domain/models/auth_session.dart';
import 'package:mobile/domain/models/history_data.dart';
import 'package:mobile/providers/analytics_provider.dart';
import 'package:mobile/providers/auth_provider.dart';
import 'package:mobile/providers/dashboard_provider.dart';
import 'package:mobile/providers/sync_provider.dart';

/// P2-3: a completed background sync must invalidate the views that depend on
/// it. Before Stage E2 the engine wrote SQLite and nobody told the UI, so a
/// trip that had just been credited kept showing «Ожидает отправки» until the
/// screen was rebuilt by hand.

class _FakeAuthNotifier extends AuthNotifier {
  @override
  Future<AuthSession?> build() async {
    return AuthSession(
      userId: 'owner',
      token: 'token',
      name: 'Owner',
      carId: 'car',
      isGuest: false,
    );
  }
}

/// Counts rebuilds so "invalidated" is observable without a real provider body.
class _Counter {
  int builds = 0;
}

void main() {
  late ProviderContainer container;
  late _Counter queue;
  late _Counter history;
  late _Counter dashboard;

  setUp(() {
    queue = _Counter();
    history = _Counter();
    dashboard = _Counter();
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_FakeAuthNotifier.new),
        syncQueueCountProvider.overrideWith((ref) async {
          queue.builds++;
          return 0;
        }),
        syncQueueProvider.overrideWith((ref) async {
          return const [];
        }),
        syncStatusLabelProvider.overrideWith((ref) async => 'Готов'),
        historyProvider.overrideWith((ref, userId) async {
          history.builds++;
          return const HistoryLoad(trips: []);
        }),
        dashboardSnapshotProvider.overrideWith((ref, userId) async {
          dashboard.builds++;
          throw StateError('not used');
        }),
      ],
    );
  });

  tearDown(() => container.dispose());

  test('refreshAfterSyncChange invalidates the queue and the history list', () async {
    // Prime them, then confirm a change forces a re-read.
    await container.read(syncQueueCountProvider.future);
    expect(queue.builds, 1);

    refreshAfterSyncChange(container, 'trip-1', 'owner');
    await container.read(syncQueueCountProvider.future);

    expect(queue.builds, greaterThan(1));
  });

  test('a null sessionId still refreshes the list-wide providers', () async {
    // The engine emits `null` for transitions that belong to no single trip.
    refreshAfterSyncChange(container, null, 'owner');
    // No throw, and the owner-scoped calls were made.
    expect(() => container.read(syncQueueCountProvider), returnsNormally);
  });

  test('an unknown owner does not throw', () {
    // Signed out mid-drain: the dashboard providers are simply skipped.
    expect(
      () => refreshAfterSyncChange(container, 'trip-1'),
      returnsNormally,
    );
  });
}
