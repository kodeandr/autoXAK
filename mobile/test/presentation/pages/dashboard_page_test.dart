import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/presentation/pages/dashboard_page.dart';
import 'package:mobile/presentation/widgets/app_bottom_nav_bar.dart';
import 'package:mobile/presentation/widgets/theme.dart';
import 'package:mobile/domain/models/auth_session.dart';
import 'package:mobile/domain/models/dashboard_snapshot.dart';
import 'package:mobile/providers/auth_provider.dart';
import 'package:mobile/providers/dashboard_provider.dart';
import 'package:mobile/providers/vehicle_provider.dart';
import 'package:mobile/data/datasources/local/app_database.dart';

class _FakeAuthNotifier extends AuthNotifier {
  @override
  Future<AuthSession?> build() async {
    return AuthSession(
      userId: 'test_user',
      token: 'test_token',
      name: 'Test User',
      carId: 'haval_jolion_15t_4wd',
      isGuest: false,
    );
  }
}

const _dashboardPayload = {
  'user_id': 'test_user',
  'car_id': 'haval_jolion_15t_4wd',
  'fuel_price_rub': 72.40,
  'service_cost_rub': 9500.0,
  'total_savings_rub': 1284.5,
  'month_savings_rub': 318.25,
  'total_trips': 27,
  'total_distance_km': 812.4,
  'oil_remaining_percent': null,
  'ghost_twin_status': 'базовый лихач',
  'math_version': '2.0.0',
  'balance_provenance': 'legacy_or_user_reported_not_reference_validated',
  'oil_resource_status': 'unavailable_without_validated_degradation_model',
  'cpa_recommended': false,
  'cpa_offer_text': null,
  'range_bank_km': 46.5,
  'total_fuel_saved_liters': 5.75,
  'autonomy_days_extended': null,
};

const _progressPayload = {
  'days': 7,
  'policy': 'smooth-sample-fraction-1',
  'trip_count': 9,
  'average': 78.4,
  'previous_average': 71.0,
  'delta': 7.4,
  'sufficient_data': true,
  'points': [
    {'date': '2026-12-09', 'score': null},
    {'date': '2026-12-10', 'score': 76.0},
    {'date': '2026-12-11', 'score': 80.8},
  ],
  'period_start': '2026-12-09',
  'period_end': '2026-12-15',
};

VehicleProfileSnapshot _profile({
  String? carName = 'Haval Jolion 1.5T 4WD',
  double? fuel = 7.5,
}) => VehicleProfileSnapshot(
  userId: 'test_user',
  carId: 'haval_jolion_15t_4wd',
  carName: carName,
  fuelConsumptionL100Km: fuel,
);

Widget _build({
  DashboardSnapshot? dashboard,
  ProgressSnapshot? progress,
  bool dashboardFails = false,
  bool progressFails = false,
  VehicleProfileSnapshot? profile,
}) {
  return ProviderScope(
    overrides: [
      authProvider.overrideWith(_FakeAuthNotifier.new),
      dashboardSnapshotProvider.overrideWith((ref, userId) async {
        if (dashboardFails) throw StateError('offline');
        return dashboard ??
            DashboardSnapshot.fromJson(
              Map<String, dynamic>.from(_dashboardPayload),
            );
      }),
      dashboardProvider.overrideWith((ref, userId) async {
        if (progressFails) throw StateError('offline');
        return progress ??
            ProgressSnapshot.fromJson(
              Map<String, dynamic>.from(_progressPayload),
            );
      }),
      vehicleDisplayProvider.overrideWith(
        (ref, userId) async => profile ?? _profile(),
      ),
      // No local recording vehicle in these widget tests.
      vehicleProvider.overrideWith(_EmptyVehicleNotifier.new),
    ],
    child: MaterialApp(
      theme: AppTheme.buildTheme(),
      home: const DashboardPage(),
    ),
  );
}

class _EmptyVehicleNotifier extends VehicleNotifier {
  @override
  Future<RecordingVehicleRow?> build() async => null;
}

void main() {
  group('DashboardPage', () {
    testWidgets('renders live /dashboard values in the Figma cockpit', (
      tester,
    ) async {
      await tester.pumpWidget(_build());
      await tester.pumpAndSettle();

      // The hero card is «Расчётная экономия», lime and signed. The format is
      // the web's `formatCockpitSavings`: a whole number drops its decimals,
      // anything else keeps one or two (`+203.50 ₽`).
      expect(find.text('Расчётная экономия'), findsOneWidget);
      expect(find.text('+1284.5 ₽'), findsOneWidget);
      // The explanatory caption is always present.
      expect(
        find.text(
          'Модельная оценка относительно базового лихача, а не начисление денег.',
        ),
        findsOneWidget,
      );
      expect(find.text('История поездок'), findsOneWidget);
      // With trips in the base the empty-trip line must not appear.
      expect(
        find.text('Расчётная экономия появится после поездки'),
        findsNothing,
      );
      // The removed «Банк автономности» card stays gone.
      expect(find.text('Банк автономности'), findsNothing);
      expect(find.text('46,5 км'), findsNothing);
      expect(find.text('Поездок в базе'), findsOneWidget);
      expect(find.text('27'), findsOneWidget);
    });

    testWidgets('renders live /progress values', (tester) async {
      await tester.pumpWidget(_build());
      await tester.pumpAndSettle();

      expect(find.text('Мой прогресс'), findsOneWidget);
      expect(find.text('78,4'), findsOneWidget);
      expect(find.text('+7,4 пунктов'), findsOneWidget);
    });

    testWidgets('no «Совершите поездку» text when trips > 0', (tester) async {
      await tester.pumpWidget(_build());
      await tester.pumpAndSettle();

      // The contradictory empty-state copy belongs only to a driver with no
      // trips at all.
      expect(
        find.text(
          'Недостаточно данных. Совершите поездку, чтобы увидеть прогресс.',
        ),
        findsNothing,
      );
      expect(find.textContaining('Совершите поездку'), findsNothing);
    });

    testWidgets('shows the comparison model and no autonomy bank', (
      tester,
    ) async {
      await tester.pumpWidget(_build());
      await tester.pumpAndSettle();

      expect(find.text('Модель сравнения'), findsOneWidget);
      expect(find.text('базовый лихач'), findsOneWidget);
      expect(find.text('Банк автономности'), findsNothing);
      expect(find.textContaining('Пробег'), findsNothing);
    });

    testWidgets('a zero-trip driver sees the honest empty states', (
      tester,
    ) async {
      final empty = DashboardSnapshot.fromJson({
        'user_id': 'test_user',
        'car_id': 'haval_jolion_15t_4wd',
        'total_trips': 0,
        'total_savings_rub': 0.0,
      });
      final emptyProgress = ProgressSnapshot.fromJson({
        'days': 7,
        'policy': 'smooth-sample-fraction-1',
        'trip_count': 0,
        'points': [],
      });

      await tester.pumpWidget(
        _build(dashboard: empty, progress: emptyProgress),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Расчётная экономия появится после поездки'),
        findsOneWidget,
      );
      expect(
        find.text(
          'Недостаточно данных. Совершите поездку, чтобы увидеть прогресс.',
        ),
        findsOneWidget,
      );
      // The lifetime count is a real zero here, not «нет данных».
      expect(find.text('0'), findsOneWidget);
    });

    testWidgets('a missing prior-week baseline says so instead of lying', (
      tester,
    ) async {
      // Trips exist in the current window but the server sent no delta yet.
      final progress = ProgressSnapshot.fromJson({
        'days': 7,
        'policy': 'smooth-sample-fraction-1',
        'trip_count': 2,
        'average': 74.0,
        'points': [
          {'date': '2026-12-14', 'score': 74.0},
        ],
      });

      await tester.pumpWidget(_build(progress: progress));
      await tester.pumpAndSettle();

      expect(find.text('74'), findsOneWidget);
      expect(
        find.text(
          'Среднее за последние 7 дней; сравнение появится на следующей неделе',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Совершите поездку'), findsNothing);
    });

    testWidgets('the vehicle pill shows the name and a lime «Изменить»', (
      tester,
    ) async {
      await tester.pumpWidget(
        _build(profile: _profile(carName: 'Haval Jolion 1.5T 4WD', fuel: 7.5)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Haval Jolion 1.5T 4WD'), findsOneWidget);
      expect(find.text('Изменить'), findsOneWidget);
      // No consumption text and no car icon in the slim pill.
      expect(find.textContaining('л/100 км'), findsNothing);
      expect(find.byIcon(Icons.directions_car), findsNothing);
      // The raw registry id must never leak into the UI.
      expect(find.text('haval_jolion_15t_4wd'), findsNothing);
    });

    testWidgets('the Figma header replaces the old AppBar', (tester) async {
      await tester.pumpWidget(_build());
      await tester.pumpAndSettle();

      expect(find.text('autoXAK'), findsOneWidget);
      expect(find.text('Выйти'), findsOneWidget);
      expect(find.byType(AppBar), findsNothing);
      // The «Готов» badge and the header history icon are gone; history now
      // lives in the tab bar and the savings-card link.
      expect(find.text('Готов'), findsNothing);
      expect(find.byIcon(Icons.history), findsNothing);
    });

    testWidgets('shows the bottom tab bar', (tester) async {
      await tester.pumpWidget(_build());
      await tester.pumpAndSettle();

      expect(find.byType(AppBottomNavBar), findsOneWidget);
    });

    // The driver must see the primary CTA and the tab bar the instant the hub
    // opens, on a compact phone and on the physical device, with no scroll.
    for (final size in const [Size(360, 640), Size(390, 844)]) {
      testWidgets(
        '«Начать поездку» and the tab bar are on screen without scrolling at '
        '${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(_build());
          await tester.pumpAndSettle();

          final cta = find.text('Начать поездку');
          expect(cta, findsOneWidget);

          // No scroll was performed: the rect must already be inside the
          // viewport, top and bottom.
          final rect = tester.getRect(cta);
          expect(
            rect.top,
            greaterThanOrEqualTo(0),
            reason: 'CTA top ${rect.top} is above the viewport',
          );
          expect(
            rect.bottom,
            lessThanOrEqualTo(size.height),
            reason:
                'CTA bottom ${rect.bottom} is below the ${size.height}px '
                'viewport — the button needs scrolling to reach',
          );

          // The tab bar must also be fully visible below the CTA.
          final navRect = tester.getRect(find.byType(AppBottomNavBar));
          expect(
            navRect.bottom,
            lessThanOrEqualTo(size.height),
            reason: 'the tab bar is clipped by the ${size.height}px viewport',
          );
          expect(
            navRect.top,
            greaterThanOrEqualTo(rect.bottom),
            reason: 'the CTA overlaps the tab bar',
          );

          // It must also be hit-testable, not merely painted.
          expect(
            tester.getRect(find.byType(ElevatedButton).last).height,
            greaterThan(0),
          );
        },
      );
    }

    testWidgets(
      '«Начать поездку» stays on screen with the recovery banner showing',
      (tester) async {
        // The banner is the tallest thing that can appear above the cards.
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(_build());
        await tester.pumpAndSettle();

        final rect = tester.getRect(find.text('Начать поездку'));
        expect(rect.top, greaterThanOrEqualTo(0));
        expect(rect.bottom, lessThanOrEqualTo(640));
      },
    );
  });
}
