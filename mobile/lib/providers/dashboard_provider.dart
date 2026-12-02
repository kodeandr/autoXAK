import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../domain/models/dashboard_data.dart';
import '../data/datasources/local/app_database.dart';
import '../data/datasources/remote/profile_api.dart';
import '../data/datasources/remote/dio_client.dart';
import '../providers/auth_provider.dart';

/// Dashboard repository — progress data, vehicle info
class DashboardRepository {
  final AppDatabase _db;
  final ProfileApi? _profileApi;

  DashboardRepository(this._db, {ProfileApi? profileApi})
      : _profileApi = profileApi;

  /// Fetch current vehicle from local DB
  Future<VehicleInfo?> getCurrentVehicle(String userId) async {
    final record = await _db.getVehicleProfile(userId);
    if (record == null) return null;

    return VehicleInfo(
      id: record.vehicleId,
      make: record.make ?? '',
      model: record.model ?? '',
      year: record.year ?? DateTime.now().year,
      fuelConsumption: 7.5,
      massKg: record.massKg,
      displacementL: record.displacementL,
      transmission: record.transmission,
    );
  }

  /// Get dashboard progress from backend /api/v1/users/{user_id}/progress
  /// Falls back to local DB (pending trips) if offline
  Future<ProgressData> getProgressData(String userId) async {
    try {
      if (_profileApi != null) {
        final response = await _profileApi.getProgress(userId, days: 7);

        return ProgressData(
          savingsRubles: (response['total_savings_rub'] as num?)?.toDouble() ?? 0.0,
          tripCount: response['total_trips'] as int? ?? 0,
          ghostStatus: response['ghost_status'] as String? ?? 'новичок',
        );
      }
    } catch (e) {
      // Fall through to local DB
    }

    // Local fallback: count pending synced trips
    try {
      final db = await _db.db;
      final syncedTrips = await db.query(
        'pending_trips',
        where: 'user_id = ? AND status = ?',
        whereArgs: [userId, 'SYNCED'],
      );

      double totalSavings = 0.0;
      for (final trip in syncedTrips) {
        final serverResult = trip['server_result'] as String?;
        if (serverResult != null) {
          try {
            final decoded = jsonDecode(serverResult) as Map<String, dynamic>;
            totalSavings += (decoded['total_savings_rub'] as num?)?.toDouble() ?? 0.0;
          } catch (_) {}
        }
      }

      return ProgressData(
        savingsRubles: totalSavings,
        tripCount: syncedTrips.length,
        ghostStatus: 'новичок',
      );
    } catch (_) {
      return ProgressData(
        savingsRubles: 0.0,
        tripCount: 0,
        ghostStatus: 'новичок',
      );
    }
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
  final authState = ref.watch(authProvider);
  final token = authState.maybeWhen(
    data: (session) => session?.token,
    orElse: () => null,
  );
  final dio = createAuthenticatedDioClient(token);
  final profileApi = ProfileApi(dio);
  return DashboardRepository(db, profileApi: profileApi);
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
