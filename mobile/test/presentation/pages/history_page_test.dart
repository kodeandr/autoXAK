import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/domain/models/auth_session.dart';
import 'package:mobile/domain/models/dashboard_snapshot.dart';
import 'package:mobile/domain/models/history_data.dart';
import 'package:mobile/presentation/pages/history_page.dart';
import 'package:mobile/presentation/widgets/progress_chart_card.dart';
import 'package:mobile/presentation/widgets/theme.dart';
import 'package:mobile/providers/analytics_provider.dart';
import 'package:mobile/providers/auth_provider.dart';
import 'package:mobile/providers/dashboard_provider.dart';
import 'package:mobile/providers/sync_provider.dart';

class _FakeAuthNotifier extends AuthNotifier {
  @override
  Future<AuthSession?> build() async {
    return AuthSession(
      userId: 'test_user',
      token: 'test_token',
      name: 'Test User',
      carId: 'test_car',
      isGuest: false,
    );
  }
}

/// `retryQueuedTrip` / `deleteQueuedTrip` are the page's two side effects; they
/// are replaced so the widget test needs no database, engine or network.
final List<String> retriedSessions = <String>[];
final List<String> deletedSessions = <String>[];

ProgressSnapshot _progressWithPoints() => const ProgressSnapshot(
  days: 7,
  policy: 'smooth-sample-fraction-1',
  tripCount: 3,
  average: 80.0,
  sufficientData: true,
  points: [
    ProgressPoint(date: '2026-12-09', score: null),
    ProgressPoint(date: '2026-12-10', score: 75.0),
    ProgressPoint(date: '2026-12-11', score: 85.0),
    ProgressPoint(date: '2026-12-12', score: null),
  ],
  periodStart: '2026-12-09',
  periodEnd: '2026-12-15',
);

Widget _build({
  required List<HistoryTrip> trips,
  String? serverError,
  ProgressSnapshot? progress,
  PeriodAnalytics? period,
}) {
  return ProviderScope(
    overrides: [
      authProvider.overrideWith(_FakeAuthNotifier.new),
      historyProvider.overrideWith(
        (ref, userId) async =>
            HistoryLoad(trips: trips, serverError: serverError),
      ),
      progressPointsProvider.overrideWith(
        (ref, key) async => progress ?? const ProgressSnapshot(days: 7),
      ),
      analyticsPeriodProvider.overrideWith(
        (ref, key) async =>
            period ??
            const PeriodAnalytics(summary: PeriodSummary(totalTrips: 0)),
      ),
      retryQueuedTripOverride,
      deleteQueuedTripOverride,
    ],
    child: MaterialApp(
      theme: AppTheme.buildTheme(),
      home: const HistoryPage(),
    ),
  );
}

void main() {
  setUp(() {
    retriedSessions.clear();
    deletedSessions.clear();
  });

  group('HistoryPage', () {
    testWidgets('merges server and local queue rows without duplicates', (
      tester,
    ) async {
      final trips = [
        HistoryTrip(
          sessionId: 'server-1',
          createdAt: DateTime(2026, 12, 14, 10),
          savingsRub: 45.5,
          distanceKm: 12.0,
          durationSeconds: 1500,
          smoothScore: 90,
          syncStatus: 'SYNCED',
        ),
        HistoryTrip(
          sessionId: 'pending-1',
          createdAt: DateTime(2026, 12, 13, 9),
          durationSeconds: 900,
          syncStatus: 'PENDING',
        ),
        HistoryTrip(
          sessionId: 'failed-1',
          createdAt: DateTime(2026, 12, 12, 8),
          durationSeconds: 600,
          syncStatus: 'FAILED_PERMANENT',
          lastError: 'Отправка сессии отклонена сервером: 422',
        ),
      ];

      await tester.pumpWidget(_build(trips: trips));
      await tester.pumpAndSettle();

      // Server row renders its real savings; queue rows never invent one — a
      // local trip the server has not calculated shows «нет данных».
      expect(find.text('+45,5 ₽'), findsOneWidget);
      // Summary card (no period figure) plus the two queue rows.
      expect(find.text('нет данных'), findsNWidgets(3));

      // Status badges carry the honest queue state.
      expect(find.text('Ожидает отправки'), findsOneWidget);
      expect(find.text('Ошибка отправки'), findsOneWidget);

      // The Russian reason is surfaced on the failed row.
      expect(
        find.text('Отправка сессии отклонена сервером: 422'),
        findsOneWidget,
      );

      // Both queue rows show the wired actions; the synced one does not.
      expect(find.text('Повторить отправку'), findsNWidgets(2));
      expect(find.text('Удалить'), findsNWidgets(2));
      expect(find.text('Подробнее'), findsOneWidget);
    });

    testWidgets('renders the real progress chart when points exist', (
      tester,
    ) async {
      await tester.pumpWidget(
        _build(trips: const [], progress: _progressWithPoints()),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ProgressChartCard), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);
      expect(find.text('Динамика прогресса'), findsOneWidget);
      expect(find.text('2026-12-09'), findsOneWidget);
      expect(find.text('2026-12-15'), findsOneWidget);
      expect(find.textContaining('Нет оценённых поездок'), findsNothing);
    });

    testWidgets('shows the Russian empty state when no point is scored', (
      tester,
    ) async {
      await tester.pumpWidget(
        _build(
          trips: const [],
          progress: const ProgressSnapshot(
            days: 7,
            points: [
              ProgressPoint(date: '2026-12-14', score: null),
              ProgressPoint(date: '2026-12-15', score: null),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Нет оценённых поездок за 7 дней'),
        findsOneWidget,
      );
    });

    testWidgets('7 / 30 day toggle moves both the summary and the chart', (
      tester,
    ) async {
      final requested = <int>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(_FakeAuthNotifier.new),
            historyProvider.overrideWith(
              (ref, userId) async => const HistoryLoad(trips: []),
            ),
            progressPointsProvider.overrideWith((ref, key) async {
              requested.add(key.$2);
              return ProgressSnapshot(
                days: key.$2,
                points: [
                  ProgressPoint(date: '2026-12-14', score: 70),
                  ProgressPoint(date: '2026-12-15', score: 80),
                ],
                sufficientData: true,
              );
            }),
            analyticsPeriodProvider.overrideWith(
              (ref, key) async => PeriodAnalytics(
                summary: PeriodSummary(
                  totalTrips: key.$2 == 7 ? 2 : 9,
                  totalSavingsRub: key.$2 == 7 ? 10.0 : 99.0,
                ),
              ),
            ),
            retryQueuedTripOverride,
            deleteQueuedTripOverride,
          ],
          child: MaterialApp(
            theme: AppTheme.buildTheme(),
            home: const HistoryPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(requested, contains(7));
      expect(find.text('за 7 дней'), findsOneWidget);
      expect(find.text('2 поездок'), findsOneWidget);

      await tester.tap(find.text('30 дней'));
      await tester.pumpAndSettle();

      expect(requested, contains(30));
      expect(find.text('за 30 дней'), findsOneWidget);
      expect(find.text('9 поездок'), findsOneWidget);
    });

    testWidgets('a failing period never borrows the lifetime dashboard total', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(_FakeAuthNotifier.new),
            historyProvider.overrideWith(
              (ref, userId) async => const HistoryLoad(trips: []),
            ),
            // The period endpoint is down…
            analyticsPeriodProvider.overrideWith(
              (ref, key) async => throw StateError('HTTP 503'),
            ),
            progressPointsProvider.overrideWith(
              (ref, key) async => throw StateError('HTTP 503'),
            ),
            // …while the lifetime figure is very much alive.
            dashboardSnapshotProvider.overrideWith(
              (ref, userId) async => const DashboardSnapshot(
                userId: 'test_user',
                totalSavingsRub: 98765.0,
                totalTrips: 412,
              ),
            ),
            retryQueuedTripOverride,
            deleteQueuedTripOverride,
          ],
          child: MaterialApp(
            theme: AppTheme.buildTheme(),
            home: const HistoryPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Under a 7-day heading the lifetime number would be a lie.
      expect(find.text('+98 765 ₽'), findsNothing);
      expect(find.text('+98 765'), findsNothing);
      expect(find.textContaining('412'), findsNothing);
      expect(find.text('Всего сбережено · 7 дней'), findsOneWidget);
      // The card and the trip list both stay honest.
      expect(find.text('нет данных'), findsWidgets);
      expect(find.text('Поездок: нет данных'), findsOneWidget);
      // A failed progress call says so instead of drawing an empty chart.
      expect(find.text('Не удалось загрузить прогресс'), findsOneWidget);
    });

    testWidgets('the period figure is shown when the period call succeeds', (
      tester,
    ) async {
      await tester.pumpWidget(
        _build(
          trips: const [],
          period: const PeriodAnalytics(
            summary: PeriodSummary(totalTrips: 4, totalSavingsRub: 321.5),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('+321,5 ₽'), findsOneWidget);
      expect(find.text('4 поездок'), findsOneWidget);
      expect(find.text('Всего сбережено · 7 дней'), findsOneWidget);
    });

    testWidgets('«Повторить отправку» retries exactly that session', (
      tester,
    ) async {
      await tester.pumpWidget(
        _build(
          trips: [
            HistoryTrip(
              sessionId: 'pending-1',
              createdAt: DateTime(2026, 12, 13, 9),
              durationSeconds: 900,
              syncStatus: 'PENDING',
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Повторить отправку'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Повторить отправку'));
      await tester.pumpAndSettle();

      expect(retriedSessions, ['pending-1']);
      expect(deletedSessions, isEmpty);
    });

    testWidgets('«Удалить» deletes exactly that session', (tester) async {
      await tester.pumpWidget(
        _build(
          trips: [
            HistoryTrip(
              sessionId: 'failed-1',
              createdAt: DateTime(2026, 12, 12, 8),
              durationSeconds: 600,
              syncStatus: 'FAILED_PERMANENT',
              lastError: 'Сервер отклонил данные (422)',
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Удалить'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();

      expect(deletedSessions, ['failed-1']);
      expect(retriedSessions, isEmpty);
    });

    testWidgets('empty history without an outage says «Поездок пока нет»', (
      tester,
    ) async {
      await tester.pumpWidget(_build(trips: const []));
      await tester.pumpAndSettle();

      expect(find.text('Поездок пока нет'), findsOneWidget);
    });

    testWidgets('a server outage still renders the local queue', (
      tester,
    ) async {
      await tester.pumpWidget(
        _build(
          serverError: 'История поездок недоступна: нет соединения',
          trips: [
            HistoryTrip(
              sessionId: 'pending-1',
              createdAt: DateTime(2026, 12, 13, 9),
              durationSeconds: 900,
              syncStatus: 'PENDING',
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Ожидает отправки'), findsOneWidget);
      expect(find.text('Ожидают синхронизации: 1'), findsOneWidget);
    });
  });
}

/// Overrides for the two queue side effects, kept at the bottom so the widget
/// tests read as data first.
final retryQueuedTripOverride = retryQueuedTripProvider.overrideWith((ref) {
  return (WidgetRef _, String sessionId) async {
    retriedSessions.add(sessionId);
  };
});

final deleteQueuedTripOverride = deleteQueuedTripProvider.overrideWith((ref) {
  return (WidgetRef _, String sessionId) async {
    deletedSessions.add(sessionId);
  };
});
