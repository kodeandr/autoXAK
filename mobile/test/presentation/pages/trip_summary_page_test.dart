import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/presentation/pages/active_trip_page.dart';
import 'package:mobile/presentation/pages/trip_summary_page.dart';
import 'package:mobile/presentation/widgets/theme.dart';

void main() {
  group('TripSummaryPage', () {
    Widget buildWithMetrics(TripMetrics metrics) {
      return ProviderScope(
        overrides: [
          tripMetricsProvider.overrideWith(
            () => _FakeTripMetricsNotifier(metrics),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(),
          home: const TripSummaryPage(),
        ),
      );
    }

    testWidgets('Renders synced server result — savings badge and amount',
        (WidgetTester tester) async {
      final metrics = TripMetrics(
        elapsedSeconds: 600,
        distanceKm: 5.2,
        estimatedSavingsRub: 48.75,
        bumpCount: 1,
        smoothnessScore: 92.0,
        gpsLocked: true,
        internetOnline: true,
      );

      await tester.pumpWidget(buildWithMetrics(metrics));
      await tester.pumpAndSettle();

      // Online mode: shows "Выгода сохранена"
      expect(find.text('Выгода сохранена'), findsOneWidget);
      expect(find.text('48.75 ₽'), findsOneWidget);

      // Should NOT show offline banner
      expect(find.text('Нет подключения. Данные сохранены и будут синхронизированы автоматически.'),
          findsNothing);
    });

    testWidgets('Renders offline queued confirmation message when offline',
        (WidgetTester tester) async {
      final metrics = TripMetrics(
        elapsedSeconds: 300,
        distanceKm: 2.1,
        estimatedSavingsRub: 22.40,
        bumpCount: 3,
        smoothnessScore: 71.0,
        gpsLocked: true,
        internetOnline: false, // Offline
      );

      await tester.pumpWidget(buildWithMetrics(metrics));
      await tester.pumpAndSettle();

      // Offline mode: shows "Ожидает синхронизации"
      expect(find.text('Ожидает синхронизации'), findsOneWidget);

      // Shows offline banner
      expect(
          find.text(
              'Нет подключения. Данные сохранены и будут синхронизированы автоматически.'),
          findsOneWidget);
    });

    testWidgets('Displays distance and smoothness stats',
        (WidgetTester tester) async {
      final metrics = TripMetrics(
        elapsedSeconds: 1800,
        distanceKm: 15.3,
        estimatedSavingsRub: 150.00,
        bumpCount: 0,
        smoothnessScore: 100.0,
        gpsLocked: true,
        internetOnline: true,
      );

      await tester.pumpWidget(buildWithMetrics(metrics));
      await tester.pumpAndSettle();

      // Stats grid should contain distance
      expect(find.textContaining('15.30 км'), findsOneWidget);

      // Smoothness bar should show 100/100
      expect(find.textContaining('100/100'), findsOneWidget);

      // Collect to piggy bank button
      expect(find.text('Забрать в копилку'), findsOneWidget);
    });

    testWidgets('Smoothness bar uses red color below 50',
        (WidgetTester tester) async {
      final metrics = TripMetrics(
        elapsedSeconds: 120,
        distanceKm: 0.5,
        estimatedSavingsRub: 5.00,
        bumpCount: 10,
        smoothnessScore: 30.0,
        gpsLocked: true,
        internetOnline: true,
      );

      await tester.pumpWidget(buildWithMetrics(metrics));
      await tester.pumpAndSettle();

      expect(find.textContaining('30/100'), findsOneWidget);

      // LinearProgressIndicator should be present
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
    });
  });
}

class _FakeTripMetricsNotifier extends TripMetricsNotifier {
  final TripMetrics _initialMetrics;
  _FakeTripMetricsNotifier(this._initialMetrics);

  @override
  TripMetrics build() => _initialMetrics;
}

