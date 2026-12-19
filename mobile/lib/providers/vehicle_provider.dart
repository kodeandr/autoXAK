import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/datasources/local/app_database.dart';
import '../data/datasources/remote/profile_api.dart';
import '../data/datasources/remote/recordings_api.dart';
import '../domain/models/dashboard_snapshot.dart';
import '../domain/models/vehicle_catalog.dart';
import 'auth_provider.dart';
import 'dashboard_provider.dart';

/// Thrown when part of the multi-step vehicle save failed.
///
/// [message] is already user-facing Russian; [cause] keeps the original error
/// for logs and rethrown stack traces.
class VehicleSaveException implements Exception {
  final String message;
  final Object? cause;

  const VehicleSaveException(this.message, {this.cause});

  @override
  String toString() => message;
}

/// Manual-tab input, mirroring `app.schemas.vehicle.CustomVehicleInput`.
///
/// Field names and ranges are the poster's contract: the server rejects
/// `curb_weight_kg <= 500`, `engine_displacement_l` outside (0.5, 8.0], and
/// names longer than 12 characters.
class ManualVehicleInput {
  final String name;
  final String bodyType;
  final String transmission;
  final String drivetrain;
  final double massKg;
  final double displacementL;
  final String fuelType;
  final double fuelConsumptionL100Km;
  final bool isTurbo;

  const ManualVehicleInput({
    required this.name,
    required this.bodyType,
    required this.transmission,
    required this.drivetrain,
    required this.massKg,
    required this.displacementL,
    required this.fuelType,
    required this.fuelConsumptionL100Km,
    this.isTurbo = false,
  });

  /// Exactly the keys `CustomVehicleInput` declares; no timestamps, no extras.
  Map<String, dynamic> toSynthesizePayload() => {
    'custom_name': name,
    'body_type': bodyType,
    'transmission': transmission,
    'drivetrain': drivetrain,
    'fuel_type': fuelType,
    'curb_weight_kg': massKg,
    'engine_displacement_l': displacementL,
    'is_turbo': isTurbo,
  };
}

/// Registry-tab selection: the trim id is always the real catalogue id.
class RegistryVehicleSelection {
  final String trimId;
  final String fullName;
  final String make;
  final String model;
  final double fuelConsumptionL100Km;
  final double? massKg;
  final double? displacementL;
  final String? transmission;
  final String? fuelType;
  final bool? turbo;

  const RegistryVehicleSelection({
    required this.trimId,
    required this.fullName,
    required this.make,
    required this.model,
    required this.fuelConsumptionL100Km,
    this.massKg,
    this.displacementL,
    this.transmission,
    this.fuelType,
    this.turbo,
  });
}

/// Vehicle repository — catalogue, synthesis, and the three-way save.
class VehicleRepository {
  final AppDatabase db;
  final ProfileApi? profileApi;
  final RecordingsApiV2? recordingsApi;

  VehicleRepository(
    this.db, {
    required this.profileApi,
    required this.recordingsApi,
  });

  /// Load the live registry. Throws so the page can show an error + retry.
  Future<VehicleCatalog> loadCatalog() async {
    final api = profileApi;
    if (api == null) {
      throw StateError('Требуется вход');
    }
    final payload = await api.getVehicleCatalog();
    return VehicleCatalog.fromJson(payload);
  }

  /// Server-side garage record (name + declared consumption).
  Future<VehicleProfileSnapshot?> loadProfile(String userId) async {
    final api = profileApi;
    if (api == null) return null;
    final payload = await api.getProfile(userId);
    return VehicleProfileSnapshot.fromJson(payload);
  }

  /// Local garage row — the offline source of the human-readable name.
  Future<RecordingVehicleRow?> getVehicle(String userId) =>
      db.getVehicleProfile(userId);

  /// Validate fuel consumption (must be > 0 and <= 100 л/100км)
  bool validateFuelConsumption(double value) =>
      value.isFinite && value > 0 && value <= 100;

  /// Synthesize a manual vehicle and persist it everywhere.
  ///
  /// Order matters: synthesize first (it is the only source of a `car_id` for
  /// a custom car), then the profile, then the v2 wire profile, then SQLite.
  Future<RecordingVehicleRow> saveManualVehicle(
    String userId,
    ManualVehicleInput input,
  ) async {
    final api = profileApi;
    final recordings = recordingsApi;
    if (api == null || recordings == null) {
      throw const VehicleSaveException('Требуется вход в аккаунт');
    }
    if (!validateFuelConsumption(input.fuelConsumptionL100Km)) {
      throw const VehicleSaveException(
        'Укажите городской расход больше 0 и до 100 л/100 км.',
      );
    }

    final String carId;
    try {
      final synthesized = await api.synthesizeVehicle(
        input.toSynthesizePayload(),
      );
      final id = synthesized['car_id'] ?? synthesized['id'];
      if (id is! String || id.isEmpty) {
        throw const VehicleSaveException(
          'Сервер не вернул идентификатор автомобиля. Повторите сохранение.',
        );
      }
      carId = id;
    } on VehicleSaveException {
      rethrow;
    } catch (error) {
      throw VehicleSaveException(
        'Не удалось сохранить характеристики автомобиля. Проверьте соединение и повторите.',
        cause: error,
      );
    }

    return _persist(
      userId: userId,
      profileApi: api,
      recordingsApi: recordings,
      carId: carId,
      displayName: input.name,
      fuelConsumption: input.fuelConsumptionL100Km,
      // A synthesized car has no registry make/model; the display name is the
      // only human-readable identity, so it must not be faked into these.
      make: null,
      model: null,
      transmission: input.transmission,
      fuelType: input.fuelType,
      massKg: input.massKg,
      displacementL: input.displacementL,
      turbo: input.isTurbo,
    );
  }

  /// Persist a trimmed registry selection.
  Future<RecordingVehicleRow> saveRegistryVehicle(
    String userId,
    RegistryVehicleSelection selection,
  ) async {
    final api = profileApi;
    final recordings = recordingsApi;
    if (api == null || recordings == null) {
      throw const VehicleSaveException('Требуется вход в аккаунт');
    }
    if (selection.trimId.isEmpty) {
      throw const VehicleSaveException(
        'Выберите марку и модель автомобиля из списка.',
      );
    }
    if (!validateFuelConsumption(selection.fuelConsumptionL100Km)) {
      throw const VehicleSaveException(
        'Укажите городской расход больше 0 и до 100 л/100 км.',
      );
    }

    return _persist(
      userId: userId,
      profileApi: api,
      recordingsApi: recordings,
      carId: selection.trimId,
      displayName: selection.fullName,
      fuelConsumption: selection.fuelConsumptionL100Km,
      make: selection.make,
      model: selection.model,
      transmission: selection.transmission,
      fuelType: selection.fuelType,
      massKg: selection.massKg,
      displacementL: selection.displacementL,
      turbo: selection.turbo,
    );
  }

  /// The shared tail of both tabs: `/profile` → `PUT /api/v2/vehicle` → SQLite.
  Future<RecordingVehicleRow> _persist({
    required String userId,
    required ProfileApi profileApi,
    required RecordingsApiV2 recordingsApi,
    required String carId,
    required String displayName,
    required double fuelConsumption,
    String? make,
    String? model,
    String? transmission,
    String? fuelType,
    double? massKg,
    double? displacementL,
    bool? turbo,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final row = RecordingVehicleRow(
      userId: userId,
      vehicleId: carId,
      make: make,
      model: model,
      // Registry names already carry the badge; keep the raw year out of the
      // wire profile unless the user actually declared one.
      year: null,
      transmission: transmission,
      fuelType: fuelType,
      // Values outside the v2 ranges are dropped by closest-of-null rules:
      // keep them local-only when the server would reject them.
      massKg: (massKg != null && massKg >= 200 && massKg <= 10000)
          ? massKg
          : null,
      displacementL:
          (displacementL != null && displacementL >= 0.3 && displacementL <= 12)
          ? displacementL
          : null,
      turbo: turbo == null ? null : (turbo ? 1 : 0),
      displayName: displayName,
      fuelConsumptionL100Km: fuelConsumption,
      createdAt: now,
      updatedAt: now,
    );

    var profileSaved = false;
    var wireSaved = false;
    Object? firstError;

    // 1) v1 profile — the name and consumption the web cockpit reads.
    try {
      await profileApi.updateProfile(userId, {
        'user_id': userId,
        'car_id': carId,
        'car_name': displayName,
        'fuel_consumption': fuelConsumption,
      });
      profileSaved = true;
    } catch (error) {
      firstError ??= error;
    }

    // 2) v2 wire profile — strictly `VehicleProfile`, zero extra fields.
    try {
      await recordingsApi.putVehicle(row.toWireProfile());
      wireSaved = true;
    } catch (error) {
      firstError ??= error;
    }

    // 3) Local SQLite — always attempted, so an offline save still survives.
    var localSaved = false;
    try {
      await db.upsertVehicleProfile(row);
      localSaved = true;
    } catch (error) {
      firstError ??= error;
    }

    if (localSaved && profileSaved && wireSaved) return row;

    if (localSaved && !profileSaved && !wireSaved) {
      throw VehicleSaveException(
        'Автомобиль сохранён на устройстве, но сервер недоступен. '
        'Данные отправятся позже.',
        cause: firstError,
      );
    }
    if (localSaved) {
      throw VehicleSaveException(
        'Часть данных не сохранилась на сервере. '
        'Автомобиль записан на устройстве — повторите сохранение.',
        cause: firstError,
      );
    }
    throw VehicleSaveException(
      'Не удалось сохранить автомобиль. Проверьте соединение и повторите.',
      cause: firstError,
    );
  }
}

final vehicleRepositoryProvider = FutureProvider<VehicleRepository>((
  ref,
) async {
  final db = await ref.watch(appDatabaseProvider.future);
  // Rebuilds on login/logout; the Bearer token is injected per request by the
  // shared Dio client, so an expired session cannot be baked in here.
  final userId = ref.watch(authProvider.select((s) => s.asData?.value?.userId));
  final dio = ref.watch(dioClientProvider);
  return VehicleRepository(
    db,
    profileApi: userId == null ? null : ProfileApi(dio),
    recordingsApi: userId == null ? null : RecordingsApiV2(dio),
  );
});

/// Live registry, with an explicit error state the garage screen can retry.
final vehicleCatalogProvider = FutureProvider<VehicleCatalog>((ref) async {
  final repo = await ref.watch(vehicleRepositoryProvider.future);
  return repo.loadCatalog();
});

/// The vehicle name/consumption shown in the garage and on the cockpit.
///
/// Server profile wins because it survives reinstalls; the local row is the
/// offline fallback. Returns `null` when neither has a name — callers then
/// render «Мой автомобиль» rather than a raw `haval_jolion_15t_4wd` id.
final vehicleDisplayProvider =
    FutureProvider.family<VehicleProfileSnapshot?, String>((ref, userId) async {
      final repo = await ref.watch(vehicleRepositoryProvider.future);
      VehicleProfileSnapshot? server;
      try {
        server = await repo.loadProfile(userId);
      } catch (_) {
        server = null;
      }
      final local = await repo.getVehicle(userId);
      if (server != null && server.carName != null) return server;
      if (local == null) return server;
      return VehicleProfileSnapshot(
        userId: userId,
        carId: local.vehicleId,
        carName: local.displayName,
        fuelConsumptionL100Km: local.fuelConsumptionL100Km,
        fuelPriceRub: server?.fuelPriceRub,
        serviceCostRub: server?.serviceCostRub,
      );
    });

/// Current vehicle state notifier — the last persisted local row.
class VehicleNotifier extends AsyncNotifier<RecordingVehicleRow?> {
  @override
  Future<RecordingVehicleRow?> build() async {
    final userId = ref.watch(
      authProvider.select((s) => s.asData?.value?.userId),
    );
    if (userId == null) return null;
    final repo = await ref.watch(vehicleRepositoryProvider.future);
    return repo.getVehicle(userId);
  }

  Future<void> saveVehicle(
    String userId,
    Future<RecordingVehicleRow> Function(VehicleRepository repo) save,
  ) async {
    state = const AsyncValue.loading();
    try {
      final repo = await ref.read(vehicleRepositoryProvider.future);
      final saved = await save(repo);
      await ref.read(authProvider.notifier).updateActiveCarId(saved.vehicleId);
      state = AsyncValue.data(saved);
      // Both cockpit cards read the new name/consumption immediately.
      ref.invalidate(vehicleDisplayProvider(userId));
      ref.invalidate(dashboardSnapshotProvider(userId));
      ref.invalidate(dashboardProvider(userId));
    } catch (error, stackTrace) {
      state = AsyncValue.error(error, stackTrace);
      rethrow;
    }
  }
}

final vehicleProvider =
    AsyncNotifierProvider<VehicleNotifier, RecordingVehicleRow?>(
      () => VehicleNotifier(),
    );
