import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/datasources/local/app_database.dart';
import '../data/datasources/remote/profile_api.dart';
import '../domain/models/dashboard_snapshot.dart';
import '../domain/models/history_data.dart';
import 'auth_provider.dart';
import 'dashboard_provider.dart';

/// History repository — the three server sources plus the local queue.
///
/// - `GET /api/v1/users/{id}/trips` — every saved trip (session id, savings)
/// - `GET /api/v1/users/{id}/analytics/period` — per-trip style metrics and the
///   period summary
/// - `GET /api/v1/users/{id}/progress` — the 7/30-day smoothness points
///
/// Each server call fails independently: a `/trips` outage still renders the
/// local queue, and a missing metric stays `null` (rendered as «нет данных»)
/// instead of becoming a zero the backend never sent.
class HistoryRepository {
  final AppDatabase _db;
  final ProfileApi? _api;

  HistoryRepository({required AppDatabase db, ProfileApi? api})
    : _db = db,
      _api = api;

  /// Merged server + local history, deduplicated by `session_id`.
  ///
  /// A server record always wins: once the trip is saved the server result is
  /// authoritative, even if a local copy of the same session still exists.
  Future<HistoryLoad> getHistory(String userId) async {
    final local = [
      ...await _db.getPendingTrips(
        userId,
        statuses: ['PENDING', 'FAILED_PERMANENT'],
      ),
      ...await _db.getSyncedPendingTrips(userId),
    ];

    String? serverError;
    final server = <String, HistoryTrip>{};

    final api = _api;
    if (api == null) {
      serverError = 'Требуется вход';
    } else {
      // Web parity: the period endpoint is the canonical list, `/trips` the
      // fallback. `/trips` is asked first only because it is the cheapest and
      // its rows are valid on their own if `analytics/period` is unavailable.
      final errors = <String>[];
      try {
        final payload = await api.getTripsHistory(userId, limit: 200);
        for (final item in TripHistoryItem.listFromResponse(payload)) {
          server[item.sessionId] = HistoryTrip(
            sessionId: item.sessionId,
            createdAt: item.createdAt,
            savingsRub: item.totalSavingsRub,
            durationSeconds: item.durationSeconds,
            distanceKm: item.distanceKm,
            syncStatus: 'SYNCED',
          );
        }
      } on DioException catch (e) {
        errors.add(_describeError(e, 'История поездок'));
      } catch (_) {
        errors.add('Не удалось загрузить историю поездок');
      }

      try {
        final payload = await api.getAnalyticsPeriod(userId);
        for (final item in PeriodTripItem.listFromResponse(payload)) {
          // `analytics/period` also carries per-trip style metrics that
          // `/trips` never returns, so it may introduce rows on its own.
          final base = server[item.sessionId] ?? _skeleton(item);
          server[item.sessionId] = HistoryTrip(
            sessionId: base.sessionId,
            createdAt: item.createdAt ?? base.createdAt,
            savingsRub: item.totalSavingsRub ?? base.savingsRub,
            durationSeconds: item.durationSeconds ?? base.durationSeconds,
            distanceKm: item.distanceKm ?? base.distanceKm,
            fuelSavedLiters: item.fuelSavedLiters,
            rangeBonusKm: item.rangeBonusKm,
            idleRatio: item.idleRatio,
            idleMinutes: item.idleMinutes,
            smoothScore: item.smoothScore,
            harshAccelCount: item.harshAccelCount,
            harshBrakeCount: item.harshBrakeCount,
            roadAnomaliesCount: item.roadAnomaliesCount,
            styleMetricsAvailable: item.styleMetricsAvailable,
            syncStatus: 'SYNCED',
          );
        }
      } on DioException catch (e) {
        errors.add(_describeError(e, 'Аналитика за период'));
      } catch (_) {
        // The plain `/trips` rows remain valid without style metrics.
      }

      // Only report an outage when *both* sources produced nothing.
      if (server.isEmpty && errors.isNotEmpty) {
        serverError = errors.first;
      }
    }

    final merged = <HistoryTrip>[...server.values];
    final seen = server.keys.toSet();
    for (final row in local) {
      if (seen.contains(row.sessionId)) continue;
      seen.add(row.sessionId);
      merged.add(_queuedTrip(row));
    }

    merged.sort((a, b) {
      final left = a.createdAt?.millisecondsSinceEpoch ?? 0;
      final right = b.createdAt?.millisecondsSinceEpoch ?? 0;
      return right.compareTo(left);
    });

    return HistoryLoad(trips: merged, serverError: serverError);
  }

  /// `analytics/period` restricted to the selected 7/30-day window.
  Future<PeriodAnalytics> getPeriod(String userId, int days) async {
    final api = _api;
    if (api == null) throw StateError('Требуется вход');
    final end = DateTime.now().toUtc();
    final start = end.subtract(Duration(days: days));
    final payload = await api.getAnalyticsPeriod(
      userId,
      startDate: start.toIso8601String(),
      endDate: end.toIso8601String(),
    );
    return PeriodAnalytics.fromJson(payload);
  }

  /// `progress` restricted to the selected 7/30-day window.
  Future<ProgressSnapshot> getProgress(String userId, int days) async {
    final api = _api;
    if (api == null) throw StateError('Требуется вход');
    final payload = await api.getProgress(
      userId,
      days: days,
      // East-positive, as the server expects: Moscow must send +180, and
      // UTC+13 (+780) has to stay inside `[-720, +840]` instead of becoming
      // -780 and getting a 422.
      utcOffsetMinutes: DateTime.now().timeZoneOffset.inMinutes,
    );
    return ProgressSnapshot.fromJson(payload);
  }

  /// A trip that only `analytics/period` knows about (e.g. `/trips` omitted it
  /// because of the `limit`). Its own fields are the entire record.
  HistoryTrip _skeleton(PeriodTripItem item) => HistoryTrip(
    sessionId: item.sessionId,
    createdAt: item.createdAt,
    syncStatus: 'SYNCED',
  );

  /// Local queue row → history row. Savings stay `null`: a trip the server has
  /// not calculated yet has no confirmed benefit.
  HistoryTrip _queuedTrip(PendingTripRow row) {
    final seconds = (row.endedAtMs - row.startedAtMs) / 1000;
    final result = row.status == 'SYNCED'
        ? decodeServerResult(row.serverResult)
        : null;
    double? number(Object? value) => value is num ? value.toDouble() : null;
    return HistoryTrip(
      sessionId: row.sessionId,
      createdAt: DateTime.fromMillisecondsSinceEpoch(row.startedAtMs),
      durationSeconds:
          number(result?['duration_seconds']) ?? (seconds < 0 ? null : seconds),
      savingsRub: result?['status'] == 'RECORDED'
          ? null
          : number(result?['cost_savings_rub']),
      distanceKm: number(result?['distance_km']),
      syncStatus: row.status,
      lastError: _russianError(row.lastError),
    );
  }
}

/// The engine stores Russian reasons already; anything else is surfaced as-is
/// rather than hidden.
String? _russianError(String? value) {
  final trimmed = value?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

String _describeError(DioException e, String operation) {
  final code = e.response?.statusCode;
  if (code == 401) return 'Сессия истекла; требуется повторный вход';
  if (code != null) return '$operation недоступна (HTTP $code)';
  return '$operation недоступна: нет соединения';
}

final historyRepositoryProvider = FutureProvider<HistoryRepository>((
  ref,
) async {
  // Rebuilds on login/logout; the Bearer token is injected per request by the
  // shared Dio client, so an expired session is never baked in here.
  final userId = ref.watch(authProvider.select((s) => s.asData?.value?.userId));
  final db = await ref.watch(appDatabaseProvider.future);
  return HistoryRepository(
    db: db,
    api: userId == null ? null : ProfileApi(ref.watch(dioClientProvider)),
  );
});

/// The owner-scoped merged trip list.
final historyProvider = FutureProvider.family<HistoryLoad, String>((
  ref,
  userId,
) async {
  final repo = await ref.watch(historyRepositoryProvider.future);
  return repo.getHistory(userId);
});

/// `(userId, days)` → period summary and trip metrics.
final analyticsPeriodProvider =
    FutureProvider.family<PeriodAnalytics, (String, int)>((ref, key) async {
      final repo = await ref.watch(historyRepositoryProvider.future);
      return repo.getPeriod(key.$1, key.$2);
    });

/// `(userId, days)` → progress points for the chart.
final progressPointsProvider =
    FutureProvider.family<ProgressSnapshot, (String, int)>((ref, key) async {
      final repo = await ref.watch(historyRepositoryProvider.future);
      return repo.getProgress(key.$1, key.$2);
    });

/// Refresh list, period summary and chart together — called after retry,
/// delete or a completed sync. Accepts both `Ref` and `WidgetRef`.
void refreshHistoryProviders(dynamic ref) {
  ref.invalidate(historyProvider);
  ref.invalidate(analyticsPeriodProvider);
  ref.invalidate(progressPointsProvider);
}

/// Decode a stored `server_result` payload; `null` when it is not a map.
Map<String, dynamic>? decodeServerResult(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  try {
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> ? decoded : null;
  } catch (_) {
    return null;
  }
}
