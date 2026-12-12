import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/presentation/pages/dashboard_page.dart';
import 'package:mobile/presentation/widgets/theme.dart';
import 'package:mobile/domain/models/auth_session.dart';
import 'package:mobile/providers/auth_provider.dart';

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
  group('DashboardPage', () {
    testWidgets('Dashboard renders when authenticated', (WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(_FakeAuthNotifier.new),
          ],
          child: MaterialApp(
            theme: AppTheme.buildTheme(),
            home: const DashboardPage(),
          ),
        ),
      );

      await tester.pump();
      expect(find.text('autoXAK'), findsWidgets);
    });

    testWidgets('Start trip button is visible when authenticated', (WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(_FakeAuthNotifier.new),
          ],
          child: MaterialApp(
            theme: AppTheme.buildTheme(),
            home: const DashboardPage(),
          ),
        ),
      );

      await tester.pump();
      expect(find.text('Начать поездку'), findsOneWidget);
    });

    testWidgets('Vehicle banner shows car id', (WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(_FakeAuthNotifier.new),
          ],
          child: MaterialApp(
            theme: AppTheme.buildTheme(),
            home: const DashboardPage(),
          ),
        ),
      );

      await tester.pump();
      // Car ID from fake auth session
      expect(find.text('test_car'), findsOneWidget);
      expect(find.text('Автомобиль'), findsOneWidget);
    });

    testWidgets('Копилка label is present on savings card',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(_FakeAuthNotifier.new),
          ],
          child: MaterialApp(
            theme: AppTheme.buildTheme(),
            home: const DashboardPage(),
          ),
        ),
      );

      await tester.pump();
      expect(find.text('Копилка'), findsOneWidget);
    });
  });
}
