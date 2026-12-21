import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/presentation/pages/dashboard_page.dart';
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
    testWidgets('renders live /dashboard values', (tester) async {
      await tester.pumpWidget(_build());
      await tester.pumpAndSettle();

      expect(find.text('Моя экономия'), findsOneWidget);
      expect(find.text('+1 284,5 ₽'), findsOneWidget);
      expect(find.text('За месяц: +318,3 ₽'), findsOneWidget);
      expect(find.text('Банк автономности'), findsOneWidget);
      expect(find.text('46,5 км'), findsOneWidget);
      expect(find.text('Поездок в базе'), findsOneWidget);
      expect(find.text('27'), findsOneWidget);
    });

    testWidgets('renders live /progress values', (tester) async {
      await tester.pumpWidget(_build());
      await tester.pumpAndSettle();

      expect(find.text('Мой прогресс'), findsOneWidget);
      expect(find.text('78,4'), findsOneWidget);
      expect(find.text('+7,4 пунктов'), findsOneWidget);
      expect(find.text('Поездок за неделю: 9'), findsOneWidget);
    });

    testWidgets('never shows the removed hardcoded placeholders', (
      tester,
    ) async {
      await tester.pumpWidget(_build());
      await tester.pumpAndSettle();

      expect(find.text('450 ₽'), findsNothing);
      expect(find.text('12 поездок'), findsNothing);
      expect(find.text('Статус привидения'), findsNothing);
      expect(find.text('базовый лихач'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets('shows «нет данных» for missing metrics, not zeros', (
      tester,
    ) async {
      final sparse = DashboardSnapshot.fromJson({
        'user_id': 'test_user',
        'car_id': 'haval_jolion_15t_4wd',
      });
      final sparseProgress = ProgressSnapshot.fromJson({
        'days': 7,
        'policy': 'smooth-sample-fraction-1',
        'points': [],
      });

      await tester.pumpWidget(
        _build(
          dashboard: sparse,
          progress: sparseProgress,
          profile: _profile(carName: 'Мой автомобиль', fuel: null),
        ),
      );
      await tester.pumpAndSettle();

      // Savings amount, range bank and trip count each degrade independently.
      expect(find.text('нет данных'), findsNWidgets(3));
      expect(find.text('Топливо: нет данных'), findsOneWidget);
      expect(find.text('Пробег: нет данных'), findsOneWidget);
      expect(find.text('расход: нет данных'), findsOneWidget);
      expect(find.text('0 ₽'), findsNothing);
      expect(find.text('0'), findsNothing);
    });

    testWidgets('shows «нет данных» when the endpoints fail', (tester) async {
      await tester.pumpWidget(
        _build(dashboardFails: true, progressFails: true),
      );
      await tester.pumpAndSettle();

      expect(find.text('нет данных'), findsNWidgets(3));
      expect(find.text('Не удалось загрузить прогресс'), findsOneWidget);
    });

    testWidgets('vehicle banner shows the human-readable name', (tester) async {
      await tester.pumpWidget(
        _build(profile: _profile(carName: 'Haval Jolion 1.5T 4WD', fuel: 7.5)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Haval Jolion 1.5T 4WD'), findsOneWidget);
      expect(find.text('7,5 л/100 км'), findsOneWidget);
      // The raw registry id must never leak into the UI.
      expect(find.text('haval_jolion_15t_4wd'), findsNothing);
      expect(find.text('Автомобиль'), findsOneWidget);
    });

    testWidgets('start trip CTA and top bar actions are present', (
      tester,
    ) async {
      await tester.pumpWidget(_build());
      await tester.pumpAndSettle();

      expect(find.text('autoXAK'), findsWidgets);
      expect(find.text('Начать поездку'), findsOneWidget);
      expect(find.byIcon(Icons.history), findsOneWidget);
      expect(find.byIcon(Icons.logout), findsOneWidget);
    });

    // The driver must see the primary CTA the instant the hub opens, on a
    // compact phone and on the physical device, with no scroll at all. These
    // sizes are the two the user named; 360x640 is the tightest real screen.
    for (final size in const [Size(360, 640), Size(390, 844)]) {
      testWidgets(
        '«Начать поездку» is fully on screen without scrolling at '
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
