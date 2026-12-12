/// Analytics & Dashboard DTOs for /api/v1/users/* and /api/v1/vehicles/* endpoints

class DashboardResponse {
  final String userId;
  final String carId;
  final double fuelPriceRub;
  final double serviceCostRub;
  final double totalSavingsRub;
  final double monthSavingsRub;
  final int totalTrips;
  final double totalDistanceKm;
  final double? oilRemainingPercent;
  final String ghostTwinStatus;
  final String mathVersion;
  final String balanceProvenance;
  final String oilResourceStatus;
  final bool cpaRecommended;
  final String? cpaOfferText;
  final double rangeBankKm;
  final double totalFuelSavedLiters;
  final double? autonomyDaysExtended;

  const DashboardResponse({
    required this.userId,
    required this.carId,
    required this.fuelPriceRub,
    required this.serviceCostRub,
    required this.totalSavingsRub,
    required this.monthSavingsRub,
    required this.totalTrips,
    required this.totalDistanceKm,
    this.oilRemainingPercent,
    required this.ghostTwinStatus,
    required this.mathVersion,
    required this.balanceProvenance,
    required this.oilResourceStatus,
    required this.cpaRecommended,
    this.cpaOfferText,
    required this.rangeBankKm,
    required this.totalFuelSavedLiters,
    this.autonomyDaysExtended,
  });

  factory DashboardResponse.fromJson(Map<String, dynamic> json) {
    return DashboardResponse(
      userId: json['user_id'] as String,
      carId: json['car_id'] as String? ?? 'haval_jolion_15t_4wd',
      fuelPriceRub: (json['fuel_price_rub'] as num? ?? 72.40).toDouble(),
      serviceCostRub: (json['service_cost_rub'] as num? ?? 9500.0).toDouble(),
      totalSavingsRub: (json['total_savings_rub'] as num? ?? 0.0).toDouble(),
      monthSavingsRub: (json['month_savings_rub'] as num? ?? 0.0).toDouble(),
      totalTrips: json['total_trips'] as int? ?? 0,
      totalDistanceKm: (json['total_distance_km'] as num? ?? 0.0).toDouble(),
      oilRemainingPercent: (json['oil_remaining_percent'] as num?)?.toDouble(),
      ghostTwinStatus: json['ghost_twin_status'] as String? ?? 'базовый лихач',
      mathVersion: json['math_version'] as String,
      balanceProvenance: json['balance_provenance'] as String,
      oilResourceStatus: json['oil_resource_status'] as String,
      cpaRecommended: json['cpa_recommended'] as bool? ?? false,
      cpaOfferText: json['cpa_offer_text'] as String?,
      rangeBankKm: (json['range_bank_km'] as num? ?? 0.0).toDouble(),
      totalFuelSavedLiters: (json['total_fuel_saved_liters'] as num? ?? 0.0).toDouble(),
      autonomyDaysExtended: (json['autonomy_days_extended'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'user_id': userId,
      'car_id': carId,
      'fuel_price_rub': fuelPriceRub,
      'service_cost_rub': serviceCostRub,
      'total_savings_rub': totalSavingsRub,
      'month_savings_rub': monthSavingsRub,
      'total_trips': totalTrips,
      'total_distance_km': totalDistanceKm,
      if (oilRemainingPercent != null) 'oil_remaining_percent': oilRemainingPercent,
      'ghost_twin_status': ghostTwinStatus,
      'math_version': mathVersion,
      'balance_provenance': balanceProvenance,
      'oil_resource_status': oilResourceStatus,
      'cpa_recommended': cpaRecommended,
      if (cpaOfferText != null) 'cpa_offer_text': cpaOfferText,
      'range_bank_km': rangeBankKm,
      'total_fuel_saved_liters': totalFuelSavedLiters,
      if (autonomyDaysExtended != null) 'autonomy_days_extended': autonomyDaysExtended,
    };
  }
}

class TripSummaryItem {
  final String sessionId;
  final DateTime createdAt;
  final double durationSeconds;
  final double distanceKm;
  final double? totalSavingsRub;
  final double? oilWearPercent;

  const TripSummaryItem({
    required this.sessionId,
    required this.createdAt,
    required this.durationSeconds,
    required this.distanceKm,
    this.totalSavingsRub,
    this.oilWearPercent,
  });

  factory TripSummaryItem.fromJson(Map<String, dynamic> json) {
    return TripSummaryItem(
      sessionId: json['session_id'] as String,
      createdAt: DateTime.parse(json['created_at'] as String),
      durationSeconds: (json['duration_seconds'] as num).toDouble(),
      distanceKm: (json['distance_km'] as num).toDouble(),
      totalSavingsRub: (json['total_savings_rub'] as num?)?.toDouble(),
      oilWearPercent: (json['oil_wear_percent'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'session_id': sessionId,
      'created_at': createdAt.toIso8601String(),
      'duration_seconds': durationSeconds,
      'distance_km': distanceKm,
      if (totalSavingsRub != null) 'total_savings_rub': totalSavingsRub,
      if (oilWearPercent != null) 'oil_wear_percent': oilWearPercent,
    };
  }
}

class TripHistoryResponse {
  final String userId;
  final int totalTrips;
  final List<TripSummaryItem> trips;

  const TripHistoryResponse({
    required this.userId,
    required this.totalTrips,
    required this.trips,
  });

  factory TripHistoryResponse.fromJson(Map<String, dynamic> json) {
    return TripHistoryResponse(
      userId: json['user_id'] as String,
      totalTrips: json['total_trips'] as int,
      trips: (json['trips'] as List<dynamic>)
          .map((e) => TripSummaryItem.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'user_id': userId,
      'total_trips': totalTrips,
      'trips': trips.map((t) => t.toJson()).toList(),
    };
  }
}

class TripsPeriodSummaryMetrics {
  final int totalTrips;
  final double totalDistanceKm;
  final double totalDurationHours;
  final double totalSavingsRub;
  final double? totalOilWearPercent;
  final double avgSpeedKmh;
  final double avgIdleRatio;
  final double totalFuelSavedLiters;
  final double totalRangeBonusKm;
  final String balanceProvenance;

  const TripsPeriodSummaryMetrics({
    required this.totalTrips,
    required this.totalDistanceKm,
    required this.totalDurationHours,
    required this.totalSavingsRub,
    this.totalOilWearPercent,
    required this.avgSpeedKmh,
    required this.avgIdleRatio,
    required this.totalFuelSavedLiters,
    required this.totalRangeBonusKm,
    required this.balanceProvenance,
  });

  factory TripsPeriodSummaryMetrics.fromJson(Map<String, dynamic> json) {
    return TripsPeriodSummaryMetrics(
      totalTrips: json['total_trips'] as int,
      totalDistanceKm: (json['total_distance_km'] as num).toDouble(),
      totalDurationHours: (json['total_duration_hours'] as num).toDouble(),
      totalSavingsRub: (json['total_savings_rub'] as num).toDouble(),
      totalOilWearPercent: (json['total_oil_wear_percent'] as num?)?.toDouble(),
      avgSpeedKmh: (json['avg_speed_kmh'] as num).toDouble(),
      avgIdleRatio: (json['avg_idle_ratio'] as num).toDouble(),
      totalFuelSavedLiters: (json['total_fuel_saved_liters'] as num? ?? 0.0).toDouble(),
      totalRangeBonusKm: (json['total_range_bonus_km'] as num? ?? 0.0).toDouble(),
      balanceProvenance: json['balance_provenance'] as String,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'total_trips': totalTrips,
      'total_distance_km': totalDistanceKm,
      'total_duration_hours': totalDurationHours,
      'total_savings_rub': totalSavingsRub,
      if (totalOilWearPercent != null) 'total_oil_wear_percent': totalOilWearPercent,
      'avg_speed_kmh': avgSpeedKmh,
      'avg_idle_ratio': avgIdleRatio,
      'total_fuel_saved_liters': totalFuelSavedLiters,
      'total_range_bonus_km': totalRangeBonusKm,
      'balance_provenance': balanceProvenance,
    };
  }
}

class TripPeriodItem {
  final String sessionId;
  final DateTime createdAt;
  final double durationSeconds;
  final double distanceKm;
  final double idleRatio;
  final double? oilWearPercent;
  final double? totalSavingsRub;
  final double? fuelSavedLiters;
  final double? rangeBonusKm;
  final int? smoothScore;
  final int roadAnomaliesCount;
  final int? harshAccelCount;
  final int? harshBrakeCount;
  final double? rushCostRub;
  final int? hardAccelCount;
  final int? hardBrakeCount;
  final int bumpCount;
  final int idleMinutes;
  final Map<String, dynamic>? captureQuality;
  final Map<String, dynamic>? mathStatus;

  const TripPeriodItem({
    required this.sessionId,
    required this.createdAt,
    required this.durationSeconds,
    required this.distanceKm,
    required this.idleRatio,
    this.oilWearPercent,
    this.totalSavingsRub,
    this.fuelSavedLiters,
    this.rangeBonusKm,
    this.smoothScore,
    required this.roadAnomaliesCount,
    this.harshAccelCount,
    this.harshBrakeCount,
    this.rushCostRub,
    this.hardAccelCount,
    this.hardBrakeCount,
    required this.bumpCount,
    required this.idleMinutes,
    this.captureQuality,
    this.mathStatus,
  });

  factory TripPeriodItem.fromJson(Map<String, dynamic> json) {
    return TripPeriodItem(
      sessionId: json['session_id'] as String,
      createdAt: DateTime.parse(json['created_at'] as String),
      durationSeconds: (json['duration_seconds'] as num).toDouble(),
      distanceKm: (json['distance_km'] as num).toDouble(),
      idleRatio: (json['idle_ratio'] as num).toDouble(),
      oilWearPercent: (json['oil_wear_percent'] as num?)?.toDouble(),
      totalSavingsRub: (json['total_savings_rub'] as num?)?.toDouble(),
      fuelSavedLiters: (json['fuel_saved_liters'] as num?)?.toDouble(),
      rangeBonusKm: (json['range_bonus_km'] as num?)?.toDouble(),
      smoothScore: json['smooth_score'] as int?,
      roadAnomaliesCount: json['road_anomalies_count'] as int? ?? 0,
      harshAccelCount: json['harsh_accel_count'] as int?,
      harshBrakeCount: json['harsh_brake_count'] as int?,
      rushCostRub: (json['rush_cost_rub'] as num?)?.toDouble(),
      hardAccelCount: json['hard_accel_count'] as int?,
      hardBrakeCount: json['hard_brake_count'] as int?,
      bumpCount: json['bumps_count'] as int? ?? 0,
      idleMinutes: json['idle_minutes'] as int? ?? 0,
      captureQuality: json['capture_quality'] as Map<String, dynamic>?,
      mathStatus: json['math_status'] as Map<String, dynamic>?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'session_id': sessionId,
      'created_at': createdAt.toIso8601String(),
      'duration_seconds': durationSeconds,
      'distance_km': distanceKm,
      'idle_ratio': idleRatio,
      if (oilWearPercent != null) 'oil_wear_percent': oilWearPercent,
      if (totalSavingsRub != null) 'total_savings_rub': totalSavingsRub,
      if (fuelSavedLiters != null) 'fuel_saved_liters': fuelSavedLiters,
      if (rangeBonusKm != null) 'range_bonus_km': rangeBonusKm,
      if (smoothScore != null) 'smooth_score': smoothScore,
      'road_anomalies_count': roadAnomaliesCount,
      if (harshAccelCount != null) 'harsh_accel_count': harshAccelCount,
      if (harshBrakeCount != null) 'harsh_brake_count': harshBrakeCount,
      if (rushCostRub != null) 'rush_cost_rub': rushCostRub,
      if (hardAccelCount != null) 'hard_accel_count': hardAccelCount,
      if (hardBrakeCount != null) 'hard_brake_count': hardBrakeCount,
      'bumps_count': bumpCount,
      'idle_minutes': idleMinutes,
      if (captureQuality != null) 'capture_quality': captureQuality,
      if (mathStatus != null) 'math_status': mathStatus,
    };
  }
}

class PeriodAnalyticsResponse {
  final String userId;
  final DateTime startDate;
  final DateTime endDate;
  final TripsPeriodSummaryMetrics summary;
  final List<TripPeriodItem> trips;
  final int limit;
  final int offset;

  const PeriodAnalyticsResponse({
    required this.userId,
    required this.startDate,
    required this.endDate,
    required this.summary,
    required this.trips,
    required this.limit,
    required this.offset,
  });

  factory PeriodAnalyticsResponse.fromJson(Map<String, dynamic> json) {
    return PeriodAnalyticsResponse(
      userId: json['user_id'] as String,
      startDate: DateTime.parse(json['start_date'] as String),
      endDate: DateTime.parse(json['end_date'] as String),
      summary: TripsPeriodSummaryMetrics.fromJson(json['summary'] as Map<String, dynamic>),
      trips: (json['trips'] as List<dynamic>)
          .map((e) => TripPeriodItem.fromJson(e as Map<String, dynamic>))
          .toList(),
      limit: json['limit'] as int? ?? 200,
      offset: json['offset'] as int? ?? 0,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'user_id': userId,
      'start_date': startDate.toIso8601String(),
      'end_date': endDate.toIso8601String(),
      'summary': summary.toJson(),
      'trips': trips.map((t) => t.toJson()).toList(),
      'limit': limit,
      'offset': offset,
    };
  }
}

class VehicleCatalogItem {
  final String id;
  final String makeId;
  final String modelId;
  final String make;
  final String model;
  final String bodyType;
  final String trim;
  final String badgeName;
  final String fullName;
  final double baseCityFuelRateL100km;
  final String fuelRateSource;
  final double curbWeightKg;
  final double engineDisplacementL;
  final String drivetrainType;
  final String transmissionType;
  final double oilCapacityL;
  final String oilGrade;
  final String oilSpec;
  final String recommendedOilBrand;

  const VehicleCatalogItem({
    required this.id,
    required this.makeId,
    required this.modelId,
    required this.make,
    required this.model,
    required this.bodyType,
    required this.trim,
    required this.badgeName,
    required this.fullName,
    required this.baseCityFuelRateL100km,
    required this.fuelRateSource,
    required this.curbWeightKg,
    required this.engineDisplacementL,
    required this.drivetrainType,
    required this.transmissionType,
    required this.oilCapacityL,
    required this.oilGrade,
    required this.oilSpec,
    required this.recommendedOilBrand,
  });

  factory VehicleCatalogItem.fromJson(Map<String, dynamic> json) {
    return VehicleCatalogItem(
      id: json['id'] as String,
      makeId: json['make_id'] as String,
      modelId: json['model_id'] as String,
      make: json['make'] as String,
      model: json['model'] as String,
      bodyType: json['body_type'] as String,
      trim: json['trim'] as String,
      badgeName: json['badge_name'] as String,
      fullName: json['full_name'] as String,
      baseCityFuelRateL100km: (json['base_city_fuel_rate_l100km'] as num).toDouble(),
      fuelRateSource: json['fuel_rate_source'] as String,
      curbWeightKg: (json['curb_weight_kg'] as num).toDouble(),
      engineDisplacementL: (json['engine_displacement_l'] as num).toDouble(),
      drivetrainType: json['drivetrain_type'] as String,
      transmissionType: json['transmission_type'] as String,
      oilCapacityL: (json['oil_capacity_l'] as num).toDouble(),
      oilGrade: json['oil_grade'] as String,
      oilSpec: json['oil_spec'] as String,
      recommendedOilBrand: json['recommended_oil_brand'] as String,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'make_id': makeId,
      'model_id': modelId,
      'make': make,
      'model': model,
      'body_type': bodyType,
      'trim': trim,
      'badge_name': badgeName,
      'full_name': fullName,
      'base_city_fuel_rate_l100km': baseCityFuelRateL100km,
      'fuel_rate_source': fuelRateSource,
      'curb_weight_kg': curbWeightKg,
      'engine_displacement_l': engineDisplacementL,
      'drivetrain_type': drivetrainType,
      'transmission_type': transmissionType,
      'oil_capacity_l': oilCapacityL,
      'oil_grade': oilGrade,
      'oil_spec': oilSpec,
      'recommended_oil_brand': recommendedOilBrand,
    };
  }
}

class VehicleCatalogResponse {
  final List<VehicleCatalogItem> catalog;
  final int total;

  const VehicleCatalogResponse({
    required this.catalog,
    required this.total,
  });

  factory VehicleCatalogResponse.fromJson(Map<String, dynamic> json) {
    return VehicleCatalogResponse(
      catalog: (json['catalog'] as List<dynamic>)
          .map((e) => VehicleCatalogItem.fromJson(e as Map<String, dynamic>))
          .toList(),
      total: json['total'] as int,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'catalog': catalog.map((c) => c.toJson()).toList(),
      'total': total,
    };
  }
}

class UserMeResponse {
  final String userId;
  final String carId;
  final double fuelPriceRub;
  final double serviceCostRub;
  final double rangeBankKm;
  final double totalSavingsRub;
  final int totalTrips;
  final double totalDistanceKm;

  const UserMeResponse({
    required this.userId,
    required this.carId,
    required this.fuelPriceRub,
    required this.serviceCostRub,
    required this.rangeBankKm,
    required this.totalSavingsRub,
    required this.totalTrips,
    required this.totalDistanceKm,
  });

  factory UserMeResponse.fromJson(Map<String, dynamic> json) {
    return UserMeResponse(
      userId: json['user_id'] as String,
      carId: json['car_id'] as String,
      fuelPriceRub: (json['fuel_price_rub'] as num).toDouble(),
      serviceCostRub: (json['service_cost_rub'] as num).toDouble(),
      rangeBankKm: (json['range_bank_km'] as num).toDouble(),
      totalSavingsRub: (json['total_savings_rub'] as num).toDouble(),
      totalTrips: json['total_trips'] as int,
      totalDistanceKm: (json['total_distance_km'] as num).toDouble(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'user_id': userId,
      'car_id': carId,
      'fuel_price_rub': fuelPriceRub,
      'service_cost_rub': serviceCostRub,
      'range_bank_km': rangeBankKm,
      'total_savings_rub': totalSavingsRub,
      'total_trips': totalTrips,
      'total_distance_km': totalDistanceKm,
    };
  }
}

class ProfileUpdateRequest {
  final String? carName;
  final String? carId;
  final double? fuelPriceRub;
  final double? serviceCostRub;
  final double? currentOilWearPercent;
  final String? name;
  final double? fuelConsumption;

  const ProfileUpdateRequest({
    this.carName,
    this.carId,
    this.fuelPriceRub,
    this.serviceCostRub,
    this.currentOilWearPercent,
    this.name,
    this.fuelConsumption,
  });

  factory ProfileUpdateRequest.fromJson(Map<String, dynamic> json) {
    return ProfileUpdateRequest(
      carName: json['car_name'] as String?,
      carId: json['car_id'] as String?,
      fuelPriceRub: (json['fuel_price_rub'] as num?)?.toDouble(),
      serviceCostRub: (json['service_cost_rub'] as num?)?.toDouble(),
      currentOilWearPercent: (json['current_oil_wear_percent'] as num?)?.toDouble(),
      name: json['name'] as String?,
      fuelConsumption: (json['fuel_consumption'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (carName != null) 'car_name': carName,
      if (carId != null) 'car_id': carId,
      if (fuelPriceRub != null) 'fuel_price_rub': fuelPriceRub,
      if (serviceCostRub != null) 'service_cost_rub': serviceCostRub,
      if (currentOilWearPercent != null) 'current_oil_wear_percent': currentOilWearPercent,
      if (name != null) 'name': name,
      if (fuelConsumption != null) 'fuel_consumption': fuelConsumption,
    };
  }
}

class ProfileUpdateResponse {
  final String status;
  final String userId;
  final String carId;
  final double fuelPriceRub;
  final double serviceCostRub;

  const ProfileUpdateResponse({
    required this.status,
    required this.userId,
    required this.carId,
    required this.fuelPriceRub,
    required this.serviceCostRub,
  });

  factory ProfileUpdateResponse.fromJson(Map<String, dynamic> json) {
    return ProfileUpdateResponse(
      status: json['status'] as String,
      userId: json['user_id'] as String,
      carId: json['car_id'] as String,
      fuelPriceRub: (json['fuel_price_rub'] as num).toDouble(),
      serviceCostRub: (json['service_cost_rub'] as num).toDouble(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'status': status,
      'user_id': userId,
      'car_id': carId,
      'fuel_price_rub': fuelPriceRub,
      'service_cost_rub': serviceCostRub,
    };
  }
}

class TelemetrySessionResult {
  final String sessionId;
  final double durationSeconds;
  final double distanceKm;
  final double? oilWearPercent;
  final double? costSavingsRub;
  final String status;
  final int? smoothScore;
  final int roadAnomaliesCount;
  final int? harshAccelCount;
  final int? harshBrakeCount;
  final double trafficJamSeconds;
  final double? fuelSavedLiters;
  final double? fuelSavedRub;
  final double? oilSavedRub;
  final double? rangeBonusKm;
  final double? autonomyDaysExtended;
  final bool? throttleHuntingDetected;
  final double? rushCostRub;
  final double? basePotentialRub;
  final Map<String, dynamic>? metrics;

  const TelemetrySessionResult({
    required this.sessionId,
    required this.durationSeconds,
    required this.distanceKm,
    this.oilWearPercent,
    this.costSavingsRub,
    required this.status,
    this.smoothScore,
    required this.roadAnomaliesCount,
    this.harshAccelCount,
    this.harshBrakeCount,
    required this.trafficJamSeconds,
    this.fuelSavedLiters,
    this.fuelSavedRub,
    this.oilSavedRub,
    this.rangeBonusKm,
    this.autonomyDaysExtended,
    this.throttleHuntingDetected,
    this.rushCostRub,
    this.basePotentialRub,
    this.metrics,
  });

  factory TelemetrySessionResult.fromJson(Map<String, dynamic> json) {
    return TelemetrySessionResult(
      sessionId: json['session_id'] as String,
      durationSeconds: (json['duration_seconds'] as num).toDouble(),
      distanceKm: (json['distance_km'] as num).toDouble(),
      oilWearPercent: (json['oil_wear_percent'] as num?)?.toDouble(),
      costSavingsRub: (json['cost_savings_rub'] as num?)?.toDouble(),
      status: json['status'] as String? ?? 'PROCESSED',
      smoothScore: json['smooth_score'] as int?,
      roadAnomaliesCount: json['road_anomalies_count'] as int? ?? 0,
      harshAccelCount: json['harsh_accel_count'] as int?,
      harshBrakeCount: json['harsh_brake_count'] as int?,
      trafficJamSeconds: (json['traffic_jam_seconds'] as num? ?? 0.0).toDouble(),
      fuelSavedLiters: (json['fuel_saved_liters'] as num?)?.toDouble(),
      fuelSavedRub: (json['fuel_saved_rub'] as num?)?.toDouble(),
      oilSavedRub: (json['oil_saved_rub'] as num?)?.toDouble(),
      rangeBonusKm: (json['range_bonus_km'] as num?)?.toDouble(),
      autonomyDaysExtended: (json['autonomy_days_extended'] as num?)?.toDouble(),
      throttleHuntingDetected: json['throttle_hunting_detected'] as bool?,
      rushCostRub: (json['rush_cost_rub'] as num?)?.toDouble(),
      basePotentialRub: (json['base_potential_rub'] as num?)?.toDouble(),
      metrics: json['metrics'] != null ? Map<String, dynamic>.from(json['metrics'] as Map) : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'session_id': sessionId,
      'duration_seconds': durationSeconds,
      'distance_km': distanceKm,
      if (oilWearPercent != null) 'oil_wear_percent': oilWearPercent,
      if (costSavingsRub != null) 'cost_savings_rub': costSavingsRub,
      'status': status,
      if (smoothScore != null) 'smooth_score': smoothScore,
      'road_anomalies_count': roadAnomaliesCount,
      if (harshAccelCount != null) 'harsh_accel_count': harshAccelCount,
      if (harshBrakeCount != null) 'harsh_brake_count': harshBrakeCount,
      'traffic_jam_seconds': trafficJamSeconds,
      if (fuelSavedLiters != null) 'fuel_saved_liters': fuelSavedLiters,
      if (fuelSavedRub != null) 'fuel_saved_rub': fuelSavedRub,
      if (oilSavedRub != null) 'oil_saved_rub': oilSavedRub,
      if (rangeBonusKm != null) 'range_bonus_km': rangeBonusKm,
      if (autonomyDaysExtended != null) 'autonomy_days_extended': autonomyDaysExtended,
      if (throttleHuntingDetected != null) 'throttle_hunting_detected': throttleHuntingDetected,
      if (rushCostRub != null) 'rush_cost_rub': rushCostRub,
      if (basePotentialRub != null) 'base_potential_rub': basePotentialRub,
      if (metrics != null) 'metrics': metrics,
    };
  }
}
