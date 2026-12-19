/// The backend's `ExtendedTripCalculationResult` (app/main.py:84), as it is
/// actually serialised by `POST /api/v1/telemetry/session`.
///
/// Every metric is nullable: a key the server did not send renders as
/// «нет данных», never as a silent zero.
class TripResult {
  final String sessionId;
  final double? costSavingsRub;
  final double? distanceKm;
  final double? durationSeconds;
  final int? smoothScore;
  final int? harshAccelCount;
  final int? harshBrakeCount;
  final int? roadAnomaliesCount;
  final double? trafficJamSeconds;
  final double? fuelSavedLiters;
  final double? fuelSavedRub;
  final double? rangeBonusKm;

  /// The server's own session status: `PROCESSED` (savings calculated and
  /// credited) or `RECORDED` (trip stored, no monetary result — e.g.
  /// `insufficient_observations`). `null` when the payload omitted it.
  final String? status;

  /// `true` = offline queued, not yet synced.
  final bool isPending;

  const TripResult({
    required this.sessionId,
    this.status,
    this.costSavingsRub,
    this.distanceKm,
    this.durationSeconds,
    this.smoothScore,
    this.harshAccelCount,
    this.harshBrakeCount,
    this.roadAnomaliesCount,
    this.trafficJamSeconds,
    this.fuelSavedLiters,
    this.fuelSavedRub,
    this.rangeBonusKm,
    this.isPending = false,
  });

  factory TripResult.fromJson(Map<String, dynamic> json) {
    return TripResult(
      sessionId: json['session_id'] is String ? json['session_id'] as String : '',
      status: json['status'] is String ? json['status'] as String : null,
      costSavingsRub: _double(json['cost_savings_rub']),
      distanceKm: _double(json['distance_km']),
      durationSeconds: _double(json['duration_seconds']),
      smoothScore: _double(json['smooth_score'])?.round(),
      harshAccelCount: _double(json['harsh_accel_count'])?.round(),
      harshBrakeCount: _double(json['harsh_brake_count'])?.round(),
      roadAnomaliesCount: _double(json['road_anomalies_count'])?.round(),
      trafficJamSeconds: _double(json['traffic_jam_seconds']),
      fuelSavedLiters: _double(json['fuel_saved_liters']),
      fuelSavedRub: _double(json['fuel_saved_rub']),
      rangeBonusKm: _double(json['range_bonus_km']),
    );
  }

  TripResult copyWith({bool? isPending}) {
    return TripResult(
      sessionId: sessionId,
      status: status,
      costSavingsRub: costSavingsRub,
      distanceKm: distanceKm,
      durationSeconds: durationSeconds,
      smoothScore: smoothScore,
      harshAccelCount: harshAccelCount,
      harshBrakeCount: harshBrakeCount,
      roadAnomaliesCount: roadAnomaliesCount,
      trafficJamSeconds: trafficJamSeconds,
      fuelSavedLiters: fuelSavedLiters,
      fuelSavedRub: fuelSavedRub,
      rangeBonusKm: rangeBonusKm,
      isPending: isPending ?? this.isPending,
    );
  }

  String get formattedDuration {
    final sec = durationSeconds;
    if (sec == null) return '—';
    final hours = (sec / 3600).toInt();
    final minutes = ((sec % 3600) / 60).toInt();
    return '$hours ч ${minutes.toString().padLeft(2, '0')} мин';
  }

  String get formattedDistance {
    final km = distanceKm;
    if (km == null) return '—';
    if (km < 1) return '${(km * 1000).toInt()} м';
    final formatted = km.toStringAsFixed(1).replaceAll(RegExp(r'\.0$'), '');
    return '$formatted км';
  }

  String get formattedSavings {
    final val = costSavingsRub;
    if (val == null) return '—';
    return '${val >= 0 ? '+' : ''}${val.toStringAsFixed(2)} ₽';
  }

  /// `null` when the server sent no traffic-jam figure.
  int? get idleMinutes {
    final seconds = trafficJamSeconds;
    return seconds == null ? null : (seconds / 60).round();
  }
}

double? _double(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value);
  return null;
}
