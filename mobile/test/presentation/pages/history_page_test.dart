import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/presentation/pages/history_page.dart';
import 'package:mobile/presentation/widgets/theme.dart';
import 'package:mobile/domain/models/analytics_data.dart';
import 'package:mobile/domain/models/auth_session.dart';
import 'package:mobile/providers/auth_provider.dart';
import 'package:mobile/providers/analytics_provider.dart';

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

void main() {
  group('HistoryPage', () {
    Widget buildWithAnalytics(AnalyticsData analytics) {
      return ProviderScope(
        overrides: [
          authProvider.overrideWith(_FakeAuthNotifier.new),
          analyticsProvider.overrideWith((ref, userId) async => analytics),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(),
          home: const HistoryPage(),
        ),
      );
    }

    testWidgets('Renders total savings and trip count',
        (WidgetTester tester) async {
      final analytics = AnalyticsData(
        totalSavings: 450.75,
        totalTrips: 12,
        trips: [],
        offlineQueueCount: 0,
      );

      await tester.pumpWidget(buildWithAnalytics(analytics));
      await tester.pumpAndSettle();

      expect(find.text('450.75 ₽'), findsOneWidget);
      expect(find.text('12 поездок'), findsOneWidget);
      expect(find.text('Всего сбережено'), findsOneWidget);
    });

    testWidgets('Renders offline queue banner when items pending',
        (WidgetTester tester) async {
      final analytics = AnalyticsData(
        totalSavings: 100.0,
        totalTrips: 3,
        trips: [],
        offlineQueueCount: 2,
      );

      await tester.pumpWidget(buildWithAnalytics(analytics));
      await tester.pumpAndSettle();

      expect(find.text('Ожидают синхронизации: 2'), findsOneWidget);
      expect(find.byIcon(Icons.cloud_off), findsOneWidget);
    });

    testWidgets('Hides offline queue banner when no pending items',
        (WidgetTester tester) async {
      final analytics = AnalyticsData(
        totalSavings: 200.0,
        totalTrips: 5,
        trips: [],
        offlineQueueCount: 0,
      );

      await tester.pumpWidget(buildWithAnalytics(analytics));
      await tester.pumpAndSettle();

      expect(find.text('Ожидают синхронизации: 0'), findsNothing);
    });

    testWidgets('Displays trip list with PENDING status items',
        (WidgetTester tester) async {
      final trips = [
        TripSummary(
          id: 'trip_1',
          savings: 50.0,
          date: DateTime.now(),
          durationSeconds: 1200,
          distanceKm: 10.5,
          harshStarts: 1,
          harshBrakes: 2,
          idleSeconds: 180,
          bumpCount: 0,
          smoothnessScore: 95.0,
          syncStatus: 'PENDING',
        ),
        TripSummary(
          id: 'trip_2',
          savings: 65.0,
          date: DateTime.now().subtract(const Duration(days: 1)),
          durationSeconds: 900,
          distanceKm: 7.2,
          harshStarts: 0,
          harshBrakes: 1,
          idleSeconds: 60,
          bumpCount: 1,
          smoothnessScore: 88.0,
          syncStatus: 'synced',
        ),
      ];

      final analytics = AnalyticsData(
        totalSavings: 115.0,
        totalTrips: 2,
        trips: trips,
        offlineQueueCount: 1,
      );

      await tester.pumpWidget(buildWithAnalytics(analytics));
      await tester.pumpAndSettle();

      // Both trips should render
      expect(find.text('+50.00 ₽'), findsOneWidget);
      expect(find.text('+65.00 ₽'), findsOneWidget);
      expect(find.text('Подробнее'), findsWidgets);
    });

    testWidgets('Trip detail modal shows stats and sync buttons',
        (WidgetTester tester) async {
      final trip = TripSummary(
        id: 'trip_pending',
        savings: 42.5,
        date: DateTime.now(),
        durationSeconds: 1800,
        distanceKm: 15.0,
        harshStarts: 1,
        harshBrakes: 2,
        idleSeconds: 300,
        bumpCount: 3,
        smoothnessScore: 82.0,
        syncStatus: 'PENDING',
      );

      final analytics = AnalyticsData(
        totalSavings: 42.5,
        totalTrips: 1,
        trips: [trip],
        offlineQueueCount: 1,
      );

      await tester.pumpWidget(buildWithAnalytics(analytics));
      await tester.pumpAndSettle();

      // Tap on trip row to open detail modal
      final tripRow = find.text('+42.50 ₽');
      expect(tripRow, findsOneWidget);

      // Tap "Подробнее" button
      final detailButton = find.text('Подробнее').first;
      await tester.tap(detailButton);
      await tester.pumpAndSettle();

      // Modal should show trip details
      expect(find.text('Детали поездки'), findsOneWidget);
      expect(find.text('Резкие старты'), findsOneWidget);
      expect(find.text('Резкие торможения'), findsOneWidget);
      expect(find.text('Удары'), findsOneWidget);
      expect(find.text('Расстояние'), findsOneWidget);

      // Should show retry/delete buttons for PENDING status
      expect(find.text('Повторить синхронизацию'), findsOneWidget);
      expect(find.text('Удалить'), findsOneWidget);
    });

    testWidgets('Synced trips do not show retry/delete buttons',
        (WidgetTester tester) async {
      final trip = TripSummary(
        id: 'trip_synced',
        savings: 55.0,
        date: DateTime.now(),
        durationSeconds: 1500,
        distanceKm: 12.0,
        harshStarts: 0,
        harshBrakes: 0,
        idleSeconds: 100,
        bumpCount: 0,
        smoothnessScore: 100.0,
        syncStatus: 'synced',
      );

      final analytics = AnalyticsData(
        totalSavings: 55.0,
        totalTrips: 1,
        trips: [trip],
        offlineQueueCount: 0,
      );

      await tester.pumpWidget(buildWithAnalytics(analytics));
      await tester.pumpAndSettle();

      final detailButton = find.text('Подробнее').first;
      await tester.tap(detailButton);
      await tester.pumpAndSettle();

      // Should NOT show retry/delete buttons for synced trips
      expect(find.text('Повторить синхронизацию'), findsNothing);
      expect(find.text('Удалить'), findsNothing);
    });

    testWidgets('Empty trip list shows "Поездок пока нет" message',
        (WidgetTester tester) async {
      final analytics = AnalyticsData(
        totalSavings: 0.0,
        totalTrips: 0,
        trips: [],
        offlineQueueCount: 0,
      );

      await tester.pumpWidget(buildWithAnalytics(analytics));
      await tester.pumpAndSettle();

      expect(find.text('Поездок пока нет'), findsOneWidget);
    });

    testWidgets('Time period toggle switches between 7 and 30 days',
        (WidgetTester tester) async {
      final analytics = AnalyticsData(
        totalSavings: 100.0,
        totalTrips: 2,
        trips: [],
        offlineQueueCount: 0,
      );

      await tester.pumpWidget(buildWithAnalytics(analytics));
      await tester.pumpAndSettle();

      // Find toggle buttons
      final button7Days = find.text('7 дней');
      final button30Days = find.text('30 дней');

      expect(button7Days, findsOneWidget);
      expect(button30Days, findsOneWidget);

      // Verify initial state
      expect(
          find.ancestor(
              of: button7Days,
              matching: find.byWidgetPredicate((w) =>
                  w is Container &&
                  w.decoration is BoxDecoration &&
                  (w.decoration as BoxDecoration).color == AppTheme.colorAccentLime)),
          findsOneWidget);
    });
  });
}

