/// Typed snapshots of the cockpit data as the backend actually serialises it.
///
/// Every metric stays nullable: a field the server did not send must surface as
/// «нет данных» in the UI, never as a silent `0`.
library;

/// `GET /api/v1/users/{user_id}/dashboard` — `app.main.DashboardResponse`.
///
/// Only dashboard-owned metrics live here. Savings and progress come from
/// `/progress`, which is the only source for smoothness scores.
class DashboardSnapshot {
  final String userId;
  final String? carId;
  final double? fuelPriceRub;
  final double? serviceCostRub;
  final double? totalSavingsRub;
  final double? monthSavingsRub;
  final int? totalTrips;
  final double? totalDistanceKm;
  final double? oilRemainingPercent;
  final String? ghostTwinStatus;
  final String? mathVersion;
  final bool? cpaRecommended;
  final String? cpaOfferText;
  final double? rangeBankKm;
  final double? totalFuelSavedLiters;
  final double? autonomyDaysExtended;

  const DashboardSnapshot({
    required this.userId,
    this.carId,
    this.fuelPriceRub,
    this.serviceCostRub,
    this.totalSavingsRub,
    this.monthSavingsRub,
    this.totalTrips,
    this.totalDistanceKm,
    this.oilRemainingPercent,
    this.ghostTwinStatus,
    this.mathVersion,
    this.cpaRecommended,
    this.cpaOfferText,
    this.rangeBankKm,
    this.totalFuelSavedLiters,
    this.autonomyDaysExtended,
  });

  factory DashboardSnapshot.fromJson(Map<String, dynamic> json) {
    return DashboardSnapshot(
      userId: json['user_id'] as String,
      carId: json['car_id'] as String?,
      fuelPriceRub: (json['fuel_price_rub'] as num?)?.toDouble(),
      serviceCostRub: (json['service_cost_rub'] as num?)?.toDouble(),
      totalSavingsRub: (json['total_savings_rub'] as num?)?.toDouble(),
      monthSavingsRub: (json['month_savings_rub'] as num?)?.toDouble(),
      totalTrips: (json['total_trips'] as num?)?.toInt(),
      totalDistanceKm: (json['total_distance_km'] as num?)?.toDouble(),
      oilRemainingPercent: (json['oil_remaining_percent'] as num?)?.toDouble(),
      ghostTwinStatus: _cleanText(json['ghost_twin_status']),
      mathVersion: json['math_version'] as String?,
      cpaRecommended: json['cpa_recommended'] as bool?,
      cpaOfferText: _cleanText(json['cpa_offer_text']),
      rangeBankKm: (json['range_bank_km'] as num?)?.toDouble(),
      totalFuelSavedLiters: (json['total_fuel_saved_liters'] as num?)
          ?.toDouble(),
      autonomyDaysExtended: (json['autonomy_days_extended'] as num?)
          ?.toDouble(),
    );
  }
}

/// One calendar-day bucket of `GET /api/v1/users/{user_id}/progress`.
class ProgressPoint {
  final String date;
  final double? score;

  const ProgressPoint({required this.date, this.score});

  factory ProgressPoint.fromJson(Map<String, dynamic> json) {
    return ProgressPoint(
      date: json['date'] as String,
      score: (json['score'] as num?)?.toDouble(),
    );
  }
}

/// `GET /api/v1/users/{user_id}/progress` — `app.services.progress.summarize_progress`.
///
/// The payload deliberately has no savings or ghost status: asking for them
/// here would invent values the endpoint never produces.
class ProgressSnapshot {
  final int days;
  final String? policy;
  final int? tripCount;
  final double? average;
  final double? previousAverage;
  final double? delta;
  final bool? sufficientData;
  final List<ProgressPoint> points;
  final String? periodStart;
  final String? periodEnd;

  const ProgressSnapshot({
    required this.days,
    this.policy,
    this.tripCount,
    this.average,
    this.previousAverage,
    this.delta,
    this.sufficientData,
    this.points = const [],
    this.periodStart,
    this.periodEnd,
  });

  factory ProgressSnapshot.fromJson(Map<String, dynamic> json) {
    return ProgressSnapshot(
      days: (json['days'] as num?)?.toInt() ?? 7,
      policy: json['policy'] as String?,
      tripCount: (json['trip_count'] as num?)?.toInt(),
      average: (json['average'] as num?)?.toDouble(),
      previousAverage: (json['previous_average'] as num?)?.toDouble(),
      delta: (json['delta'] as num?)?.toDouble(),
      sufficientData: json['sufficient_data'] as bool?,
      points: (json['points'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ProgressPoint.fromJson)
          .toList(),
      periodStart: json['period_start'] as String?,
      periodEnd: json['period_end'] as String?,
    );
  }
}

/// `GET /api/v1/users/{user_id}/profile` — the server-side garage record.
class VehicleProfileSnapshot {
  final String userId;
  final String? carId;
  final String? carName;
  final double? fuelConsumptionL100Km;
  final double? fuelPriceRub;
  final double? serviceCostRub;

  const VehicleProfileSnapshot({
    required this.userId,
    this.carId,
    this.carName,
    this.fuelConsumptionL100Km,
    this.fuelPriceRub,
    this.serviceCostRub,
  });

  factory VehicleProfileSnapshot.fromJson(Map<String, dynamic> json) {
    return VehicleProfileSnapshot(
      userId: json['user_id'] as String,
      carId: json['car_id'] as String?,
      carName: _cleanText(json['car_name']),
      fuelConsumptionL100Km: (json['fuel_consumption'] as num?)?.toDouble(),
      fuelPriceRub: (json['fuel_price_rub'] as num?)?.toDouble(),
      serviceCostRub: (json['service_cost_rub'] as num?)?.toDouble(),
    );
  }
}

String? _cleanText(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
