/// Dashboard and analytics models from backend responses

/// Trip summary (from /api/v1/users/{id}/analytics/period)
class TripSummary {
  final String sessionId;
  final DateTime createdAt;
  final double durationSeconds;
  final double distanceKm;
  final double? totalSavingsRub;
  final double? fuelSavedLiters;
  final double? rangeBonusKm;
  final int? smoothScore;
  final int roadAnomaliesCount;
  final int? harshAccelCount;
  final int? harshBrakeCount;
  final double trafficJamSeconds;
  final double? idleRatio;
  final Map<String, dynamic>? captureQuality;

  const TripSummary({
    required this.sessionId,
    required this.createdAt,
    required this.durationSeconds,
    required this.distanceKm,
    this.totalSavingsRub,
    this.fuelSavedLiters,
    this.rangeBonusKm,
    this.smoothScore,
    required this.roadAnomaliesCount,
    this.harshAccelCount,
    this.harshBrakeCount,
    required this.trafficJamSeconds,
    this.idleRatio,
    this.captureQuality,
  });

  factory TripSummary.fromJson(Map<String, dynamic> json) {
    return TripSummary(
      sessionId: json['session_id'] ?? json['id'] ?? '',
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at'] as String)
          : DateTime.now(),
      durationSeconds: (json['duration_seconds'] as num?)?.toDouble() ?? 0,
      distanceKm: (json['distance_km'] as num?)?.toDouble() ?? 0,
      totalSavingsRub: (json['total_savings_rub'] as num?)?.toDouble(),
      fuelSavedLiters: (json['fuel_saved_liters'] as num?)?.toDouble(),
      rangeBonusKm: (json['range_bonus_km'] as num?)?.toDouble(),
      smoothScore: json['smooth_score'] as int?,
      roadAnomaliesCount: (json['road_anomalies_count'] as int?) ?? 0,
      harshAccelCount: json['harsh_accel_count'] as int?,
      harshBrakeCount: json['harsh_brake_count'] as int?,
      trafficJamSeconds: (json['traffic_jam_seconds'] as num?)?.toDouble() ?? 0,
      idleRatio: (json['idle_ratio'] as num?)?.toDouble(),
      captureQuality: json['capture_quality'] as Map<String, dynamic>?,
    );
  }

  int get idleMinutes => (trafficJamSeconds / 60).toInt();

  String get formattedDuration {
    final hours = (durationSeconds / 3600).toInt();
    final minutes = ((durationSeconds % 3600) / 60).toInt();
    return '$hours ч ${minutes.toString().padLeft(2, '0')} мин';
  }

  String get formattedDistance {
    if (distanceKm < 1) {
      return '${(distanceKm * 1000).toInt()} м';
    }
    final formatted = distanceKm.toStringAsFixed(1).replaceAll(RegExp(r'\.0$'), '');
    return '$formatted км';
  }
}

/// Period analytics summary (from /api/v1/users/{id}/analytics/period summary)
class AnalyticsPeriodSummary {
  final int totalTrips;
  final double totalDistanceKm;
  final double totalDurationHours;
  final double totalSavingsRub;
  final double? totalOilWearPercent;
  final double avgSpeedKmh;
  final double avgIdleRatio;
  final double totalFuelSavedLiters;
  final double totalRangeBonusKm;

  const AnalyticsPeriodSummary({
    required this.totalTrips,
    required this.totalDistanceKm,
    required this.totalDurationHours,
    required this.totalSavingsRub,
    this.totalOilWearPercent,
    required this.avgSpeedKmh,
    required this.avgIdleRatio,
    required this.totalFuelSavedLiters,
    required this.totalRangeBonusKm,
  });

  factory AnalyticsPeriodSummary.fromJson(Map<String, dynamic> json) {
    return AnalyticsPeriodSummary(
      totalTrips: (json['total_trips'] as int?) ?? 0,
      totalDistanceKm: (json['total_distance_km'] as num?)?.toDouble() ?? 0,
      totalDurationHours: (json['total_duration_hours'] as num?)?.toDouble() ?? 0,
      totalSavingsRub: (json['total_savings_rub'] as num?)?.toDouble() ?? 0,
      totalOilWearPercent: (json['total_oil_wear_percent'] as num?)?.toDouble(),
      avgSpeedKmh: (json['avg_speed_kmh'] as num?)?.toDouble() ?? 0,
      avgIdleRatio: (json['avg_idle_ratio'] as num?)?.toDouble() ?? 0,
      totalFuelSavedLiters:
          (json['total_fuel_saved_liters'] as num?)?.toDouble() ?? 0,
      totalRangeBonusKm:
          (json['total_range_bonus_km'] as num?)?.toDouble() ?? 0,
    );
  }
}

/// Dashboard data (from /api/v1/users/{id}/dashboard)
class Dashboard {
  final String userId;
  final String? carId;
  final double? fuelPriceRub;
  final double totalSavingsRub;
  final int totalTrips;
  final double totalDistanceKm;
  final double? monthSavingsRub;
  final String? ghostTwinStatus;

  const Dashboard({
    required this.userId,
    this.carId,
    this.fuelPriceRub,
    required this.totalSavingsRub,
    required this.totalTrips,
    required this.totalDistanceKm,
    this.monthSavingsRub,
    this.ghostTwinStatus,
  });

  factory Dashboard.fromJson(Map<String, dynamic> json) {
    return Dashboard(
      userId: json['user_id'] ?? '',
      carId: json['car_id'] as String?,
      fuelPriceRub: (json['fuel_price_rub'] as num?)?.toDouble(),
      totalSavingsRub: (json['total_savings_rub'] as num?)?.toDouble() ?? 0,
      totalTrips: (json['total_trips'] as int?) ?? 0,
      totalDistanceKm:
          (json['total_distance_km'] as num?)?.toDouble() ?? 0,
      monthSavingsRub: (json['month_savings_rub'] as num?)?.toDouble(),
      ghostTwinStatus: json['ghost_twin_status'] as String?,
    );
  }

  String get ghostStatusLabel {
    final status = ghostTwinStatus;
    if (status == null) return 'базовый лихач';
    if (status.toLowerCase().contains('базовый')) return 'базовый лихач';
    return status;
  }

  String get formattedTotalSavings {
    return '${totalSavingsRub >= 0 ? '+' : ''}${totalSavingsRub.toStringAsFixed(2)} ₽';
  }
}
