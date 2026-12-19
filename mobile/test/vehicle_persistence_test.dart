/// Vehicle save pipeline: `/synthesize` → `/profile` → `PUT /api/v2/vehicle`
/// → local `recording_vehicles`.
///
/// The v2 body is asserted against `app.schemas.recordings.VehicleProfile`,
/// which forbids extra fields — so `display_name` and
/// `fuel_consumption_l_100km` must never appear on the wire.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/data/datasources/local/app_database.dart';
import 'package:mobile/data/datasources/remote/profile_api.dart';
import 'package:mobile/data/datasources/remote/recordings_api.dart';
import 'package:mobile/providers/vehicle_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Keys allowed by `VehicleProfile` (app/schemas/recordings.py:15).
const _wireKeys = {
  'vehicle_id',
  'make',
  'model',
  'year',
  'transmission',
  'fuel_type',
  'mass_kg',
  'displacement_l',
  'turbo',
};

class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(int status, Map<String, dynamic> body) {
  return ResponseBody.fromString(
    jsonEncode(body),
    status,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory tempDir;
  late AppDatabase database;
  late _RecordingAdapter adapter;
  late VehicleRepository repository;

  /// Per-path failure switch, so a test can fail exactly one step.
  final failures = <String>{};

  setUp(() async {
    failures.clear();
    tempDir = await Directory.systemTemp.createTemp('vehicle_save_test_');
    database = AppDatabase(customDbPath: '${tempDir.path}/save.db');
    await database.db;

    adapter = _RecordingAdapter((options) async {
      final path = options.path;
      if (failures.any(path.contains)) {
        return _jsonBody(503, {'detail': 'unavailable'});
      }
      if (path.endsWith('/api/v1/vehicles/synthesize')) {
        return _jsonBody(200, {
          'car_id': 'custom_abc123',
          'car_name': 'Моя ласточка',
        });
      }
      if (path.endsWith('/api/v1/vehicles/catalog')) {
        return _jsonBody(200, {'catalog': [], 'total': 0});
      }
      if (path.endsWith('/profile')) {
        return _jsonBody(200, {'status': 'CONFIG_SAVED'});
      }
      if (path.endsWith('/api/v2/vehicle')) {
        return _jsonBody(200, {'vehicle': options.data});
      }
      return _jsonBody(404, {'detail': 'not found'});
    });

    final dio = Dio(BaseOptions(baseUrl: 'http://localhost:8000'))
      ..httpClientAdapter = adapter;
    repository = VehicleRepository(
      database,
      profileApi: ProfileApi(dio),
      recordingsApi: RecordingsApiV2(dio),
    );
  });

  tearDown(() async {
    await database.close();
    await tempDir.delete(recursive: true);
  });

  RequestOptions requestFor(String fragment) =>
      adapter.requests.singleWhere((r) => r.path.contains(fragment));

  test('manual save synthesizes then persists everywhere', () async {
    final row = await repository.saveManualVehicle(
      'user_1',
      const ManualVehicleInput(
        name: 'Ласточка',
        bodyType: 'crossover',
        transmission: 'DCT',
        drivetrain: 'AWD',
        massKg: 1600,
        displacementL: 1.5,
        fuelType: 'gasoline',
        fuelConsumptionL100Km: 9.4,
      ),
    );

    // 1) synthesize first — it is the only source of a custom car_id.
    final synthesize = requestFor('/synthesize');
    final payload = synthesize.data as Map<String, dynamic>;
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
    expect(payload['custom_name'], 'Ласточка');
    expect(payload['curb_weight_kg'], 1600);
    expect(payload['engine_displacement_l'], 1.5);

    // 2) v1 profile carries the name and the declared consumption.
    final profile = requestFor('/profile').data as Map<String, dynamic>;
    expect(profile['car_id'], 'custom_abc123');
    expect(profile['car_name'], 'Ласточка');
    expect(profile['fuel_consumption'], 9.4);

    // 3) v2 wire profile: strictly VehicleProfile fields, no display-only data.
    final wire = requestFor('/api/v2/vehicle');
    expect(wire.method, 'PUT');
    final wireBody = wire.data as Map<String, dynamic>;
    expect(
      wireBody.keys.toSet().difference(_wireKeys),
      isEmpty,
      reason: 'VehicleProfile forbids extra fields',
    );
    expect(wireBody['vehicle_id'], 'custom_abc123');
    expect(wireBody['fuel_type'], 'gasoline');
    expect(wireBody['mass_kg'], 1600);
    expect(wireBody.containsValue('Ласточка'), isFalse);

    // 4) local SQLite keeps the display-only columns for offline UI.
    final stored = await database.getVehicleProfile('user_1');
    expect(stored, isNotNull);
    expect(stored!.vehicleId, 'custom_abc123');
    expect(stored.displayName, 'Ласточка');
    expect(stored.fuelConsumptionL100Km, 9.4);
    expect(row.vehicleId, 'custom_abc123');
  });

  test('registry save uses the catalog trim id, never a timestamp', () async {
    await repository.saveRegistryVehicle(
      'user_1',
      const RegistryVehicleSelection(
        trimId: 'trim_jolion_15t_4wd',
        fullName: 'Haval Jolion 1.5T 4WD',
        make: 'Haval',
        model: 'Jolion',
        fuelConsumptionL100Km: 8.5,
        massKg: 1610,
        displacementL: 1.5,
        transmission: 'DCT',
        fuelType: 'unknown',
      ),
    );

    // No synthesis for a registry car.
    expect(
      adapter.requests.where((r) => r.path.contains('/synthesize')),
      isEmpty,
    );
    final profile = requestFor('/profile').data as Map<String, dynamic>;
    expect(profile['car_id'], 'trim_jolion_15t_4wd');
    expect(profile['car_name'], 'Haval Jolion 1.5T 4WD');

    final wireBody = requestFor('/api/v2/vehicle').data as Map<String, dynamic>;
    expect(wireBody['vehicle_id'], 'trim_jolion_15t_4wd');
    expect(wireBody['make'], 'Haval');
    expect(wireBody.keys.toSet().difference(_wireKeys), isEmpty);
  });

  test(
    'fuel consumption outside (0, 100] is rejected before any request',
    () async {
      for (final bad in [0.0, -1.0, 100.5, double.nan]) {
        await expectLater(
          repository.saveManualVehicle(
            'user_1',
            ManualVehicleInput(
              name: 'X',
              bodyType: 'sedan',
              transmission: 'MT',
              drivetrain: 'FWD',
              massKg: 1500,
              displacementL: 1.6,
              fuelType: 'gasoline',
              fuelConsumptionL100Km: bad,
            ),
          ),
          throwsA(isA<VehicleSaveException>()),
        );
      }
      expect(adapter.requests, isEmpty);
    },
  );

  test(
    'a failed v2 PUT still stores locally and reports partial failure',
    () async {
      failures.add('/api/v2/vehicle');

      await expectLater(
        repository.saveRegistryVehicle(
          'user_1',
          const RegistryVehicleSelection(
            trimId: 'trim_jolion_15t_4wd',
            fullName: 'Haval Jolion 1.5T 4WD',
            make: 'Haval',
            model: 'Jolion',
            fuelConsumptionL100Km: 8.5,
          ),
        ),
        throwsA(
          isA<VehicleSaveException>().having(
            (e) => e.message,
            'message',
            contains('устройстве'),
          ),
        ),
      );

      // The local row survives so the UI keeps a human-readable name offline.
      final stored = await database.getVehicleProfile('user_1');
      expect(stored?.vehicleId, 'trim_jolion_15t_4wd');
      expect(stored?.displayName, 'Haval Jolion 1.5T 4WD');
    },
  );

  test('a failed synthesize aborts before any write', () async {
    failures.add('/synthesize');

    await expectLater(
      repository.saveManualVehicle(
        'user_1',
        const ManualVehicleInput(
          name: 'Ласточка',
          bodyType: 'crossover',
          transmission: 'DCT',
          drivetrain: 'AWD',
          massKg: 1600,
          displacementL: 1.5,
          fuelType: 'gasoline',
          fuelConsumptionL100Km: 9.4,
        ),
      ),
      throwsA(
        isA<VehicleSaveException>().having(
          (e) => e.message,
          'message',
          contains('характеристики автомобиля'),
        ),
      ),
    );

    expect(adapter.requests.single.path, contains('/synthesize'));
    expect(await database.getVehicleProfile('user_1'), isNull);
  });
}
