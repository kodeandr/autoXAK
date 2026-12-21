import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/presentation/pages/auth_page.dart';
import 'package:mobile/presentation/widgets/privacy_policy_link.dart';
import 'package:mobile/presentation/widgets/theme.dart';
import 'package:mobile/domain/models/auth_session.dart';
import 'package:mobile/providers/auth_provider.dart';

final _guestGate = Completer<void>();

class _SlowAuth extends AuthNotifier {
  @override
  Future<AuthSession?> build() async => null;
  @override
  Future<void> continueAsGuest() => _guestGate.future;
}

void main() {
  group('AuthPage', () {
    testWidgets('guest flight blocks navigation and mode switches', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [authProvider.overrideWith(_SlowAuth.new)],
          child: MaterialApp(
            theme: AppTheme.buildTheme(),
            home: const AuthPage(),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Продолжить как гость'));
      await tester.pump();
      expect(tester.widget<PopScope>(find.byType(PopScope)).canPop, isFalse);
      expect(
        tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed,
        isNull,
      );
      for (final button in tester.widgetList<OutlinedButton>(
        find.byType(OutlinedButton),
      )) {
        expect(button.onPressed, isNull);
      }
      _guestGate.complete();
      await tester.pump();
    });
    testWidgets('Welcome screen shows three buttons', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.buildTheme(),
            home: const AuthPage(),
          ),
        ),
      );

      // Copy matches static/login.html exactly: lime guest CTA, a dark «Войти»
      // button, and a lime text link to register.
      expect(find.text('Продолжить как гость'), findsOneWidget);
      expect(find.text('Войти'), findsOneWidget);
      expect(find.text('Зарегистрироваться'), findsOneWidget);
    });

    testWidgets('Login screen shows login form', (WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.buildTheme(),
            home: const AuthPage(),
          ),
        ),
      );

      // Tap login button
      await tester.tap(find.byType(OutlinedButton).first);
      await tester.pumpAndSettle();

      expect(find.byType(TextFormField), findsWidgets);
      expect(find.text('Логин'), findsOneWidget);
      expect(find.text('Пароль'), findsOneWidget);
    });

    testWidgets('Login form validates input', (WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.buildTheme(),
            home: const AuthPage(),
          ),
        ),
      );

      // Go to login by tapping first OutlinedButton
      await tester.tap(find.byType(OutlinedButton).first);
      await tester.pumpAndSettle();

      // Find submit button and tap it with empty fields
      final submitButton = find.byType(ElevatedButton);
      expect(submitButton, findsWidgets);
      await tester.tap(submitButton.first);
      await tester.pumpAndSettle();

      // Error message should appear
      expect(
        find.byWidgetPredicate(
          (w) => w is Text && w.data?.contains('символ') == true,
        ),
        findsAny,
      );
    });

    testWidgets('152-ФЗ privacy link is reachable before login', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.buildTheme(),
            home: const AuthPage(),
          ),
        ),
      );

      // Welcome screen: the policy is reachable before any registration.
      expect(find.byType(PrivacyPolicyLink), findsOneWidget);
      expect(find.text('Политика обработки ПДн'), findsOneWidget);
      expect(kPrivacyPolicyUrl, 'https://autoxak.ru/privacy');

      // Login form keeps it reachable next to the submit button.
      await tester.tap(find.byType(OutlinedButton).first);
      await tester.pumpAndSettle();
      expect(find.byType(PrivacyPolicyLink), findsOneWidget);
    });
  });
}
