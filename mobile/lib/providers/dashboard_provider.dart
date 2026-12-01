import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../domain/models/dashboard_data.dart';
import '../data/datasources/local/app_database.dart';

/// Dashboard repository — progress data, vehicle info
class DashboardRepository {
  final AppDatabase _db;

  DashboardRepository(this._db);

  /// Fetch current vehicle from local DB
  Future<VehicleInfo?> getCurrentVehicle(String userId) async {
    final record = await _db.getVehicleProfile(userId);
    if (record == null) return null;

    return VehicleInfo(
      id: record.vehicleId,
      make: record.make ?? '',
      model: record.model ?? '',
      year: record.year,
      fuelConsumption: 7.5,
      massKg: record.massKg,
      displacementL: record.displacementL,
      transmission: record.transmission,
    );
  }

  /// Get dashboard progress (from backend /api/v1/*/progress in production)
  Future<ProgressData> getProgressData(String userId) async {
    return ProgressData(
      savingsRubles: 450.0,
      tripCount: 12,
      ghostStatus: 'базовый лихач',
    );
  }
}

/// Shared app database instance (lazily opened)
final appDatabaseProvider = FutureProvider<AppDatabase>((ref) async {
  final db = await AppDatabase.open();
  ref.onDispose(db.close);
  return db;
});

final dashboardRepositoryProvider = FutureProvider<DashboardRepository>((ref) async {
  final db = await ref.watch(appDatabaseProvider.future);
  return DashboardRepository(db);
});

/// Dashboard state provider
final dashboardProvider =
    FutureProvider.family<ProgressData, String>((ref, userId) async {
  final repo = await ref.watch(dashboardRepositoryProvider.future);
  return repo.getProgressData(userId);
});

/// Current vehicle provider
final currentVehicleProvider =
    FutureProvider.family<VehicleInfo?, String>((ref, userId) async {
  final repo = await ref.watch(dashboardRepositoryProvider.future);
  return repo.getCurrentVehicle(userId);
});
