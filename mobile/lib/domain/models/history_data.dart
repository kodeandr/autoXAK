/// Trip-history models parsed from the exact JSON the backend sends.
///
/// Every optional metric stays nullable: a key the server did not send must
/// surface as «нет данных» in the UI, never as a silent `0`.
///
/// Sources:
/// - `GET /api/v1/users/{id}/trips` — `app.models.results.TripHistoryResponse`
/// - `GET /api/v1/users/{id}/analytics/period` — `PeriodAnalyticsResponse`
library;

/// One row of `GET /api/v1/users/{id}/trips` (`TripSummaryItem`).
class TripHistoryItem {
  final String sessionId;
  final DateTime? createdAt;
  final double? durationSeconds;
  final double? distanceKm;
  final double? totalSavingsRub;
  final double? oilWearPercent;

  const TripHistoryItem({
    required this.sessionId,
    this.createdAt,
    this.durationSeconds,
    this.distanceKm,
    this.totalSavingsRub,
    this.oilWearPercent,
  });

  factory TripHistoryItem.fromJson(Map<String, dynamic> json) {
    return TripHistoryItem(
      sessionId: _string(json['session_id']) ?? '',
      createdAt: _date(json['created_at']),
      durationSeconds: _double(json['duration_seconds']),
      distanceKm: _double(json['distance_km']),
      totalSavingsRub: _double(json['total_savings_rub']),
      oilWearPercent: _double(json['oil_wear_percent']),
    );
  }

  static List<TripHistoryItem> listFromResponse(Map<String, dynamic> json) {
    final list = json['trips'];
    if (list is! List) return const [];
    return list
        .whereType<Map<String, dynamic>>()
        .map(TripHistoryItem.fromJson)
        .where((item) => item.sessionId.isNotEmpty)
        .toList();
  }
}

/// One row of `analytics/period` → `trips[]` (`TripPeriodItem`).
///
/// Carries the per-trip metrics `/trips` does not return: smoothness, harsh
/// counts and traffic-jam minutes.
class PeriodTripItem {
  final String sessionId;
  final DateTime? createdAt;
  final double? durationSeconds;
  final double? distanceKm;
  final double? idleRatio;
  final int? idleMinutes;
  final double? totalSavingsRub;
  final double? fuelSavedLiters;
  final double? rangeBonusKm;
  final int? smoothScore;
  final int? harshAccelCount;
  final int? harshBrakeCount;
  final int? roadAnomaliesCount;
  final bool? styleMetricsAvailable;

  const PeriodTripItem({
    required this.sessionId,
    this.createdAt,
    this.durationSeconds,
    this.distanceKm,
    this.idleRatio,
    this.idleMinutes,
    this.totalSavingsRub,
    this.fuelSavedLiters,
    this.rangeBonusKm,
    this.smoothScore,
    this.harshAccelCount,
    this.harshBrakeCount,
    this.roadAnomaliesCount,
    this.styleMetricsAvailable,
  });

  factory PeriodTripItem.fromJson(Map<String, dynamic> json) {
    final quality = json['capture_quality'];
    return PeriodTripItem(
      sessionId: _string(json['session_id']) ?? '',
      createdAt: _date(json['created_at']),
      durationSeconds: _double(json['duration_seconds']),
      distanceKm: _double(json['distance_km']),
      idleRatio: _double(json['idle_ratio']),
      idleMinutes: _double(json['idle_minutes'])?.round(),
      totalSavingsRub: _double(json['total_savings_rub']),
      fuelSavedLiters: _double(json['fuel_saved_liters']),
      rangeBonusKm: _double(json['range_bonus_km']),
      smoothScore: _double(json['smooth_score'])?.round(),
      // `hard_*` are the exact keys the web details modal reads.
      harshAccelCount: _double(json['harsh_accel_count'])?.round() ??
          _double(json['hard_accel_count'])?.round(),
      harshBrakeCount: _double(json['harsh_brake_count'])?.round() ??
          _double(json['hard_brake_count'])?.round(),
      roadAnomaliesCount: _double(json['road_anomalies_count'])?.round() ??
          _double(json['bumps_count'])?.round(),
      styleMetricsAvailable: quality is Map<String, dynamic>
          ? quality['style_metrics_available'] == true
          : null,
    );
  }

  static List<PeriodTripItem> listFromResponse(Map<String, dynamic> json) {
    final list = json['trips'];
    if (list is! List) return const [];
    return list
        .whereType<Map<String, dynamic>>()
        .map(PeriodTripItem.fromJson)
        .where((item) => item.sessionId.isNotEmpty)
        .toList();
  }
}

/// `summary` block of `analytics/period` (`TripsPeriodSummaryMetrics`).
class PeriodSummary {
  final int? totalTrips;
  final double? totalDistanceKm;
  final double? totalDurationHours;
  final double? totalSavingsRub;
  final double? totalOilWearPercent;
  final double? avgSpeedKmh;
  final double? avgIdleRatio;
  final double? totalFuelSavedLiters;
  final double? totalRangeBonusKm;

  const PeriodSummary({
    this.totalTrips,
    this.totalDistanceKm,
    this.totalDurationHours,
    this.totalSavingsRub,
    this.totalOilWearPercent,
    this.avgSpeedKmh,
    this.avgIdleRatio,
    this.totalFuelSavedLiters,
    this.totalRangeBonusKm,
  });

  factory PeriodSummary.fromJson(Map<String, dynamic> json) {
    return PeriodSummary(
      totalTrips: _double(json['total_trips'])?.round(),
      totalDistanceKm: _double(json['total_distance_km']),
      totalDurationHours: _double(json['total_duration_hours']),
      totalSavingsRub: _double(json['total_savings_rub']),
      totalOilWearPercent: _double(json['total_oil_wear_percent']),
      avgSpeedKmh: _double(json['avg_speed_kmh']),
      avgIdleRatio: _double(json['avg_idle_ratio']),
      totalFuelSavedLiters: _double(json['total_fuel_saved_liters']),
      totalRangeBonusKm: _double(json['total_range_bonus_km']),
    );
  }
}

/// `GET /api/v1/users/{id}/analytics/period` — summary plus raw trips.
class PeriodAnalytics {
  final PeriodSummary summary;
  final DateTime? startDate;
  final DateTime? endDate;
  final List<PeriodTripItem> trips;

  const PeriodAnalytics({
    required this.summary,
    this.startDate,
    this.endDate,
    this.trips = const [],
  });

  factory PeriodAnalytics.fromJson(Map<String, dynamic> json) {
    final summary = json['summary'];
    return PeriodAnalytics(
      summary: summary is Map<String, dynamic>
          ? PeriodSummary.fromJson(summary)
          : const PeriodSummary(),
      startDate: _date(json['start_date']),
      endDate: _date(json['end_date']),
      trips: PeriodTripItem.listFromResponse(json),
    );
  }
}

/// One row of the merged history list: server trips plus local queue rows.
class HistoryTrip {
  final String sessionId;
  final DateTime? createdAt;
  final double? savingsRub;
  final double? durationSeconds;
  final double? distanceKm;
  final double? fuelSavedLiters;
  final double? rangeBonusKm;
  final double? idleRatio;
  final int? idleMinutes;
  final int? smoothScore;
  final int? harshAccelCount;
  final int? harshBrakeCount;
  final int? roadAnomaliesCount;
  final bool? styleMetricsAvailable;

  /// `SYNCED` for server records, otherwise the local queue status
  /// (`PENDING` / `FAILED_PERMANENT`).
  final String syncStatus;

  /// Russian reason kept by the offline engine for a permanently failed trip.
  final String? lastError;

  const HistoryTrip({
    required this.sessionId,
    this.createdAt,
    this.savingsRub,
    this.durationSeconds,
    this.distanceKm,
    this.fuelSavedLiters,
    this.rangeBonusKm,
    this.idleRatio,
    this.idleMinutes,
    this.smoothScore,
    this.harshAccelCount,
    this.harshBrakeCount,
    this.roadAnomaliesCount,
    this.styleMetricsAvailable,
    required this.syncStatus,
    this.lastError,
  });

  bool get isSynced => syncStatus == 'SYNCED';
  bool get isFailed => syncStatus == 'FAILED_PERMANENT';
  bool get isQueued => !isSynced;

  /// Whether per-trip style metrics (starts / brakes / idle / bumps) may be
  /// shown. The web hides them outright when capture quality says unavailable.
  bool get hasStyleMetrics => styleMetricsAvailable != false;
}

/// Everything `HistoryPage` renders, assembled by the repository.
class HistoryLoad {
  final List<HistoryTrip> trips;
  final String? serverError;

  const HistoryLoad({required this.trips, this.serverError});

  bool get serverAvailable => serverError == null;
}

// ── defensive primitive parsers ──────────────────────────────────

String? _string(Object? value) {
  if (value is String && value.isNotEmpty) return value;
  return null;
}

double? _double(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value);
  return null;
}

DateTime? _date(Object? value) {
  if (value is! String || value.isEmpty) return null;
  return DateTime.tryParse(value);
}
