import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/domain/models/auth_session.dart';
import 'package:mobile/domain/models/dashboard_snapshot.dart';
import 'package:mobile/domain/models/history_data.dart';
import 'package:mobile/presentation/pages/history_page.dart';
import 'package:mobile/presentation/widgets/app_bottom_nav_bar.dart';
import 'package:mobile/presentation/widgets/figma_kit.dart';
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

/// Pumps the page at a realistic phone size. The default 800x600 test
/// viewport is shorter than any phone, and the trip list is a lazy ListView —
/// at 600px tall its rows would never be built.
Future<void> _pumpPage(
  WidgetTester tester, {
  required List<HistoryTrip> trips,
  String? serverError,
  ProgressSnapshot? progress,
  PeriodAnalytics? period,
  Size size = const Size(390, 844),
  Key? key,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    KeyedSubtree(
      key: key,
      child: _build(
        trips: trips,
        serverError: serverError,
        progress: progress,
        period: period,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    retriedSessions.clear();
    deletedSessions.clear();
  });

  group('HistoryPage', () {
    testWidgets('the piggy bank totals the rows and pluralises them', (
      tester,
    ) async {
      final trips = [
        HistoryTrip(
          sessionId: 'a',
          createdAt: DateTime(2026, 12, 14, 10),
          savingsRub: 45.5,
          distanceKm: 12.0,
          durationSeconds: 1500,
          smoothScore: 90,
          syncStatus: 'SYNCED',
        ),
        HistoryTrip(
          sessionId: 'b',
          createdAt: DateTime(2026, 12, 13, 9),
          savingsRub: 4.5,
          distanceKm: 2.0,
          durationSeconds: 600,
          syncStatus: 'SYNCED',
        ),
      ];

      await _pumpPage(tester, trips: trips);

      expect(find.text('Моя копилка'), findsOneWidget);
      // Always two decimals, lime, exactly as the Figma «+0.00 ₽».
      expect(find.text('+50.00 ₽'), findsOneWidget);
      expect(find.text('2 поездки'), findsOneWidget);
      // The old period heading and the distance line are gone.
      expect(find.textContaining('Всего сбережено'), findsNothing);
      expect(find.textContaining('Пробег'), findsNothing);
    });

    testWidgets('Russian pluralisation for 1 / 2 / 5 trips', (tester) async {
      // A fresh ProviderScope per count: re-pumping the identical tree would
      // keep the previous overrides and never rebuild with the new trips.
      var generation = 0;
      Future<void> pumpWith(int count) async {
        await _pumpPage(
          tester,
          key: ValueKey(generation++),
          // Tall enough that the lazy ListView builds every row it asserts on.
          size: const Size(390, 2400),
          trips: [
            for (var i = 0; i < count; i++)
              HistoryTrip(
                sessionId: 's$i',
                createdAt: DateTime(2026, 12, 14, 10),
                savingsRub: 1.0,
                durationSeconds: 600,
                syncStatus: 'SYNCED',
              ),
          ],
        );
      }

      await pumpWith(1);
      expect(find.text('1 поездка'), findsOneWidget);

      await pumpWith(2);
      expect(find.text('2 поездки'), findsOneWidget);

      await pumpWith(5);
      expect(find.text('5 поездок'), findsOneWidget);
    });

    testWidgets('a sub-minute trip renders in seconds, never 0 ч 00 мин', (
      tester,
    ) async {
      await _pumpPage(tester, trips: [
            HistoryTrip(
              sessionId: 'short',
              createdAt: DateTime(2026, 12, 22, 6, 52),
              savingsRub: 1.25,
              distanceKm: 0.4,
              durationSeconds: 55,
              syncStatus: 'SYNCED',
            ),
          ],);

      expect(find.textContaining('55 с'), findsOneWidget);
      expect(find.textContaining('0 ч 00 мин'), findsNothing);
      // The date is the web's `22 декабря, 06:52` shape.
      expect(find.textContaining('22 декабря, 06:52'), findsOneWidget);
    });

    testWidgets('shows the bottom tab bar and respects the SafeArea', (
      tester,
    ) async {
      const bottomInset = 48.0;
      const screenHeight = 844.0;
      tester.view.physicalSize = const Size(390, screenHeight);
      tester.view.devicePixelRatio = 1.0;
      tester.view.padding = const FakeViewPadding(bottom: bottomInset);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPadding);

      // A device with a real system inset, as MediaQuery sees it on Android.
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(390, screenHeight),
            padding: EdgeInsets.only(bottom: bottomInset),
            viewPadding: EdgeInsets.only(bottom: bottomInset),
          ),
          child: _build(trips: const []),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AppBottomNavBar), findsOneWidget);

      // The bar's background may bleed to the physical edge, but every tab
      // glyph must sit entirely above the 48px system inset: nothing tappable
      // is painted under `◁ ◯ ▢`.
      final navRect = tester.getRect(find.byType(AppBottomNavBar));
      expect(navRect.bottom, lessThanOrEqualTo(screenHeight));
      final glyph = tester.getRect(
        find.descendant(
          of: find.byType(AppBottomNavBar),
          matching: find.byType(CustomPaint),
        ).first,
      );
      expect(
        glyph.bottom,
        lessThanOrEqualTo(screenHeight - bottomInset),
        reason: 'a tab icon overlaps the Android system bar',
      );
    });

    testWidgets('empty history offers the underlined «Начать поездку»', (
      tester,
    ) async {
      await _pumpPage(tester, trips: const []);

      expect(find.text('Пока нет сохраненных поездок'), findsOneWidget);
      final link = find.text('Начать поездку');
      expect(link, findsOneWidget);
      final text = tester.widget<Text>(link);
      expect(text.style?.decoration, TextDecoration.underline);
    });

    testWidgets('a trip row shows «Подробнее» and opens the Figma modal', (
      tester,
    ) async {
      await _pumpPage(tester, trips: [
            HistoryTrip(
              sessionId: 'server-1',
              createdAt: DateTime(2026, 12, 14, 10),
              savingsRub: 45.51,
              distanceKm: 12.0,
              durationSeconds: 1500,
              smoothScore: 90,
              harshAccelCount: 2,
              harshBrakeCount: 4,
              roadAnomaliesCount: 3,
              idleMinutes: 5,
              syncStatus: 'SYNCED',
            ),
          ],);

      // No green car icon on the row any more.
      expect(find.byIcon(Icons.directions_car), findsNothing);
      // The piggy bank (45.51) and the row (45.51) both show this amount.
      expect(find.text('+45.51 ₽'), findsNWidgets(2));

      await tester.tap(find.text('Подробнее'));
      await tester.pumpAndSettle();

      // The piggy bank, the row and the modal's big amount.
      expect(find.text('+45.51 ₽'), findsNWidgets(3));
      // The 2×3 grid with the Figma labels.
      for (final label in [
        'Резкие старты',
        'Резкие торможения',
        'Время в пробках',
        'Неровности',
        'Дистанция',
        'Время поездки',
      ]) {
        expect(find.text(label), findsWidgets, reason: 'missing tile «$label»');
      }
      expect(find.text('5 мин'), findsOneWidget);
      expect(find.text('90 / 100'), findsOneWidget);
      // The caption is the same one the summary uses, word for word — the
      // modal and the summary must not describe the same number differently.
      expect(
        find.text(
          'Расчётная экономия на топливе\nотносительно базового лихача',
        ),
        findsOneWidget,
      );
      expect(find.text('Сэкономлено на топливе\nотносительно лихача'), findsNothing);
    });

    testWidgets('a missing metric in the modal is «—», not «0»', (
      tester,
    ) async {
      await _pumpPage(tester, trips: [
            HistoryTrip(
              sessionId: 'server-2',
              createdAt: DateTime(2026, 12, 14, 10),
              savingsRub: 1.0,
              durationSeconds: 600,
              syncStatus: 'SYNCED',
            ),
          ],);

      await tester.tap(find.text('Подробнее'));
      await tester.pumpAndSettle();

      // Harsh counts, anomalies and distance were never sent.
      expect(find.text('—'), findsWidgets);
      expect(find.text('0'), findsNothing);
    });

    testWidgets('renders the real progress chart when points exist', (
      tester,
    ) async {
      await _pumpPage(tester, trips: const [], progress: _progressWithPoints());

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
      await _pumpPage(tester, trips: const [],
          progress: const ProgressSnapshot(
            days: 7,
            points: [
              ProgressPoint(date: '2026-12-14', score: null),
              ProgressPoint(date: '2026-12-15', score: null),
            ],
          ),);

      expect(
        find.textContaining('Нет оценённых поездок за 7 дней'),
        findsOneWidget,
      );
    });

    testWidgets('the 7 / 30 toggle lives inside the progress card', (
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
              (ref, key) async => const PeriodAnalytics(
                summary: PeriodSummary(totalTrips: 0),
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
      // The toggle is a segment inside the «Динамика прогресса» card, not a
      // bright lime button floating outside it.
      expect(find.text('7 дней'), findsOneWidget);
      expect(find.text('30 дней'), findsOneWidget);
      // Both the title and the toggle sit inside the same SectionCard, and the
      // chart below them is a body-only ProgressChartCard (no own chrome).
      final card = find.ancestor(
        of: find.text('Динамика прогресса'),
        matching: find.byType(SectionCard),
      );
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.text('7 дней')),
        findsOneWidget,
      );
      expect(
        tester.widget<ProgressChartCard>(find.byType(ProgressChartCard)).chrome,
        isFalse,
      );

      await tester.tap(find.text('30 дней'));
      await tester.pumpAndSettle();

      expect(requested, contains(30));
    });

    testWidgets('queue rows carry their status and wired actions', (
      tester,
    ) async {
      await _pumpPage(tester, trips: [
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
          ],);

      // A queue row never invents a saving.
      expect(find.text('—'), findsWidgets);
      expect(find.text('Ожидает отправки'), findsWidgets);
      expect(find.text('Ошибка отправки'), findsWidgets);

      // The Russian reason is surfaced on the failed row.
      expect(
        find.text('Отправка сессии отклонена сервером: 422'),
        findsOneWidget,
      );

      expect(find.text('Повторить отправку'), findsNWidgets(2));
      expect(find.text('Удалить'), findsNWidgets(2));
    });

    testWidgets('«Повторить отправку» retries exactly that session', (
      tester,
    ) async {
      await _pumpPage(tester, trips: [
            HistoryTrip(
              sessionId: 'pending-1',
              createdAt: DateTime(2026, 12, 13, 9),
              durationSeconds: 900,
              syncStatus: 'PENDING',
            ),
          ],);

      await tester.ensureVisible(find.text('Повторить отправку'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Повторить отправку'));
      await tester.pumpAndSettle();

      expect(retriedSessions, ['pending-1']);
      expect(deletedSessions, isEmpty);
    });

    testWidgets('«Удалить» deletes exactly that session', (tester) async {
      await _pumpPage(tester, trips: [
            HistoryTrip(
              sessionId: 'failed-1',
              createdAt: DateTime(2026, 12, 12, 8),
              durationSeconds: 600,
              syncStatus: 'FAILED_PERMANENT',
              lastError: 'Сервер отклонил данные (422)',
            ),
          ],);

      await tester.ensureVisible(find.text('Удалить'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();

      expect(deletedSessions, ['failed-1']);
      expect(retriedSessions, isEmpty);
    });

    testWidgets('a server outage still renders the local queue', (
      tester,
    ) async {
      await _pumpPage(tester, serverError: 'История поездок недоступна: нет соединения',
          trips: [
            HistoryTrip(
              sessionId: 'pending-1',
              createdAt: DateTime(2026, 12, 13, 9),
              durationSeconds: 900,
              syncStatus: 'PENDING',
            ),
          ],);

      expect(find.text('Ожидает отправки'), findsWidgets);
      expect(find.text('Ожидают синхронизации: 1'), findsOneWidget);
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

      // The piggy bank only ever sums the rows it can see: an empty list with
      // a dead server is «+0.00 ₽», never the lifetime figure.
      expect(find.text('+98 765 ₽'), findsNothing);
      expect(find.text('+98 765'), findsNothing);
      expect(find.textContaining('412'), findsNothing);
      expect(find.text('+0.00 ₽'), findsOneWidget);
      // A failed progress call says so instead of drawing an empty chart.
      expect(find.text('Не удалось загрузить прогресс'), findsOneWidget);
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
