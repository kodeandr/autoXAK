import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/datasources/local/app_database.dart';
import 'dashboard_provider.dart';

/// Vehicle repository — CRUD for user vehicles
class VehicleRepository {
  final AppDatabase _db;

  VehicleRepository(this._db);

  /// Save vehicle profile to local DB
  Future<void> saveVehicle(
    String userId,
    String vehicleId,
    Map<String, dynamic> vehicleData,
  ) async {
    final row = RecordingVehicleRow(
      userId: userId,
      vehicleId: vehicleId,
      make: vehicleData['make'] as String?,
      model: vehicleData['model'] as String?,
      year: vehicleData['year'] as int?,
      transmission: vehicleData['transmission'] as String?,
      fuelType: vehicleData['fuel_type'] as String?,
      massKg: (vehicleData['mass_kg'] as num?)?.toDouble(),
      displacementL: (vehicleData['displacement_l'] as num?)?.toDouble(),
      turbo: vehicleData['turbo'] as int?,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );

    await _db.upsertVehicleProfile(row);
  }

  /// Get vehicle profile
  Future<RecordingVehicleRow?> getVehicle(String userId) async {
    return _db.getVehicleProfile(userId);
  }

  /// Validate fuel consumption (must be > 0 and <= 100 л/100км)
  bool validateFuelConsumption(double value) {
    return value > 0 && value <= 100;
  }
}

final vehicleRepositoryProvider = FutureProvider<VehicleRepository>((
  ref,
) async {
  return VehicleRepository(await ref.watch(appDatabaseProvider.future));
});

/// Current vehicle state notifier
class VehicleNotifier extends AsyncNotifier<RecordingVehicleRow?> {
  late VehicleRepository _repo;

  @override
  Future<RecordingVehicleRow?> build() async {
    _repo = await ref.watch(vehicleRepositoryProvider.future);
    return null;
  }

  Future<void> saveVehicle(
    String userId,
    String vehicleId,
    Map<String, dynamic> data,
  ) async {
    state = const AsyncValue.loading();
    try {
      _repo = await ref.read(vehicleRepositoryProvider.future);
      await _repo.saveVehicle(userId, vehicleId, data);
      final updated = await _repo.getVehicle(userId);
      state = AsyncValue.data(updated);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }
}

final vehicleProvider =
    AsyncNotifierProvider<VehicleNotifier, RecordingVehicleRow?>(
      () => VehicleNotifier(),
    );
