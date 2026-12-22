import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/data/datasources/local/app_database.dart';
import 'package:mobile/domain/models/auth_session.dart';
import 'package:mobile/domain/models/dashboard_snapshot.dart';
import 'package:mobile/domain/models/vehicle_catalog.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile/presentation/pages/garage_page.dart';
import 'package:mobile/presentation/widgets/app_bottom_nav_bar.dart';
import 'package:mobile/presentation/widgets/theme.dart';
import 'package:mobile/providers/auth_provider.dart';
import 'package:mobile/providers/vehicle_provider.dart';

class _FakeAuthNotifier extends AuthNotifier {
  @override
  Future<void> updateActiveCarId(String carId) async {
    final session = state.asData?.value;
    if (session != null) {
      state = AsyncValue.data(session.copyWith(carId: carId));
    }
  }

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

/// Two makes, two models, three trims — enough to prove the cascade resets.
const _catalogJson = {
  'catalog': [
    {
      'id': 'trim_jolion_15t_4wd',
      'make_id': 'make_haval',
      'model_id': 'model_jolion',
      'make': 'Haval',
      'model': 'Jolion',
      'body_type': 'crossover',
      'trim': '1.5T 4WD',
      'badge_name': '1.5T 4WD',
      'full_name': 'Haval Jolion 1.5T 4WD',
      'base_city_fuel_rate_l100km': 8.5,
      'curb_weight_kg': 1610.0,
      'engine_displacement_l': 1.5,
      'drivetrain_type': 'AWD',
      'transmission_type': 'DCT',
    },
    {
      'id': 'trim_jolion_15t_2wd',
      'make_id': 'make_haval',
      'model_id': 'model_jolion',
      'make': 'Haval',
      'model': 'Jolion',
      'body_type': 'crossover',
      'trim': '1.5T 2WD',
      'badge_name': '1.5T 2WD',
      'full_name': 'Haval Jolion 1.5T 2WD',
      'base_city_fuel_rate_l100km': 7.9,
      'curb_weight_kg': 1545.0,
      'engine_displacement_l': 1.5,
      'drivetrain_type': 'FWD',
      'transmission_type': 'DCT',
    },
    {
      'id': 'trim_camry_25',
      'make_id': 'make_toyota',
      'model_id': 'model_camry',
      'make': 'Toyota',
      'model': 'Camry',
      'body_type': 'sedan',
      'trim': '2.5 AT',
      'badge_name': '2.5 AT',
      'full_name': 'Toyota Camry 2.5 AT',
      'base_city_fuel_rate_l100km': 9.2,
      'curb_weight_kg': 1615.0,
      'engine_displacement_l': 2.5,
      'drivetrain_type': 'FWD',
      'transmission_type': 'AT',
    },
  ],
  'total': 3,
};

/// In-memory stand-in: widget tests must not open SQLite, whose internal
/// timers collide with the widget-test fake clock. Persistence itself is
/// covered separately by the repository unit test.
class _FakeVehicleRepository extends VehicleRepository {
  final List<ManualVehicleInput> manualSaves = [];
  final List<RegistryVehicleSelection> registrySaves = [];
  final bool failServer;
  RecordingVehicleRow? row;

  _FakeVehicleRepository({this.failServer = false})
    : super(
        AppDatabase(customDbPath: ':memory:'),
        profileApi: null,
        recordingsApi: null,
      );

  @override
  Future<RecordingVehicleRow?> getVehicle(String userId) async => row;

  @override
  Future<RecordingVehicleRow> saveManualVehicle(
    String userId,
    ManualVehicleInput input,
  ) async {
    manualSaves.add(input);
    return _persist(userId, 'custom_abc123', input.name);
  }

  @override
  Future<RecordingVehicleRow> saveRegistryVehicle(
    String userId,
    RegistryVehicleSelection selection,
  ) async {
    registrySaves.add(selection);
    return _persist(userId, selection.trimId, selection.fullName);
  }

  Future<RecordingVehicleRow> _persist(
    String userId,
    String carId,
    String displayName,
  ) async {
    if (failServer) {
      throw const VehicleSaveException(
        'Автомобиль сохранён на устройстве, но сервер недоступен. '
        'Данные отправятся позже.',
      );
    }
    return row = RecordingVehicleRow(
      userId: userId,
      vehicleId: carId,
      displayName: displayName,
      createdAt: 1,
      updatedAt: 1,
    );
  }
}

/// Records pops so the tests can prove navigation happens only after saving.
class _PopObserver extends NavigatorObserver {
  int pops = 0;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pops++;
    super.didPop(route, previousRoute);
  }
}

void main() {
  late _FakeVehicleRepository repository;
  late _PopObserver observer;

  setUp(() {
    repository = _FakeVehicleRepository();
    observer = _PopObserver();
  });

  late GoRouter router;

  /// The router starts on a placeholder route so `/garage` sits on the stack
  /// and can actually be popped — the initial route cannot.
  Widget build({Object? catalogError, VehicleRepository? repo}) {
    router = GoRouter(
      initialLocation: '/',
      observers: [observer],
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const Scaffold(body: Text('dashboard')),
        ),
        GoRoute(
          path: '/garage',
          builder: (context, state) => const GaragePage(),
        ),
      ],
    );
    return ProviderScope(
      overrides: [
        authProvider.overrideWith(_FakeAuthNotifier.new),
        vehicleRepositoryProvider.overrideWith(
          (ref) async => repo ?? repository,
        ),
        vehicleCatalogProvider.overrideWith((ref) async {
          if (catalogError != null) throw catalogError;
          return VehicleCatalog.fromJson(
            Map<String, dynamic>.from(_catalogJson),
          );
        }),
        vehicleDisplayProvider.overrideWith(
          (ref, userId) async => const VehicleProfileSnapshot(
            userId: 'test_user',
            carId: 'trim_jolion_15t_4wd',
            carName: 'Haval Jolion 1.5T 4WD',
            fuelConsumptionL100Km: 7.5,
          ),
        ),
      ],
      child: MaterialApp.router(
        theme: AppTheme.buildTheme(),
        routerConfig: router,
      ),
    );
  }

  /// Pump the app then open the garage the way the dashboard does.
  Future<void> openGarage(
    WidgetTester tester, {
    Object? catalogError,
    VehicleRepository? repo,
  }) async {
    await tester.pumpWidget(build(catalogError: catalogError, repo: repo));
    await tester.pumpAndSettle();
    router.push('/garage');
    await tester.pumpAndSettle();
  }

  /// The garage now opens on the overview screen (Figma step 1). The form
  /// lives behind «Изменить автомобиль» (step 2).
  Future<void> openEdit(
    WidgetTester tester, {
    Object? catalogError,
    VehicleRepository? repo,
  }) async {
    await openGarage(tester, catalogError: catalogError, repo: repo);
    await tester.tap(find.text('Изменить автомобиль'));
    await tester.pumpAndSettle();
  }

  Future<void> tapSave(WidgetTester tester) async {
    final saveButton = find.text('Сохранить');
    await tester.ensureVisible(saveButton);
    await tester.pump();
    await tester.tap(saveButton);
    await tester.pump();
    // Let the save futures resolve and the route transition finish.
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
  }

  testWidgets('opens on the overview with the current car and no form', (
    tester,
  ) async {
    await openGarage(tester);

    expect(find.text('Гараж'), findsOneWidget);
    expect(find.text('Текущий автомобиль'), findsOneWidget);
    expect(find.text('Haval Jolion 1.5T 4WD'), findsOneWidget);
    expect(find.text('Изменить автомобиль'), findsOneWidget);
    // The overview shows the tab bar; the form is not on screen yet.
    expect(find.byType(AppBottomNavBar), findsOneWidget);
    expect(find.text('Из реестра'), findsNothing);
    expect(find.text('Сохранить'), findsNothing);
  });

  testWidgets('«Изменить автомобиль» switches to the edit screen', (
    tester,
  ) async {
    await openGarage(tester);

    await tester.tap(find.text('Изменить автомобиль'));
    await tester.pumpAndSettle();

    expect(find.text('Изменить автомобиль'), findsOneWidget);
    expect(find.text('Назад'), findsOneWidget);
    expect(find.text('Из реестра'), findsOneWidget);
    expect(find.text('Вручную'), findsOneWidget);
    expect(find.text('Сохранить'), findsOneWidget);
    // The tab bar is hidden while editing a vehicle.
    expect(find.byType(AppBottomNavBar), findsNothing);
  });

  testWidgets('saving from the tab-bar entry returns to the overview', (
    tester,
  ) async {
    // The bottom tab bar opens the garage with `context.go('/garage')`, so
    // `/garage` is the *only* route on the stack. A `context.pop()` after
    // saving would throw there; the overview must come back from state alone.
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();
    router.go('/garage');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Изменить автомобиль'));
    await tester.pumpAndSettle();
    await tapSave(tester);

    expect(find.text('Текущий автомобиль'), findsOneWidget);
    expect(find.byType(AppBottomNavBar), findsOneWidget);
    expect(find.text('Из реестра'), findsNothing);
    // No navigation happened — the overview came back from `setState`.
    expect(observer.pops, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('«Назад» returns to the overview', (tester) async {
    await openEdit(tester);

    await tester.tap(find.text('Назад'));
    await tester.pumpAndSettle();

    expect(find.text('Текущий автомобиль'), findsOneWidget);
    expect(find.byType(AppBottomNavBar), findsOneWidget);
    expect(find.text('Из реестра'), findsNothing);
  });

  testWidgets('loads the live catalog from the API', (tester) async {
    await openEdit(tester);

    expect(find.text('Из реестра'), findsOneWidget);
    expect(find.text('Марка'), findsOneWidget);
    // Make, model and trim default to the first registry entry.
    expect(find.text('Haval'), findsOneWidget);
    expect(find.text('Jolion'), findsOneWidget);
    expect(find.text('1.5T 4WD'), findsOneWidget);
    // The passport rate is offered as a hint, not hardcoded into the field.
    expect(find.text('Из паспорта: 8,5'), findsOneWidget);
  });

  testWidgets('changing make resets model and trim to new registry entries', (
    tester,
  ) async {
    await openEdit(tester);

    await tester.tap(find.text('Haval'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Toyota').last);
    await tester.pumpAndSettle();

    expect(find.text('Camry'), findsOneWidget);
    expect(find.text('2.5 AT'), findsOneWidget);
    expect(find.text('Jolion'), findsNothing);
    expect(find.text('1.5T 4WD'), findsNothing);
  });

  testWidgets('changing model resets the trim to that model', (tester) async {
    await openEdit(tester);

    await tester.tap(find.text('1.5T 4WD'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1.5T 2WD').last);
    await tester.pumpAndSettle();

    expect(find.text('1.5T 2WD'), findsOneWidget);
    expect(find.text('1.5T 4WD'), findsNothing);
  });

  testWidgets('shows an error and a retry when the catalog fails', (
    tester,
  ) async {
    await openEdit(tester, catalogError: StateError('offline'));

    expect(find.textContaining('Каталог сейчас недоступен'), findsOneWidget);
    expect(find.text('Повторить'), findsOneWidget);
  });

  testWidgets('manual tab submits the CustomVehicleInput payload', (
    tester,
  ) async {
    await openEdit(tester);

    await tester.tap(find.text('Вручную'));
    await tester.pumpAndSettle();

    final nameField = find.widgetWithText(TextField, '1–12 символов');
    final fuelField = find.widgetWithText(TextField, 'Из паспорта автомобиля');
    await tester.ensureVisible(nameField);
    await tester.enterText(nameField, 'Моя ласточка');
    await tester.ensureVisible(fuelField);
    await tester.enterText(fuelField, '9.4');
    await tester.pumpAndSettle();

    await tapSave(tester);

    expect(repository.manualSaves, hasLength(1));
    final saved = repository.manualSaves.single;
    final payload = saved.toSynthesizePayload();
    // Exactly the keys `CustomVehicleInput` declares — no timestamps, no extras.
    expect(payload.keys.toSet(), {
      'custom_name',
      'body_type',
      'transmission',
      'drivetrain',
      'fuel_type',
      'curb_weight_kg',
      'engine_displacement_l',
      'is_turbo',
    });
    expect(saved.name, 'Моя ласточка');
    expect(saved.bodyType, 'crossover');
    expect(saved.massKg, 1600.0);
    expect(saved.displacementL, 1.5);
    expect(saved.fuelConsumptionL100Km, 9.4);
  });

  testWidgets('registry save posts the real catalog trim id', (tester) async {
    await openEdit(tester);

    final fuelField = find.widgetWithText(TextField, 'Из паспорта: 8,5');
    await tester.ensureVisible(fuelField);
    await tester.enterText(fuelField, '8.4');
    await tester.pumpAndSettle();

    await tapSave(tester);

    expect(repository.registrySaves, hasLength(1));
    final saved = repository.registrySaves.single;
    // The edit screen only leaves for the overview after persistence.
    expect(find.text('Текущий автомобиль'), findsOneWidget);
    expect(observer.pops, 0);
    expect(saved.trimId, 'trim_jolion_15t_4wd');
    expect(saved.fullName, 'Haval Jolion 1.5T 4WD');
    expect(saved.fuelConsumptionL100Km, 8.4);
    expect(saved.massKg, 1610.0);
    expect(saved.displacementL, 1.5);
  });

  testWidgets('diesel and an automatic box survive selection and the save', (
    tester,
  ) async {
    await openEdit(tester);
    await tester.tap(find.text('Вручную'));
    await tester.pumpAndSettle();

    final nameField = find.widgetWithText(TextField, '1–12 символов');
    await tester.ensureVisible(nameField);
    await tester.enterText(nameField, 'Дизель');
    await tester.pumpAndSettle();

    // Fuel: gasoline is the default, so picking diesel is the real test.
    final fuelDropdown = find.text('Бензин');
    await tester.ensureVisible(fuelDropdown);
    await tester.tap(fuelDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Дизель').last);
    await tester.pumpAndSettle();

    final transmissionDropdown = find.text('Роботизированная');
    await tester.ensureVisible(transmissionDropdown);
    await tester.tap(transmissionDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Механическая').last);
    await tester.pumpAndSettle();

    // A localized label in `value` fails `options.contains` and snaps the
    // control back to the first entry. The control's own value is the exact
    // thing that regressed, so assert on it rather than on painted text.
    final values = tester
        .widgetList<DropdownButton<String>>(
          find.byType(DropdownButton<String>),
        )
        .map((dropdown) => dropdown.value)
        .toList();
    expect(values, contains('diesel'));
    expect(values, contains('MT'));
    expect(values, isNot(contains('gasoline')));
    expect(values, isNot(contains('DCT')));

    final fuelField = find.widgetWithText(TextField, 'Из паспорта автомобиля');
    await tester.ensureVisible(fuelField);
    await tester.enterText(fuelField, '8.7');
    await tester.pumpAndSettle();

    await tapSave(tester);

    expect(repository.manualSaves, hasLength(1));
    final saved = repository.manualSaves.single;
    // The wire codes, never the Russian labels.
    expect(saved.fuelType, 'diesel');
    expect(saved.transmission, 'MT');
    expect(saved.toSynthesizePayload()['fuel_type'], 'diesel');
    expect(saved.toSynthesizePayload()['transmission'], 'MT');
  });

  testWidgets('a decimal comma parses on the registry tab', (tester) async {
    await openEdit(tester);

    // A Russian keyboard types «8,7», which `double.tryParse` rejects.
    final registryFuel = find.widgetWithText(TextField, 'Из паспорта: 8,5');
    await tester.ensureVisible(registryFuel);
    await tester.enterText(registryFuel, '8,7');
    await tester.pumpAndSettle();
    await tapSave(tester);

    expect(repository.registrySaves, hasLength(1));
    expect(repository.registrySaves.single.fuelConsumptionL100Km, 8.7);
    expect(find.text('Текущий автомобиль'), findsOneWidget);
  });

  testWidgets('a decimal comma parses on the manual tab too', (tester) async {
    await openEdit(tester);
    await tester.tap(find.text('Вручную'));
    await tester.pumpAndSettle();

    final nameField = find.widgetWithText(TextField, '1–12 символов');
    await tester.ensureVisible(nameField);
    await tester.enterText(nameField, 'Комма');
    final fuelField = find.widgetWithText(TextField, 'Из паспорта автомобиля');
    await tester.ensureVisible(fuelField);
    await tester.enterText(fuelField, '7,9');
    await tester.pumpAndSettle();

    await tapSave(tester);

    expect(repository.manualSaves, hasLength(1));
    expect(repository.manualSaves.single.fuelConsumptionL100Km, 7.9);
  });

  testWidgets('invalid registry input is an error, not a passport fallback', (
    tester,
  ) async {
    await openEdit(tester);

    final registryFuel = find.widgetWithText(TextField, 'Из паспорта: 8,5');
    await tester.ensureVisible(registryFuel);
    await tester.enterText(registryFuel, '999');
    await tester.pumpAndSettle();
    await tapSave(tester);

    // Nothing was saved and the user is told why — no silent 8,5 swap.
    expect(repository.registrySaves, isEmpty);
    expect(observer.pops, 0);
    expect(
      find.textContaining('Расход: укажите число от 0 до 100'),
      findsOneWidget,
    );
  });

  testWidgets('an empty registry field still uses the passport rate', (
    tester,
  ) async {
    await openEdit(tester);
    await tapSave(tester);

    expect(repository.registrySaves, hasLength(1));
    expect(repository.registrySaves.single.fuelConsumptionL100Km, 8.5);
  });

  testWidgets('partial failure keeps the page open with a Russian error', (
    tester,
  ) async {
    await openEdit(tester, repo: _FakeVehicleRepository(failServer: true));

    final fuelField = find.widgetWithText(TextField, 'Из паспорта: 8,5');
    await tester.ensureVisible(fuelField);
    await tester.enterText(fuelField, '8.5');
    await tester.pumpAndSettle();

    await tapSave(tester);

    expect(
      find.textContaining('Автомобиль сохранён на устройстве'),
      findsOneWidget,
    );
    // A failed save keeps the edit screen open so the user can retry.
    expect(find.text('Сохранить'), findsOneWidget);
  });
}
