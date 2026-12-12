import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/presentation/pages/active_trip_page.dart';
import 'package:mobile/presentation/widgets/theme.dart';

void main() {
  group('ActiveTripHudPage', () {
    testWidgets('Page renders without crashing',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.buildTheme(),
            home: const ActiveTripHudPage(),
          ),
        ),
      );

      await tester.pumpAndSettle(const Duration(milliseconds: 500));

      // Verify trip is active
      expect(find.text('Поездка активна'), findsOneWidget);
    });

    testWidgets('Displays live metrics on HUD',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.buildTheme(),
            home: const ActiveTripHudPage(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Verify metric elements exist
      expect(find.text('Расстояние'), findsOneWidget);
      expect(find.text('Удары'), findsOneWidget);
      expect(find.text('Расчетная экономия'), findsOneWidget);
    });

    testWidgets('Shows GPS and Internet status pills',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.buildTheme(),
            home: const ActiveTripHudPage(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Status pills should be present
      expect(find.textContaining('GPS:'), findsOneWidget);
      expect(find.textContaining('Онлайн'), findsOneWidget);
    });

    testWidgets('Has swipe-to-stop rail at bottom',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.buildTheme(),
            home: const ActiveTripHudPage(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Find swipe rail — should contain "Проведите для остановки"
      expect(find.textContaining('для остановки'), findsOneWidget);
    });
  });
}

