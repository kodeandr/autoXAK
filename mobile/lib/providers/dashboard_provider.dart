import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/models/dashboard_snapshot.dart';
import '../data/datasources/remote/profile_api.dart';
import '../providers/auth_provider.dart';
export 'database_provider.dart';

/// Dashboard repository — the two independent cockpit endpoints.
///
/// `/dashboard` and `/progress` are fetched and parsed separately on purpose:
/// each has its own schema, and one failing must not blank the other.
class DashboardRepository {
  final ProfileApi? _profileApi;

  DashboardRepository({ProfileApi? profileApi}) : _profileApi = profileApi;

  /// `GET /api/v1/users/{user_id}/dashboard` — savings, range bank, trip count.
  Future<DashboardSnapshot> getDashboard(String userId) async {
    final api = _profileApi;
    if (api == null) throw StateError('Требуется вход');
    final payload = await api.getDashboard(userId);
    return DashboardSnapshot.fromJson(payload);
  }

  /// `GET /api/v1/users/{user_id}/progress` — 7-day smoothness summary.
  Future<ProgressSnapshot> getProgress(String userId, {int days = 7}) async {
    final api = _profileApi;
    if (api == null) throw StateError('Требуется вход');
    final payload = await api.getProgress(
      userId,
      days: days,
      // `timeZoneOffset` is already east-positive (Moscow = +180), which is
      // exactly what the server's `[-720, +840]` window expects.
      utcOffsetMinutes: DateTime.now().timeZoneOffset.inMinutes,
    );
    return ProgressSnapshot.fromJson(payload);
  }
}

final dashboardRepositoryProvider = FutureProvider<DashboardRepository>((
  ref,
) async {
  // Rebuilds on login/logout; the Bearer token itself is injected per request
  // by the shared Dio client, so an expired session cannot be baked in here.
  final userId = ref.watch(authProvider.select((s) => s.asData?.value?.userId));
  return DashboardRepository(
    profileApi: userId == null
        ? null
        : ProfileApi(ref.watch(dioClientProvider)),
  );
});

/// Cockpit savings / range-bank / trip-count card.
///
/// Errors stay errors: the page renders «нет данных» instead of substituting
/// zeros for metrics the server did not deliver.
final dashboardSnapshotProvider =
    FutureProvider.family<DashboardSnapshot, String>((ref, userId) async {
      final repo = await ref.watch(dashboardRepositoryProvider.future);
      return repo.getDashboard(userId);
    });

/// 7-day progress card, sourced only from `/progress`.
final dashboardProvider = FutureProvider.family<ProgressSnapshot, String>((
  ref,
  userId,
) async {
  final repo = await ref.watch(dashboardRepositoryProvider.future);
  return repo.getProgress(userId, days: 7);
});
