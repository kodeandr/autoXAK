/// Post-trip result model from /api/v1/telemetry/session response
class TripResult {
  final String sessionId;
  final double? costSavingsRub;
  final double? distanceKm;
  final double? durationSeconds;
  final int? smoothScore;
  final int? harshAccelCount;
  final int? harshBrakeCount;
  final int roadAnomaliesCount;
  final double trafficJamSeconds;
  final bool isPending; // true = offline queued, not yet synced

  const TripResult({
    required this.sessionId,
    this.costSavingsRub,
    this.distanceKm,
    this.durationSeconds,
    this.smoothScore,
    this.harshAccelCount,
    this.harshBrakeCount,
    required this.roadAnomaliesCount,
    required this.trafficJamSeconds,
    required this.isPending,
  });

  factory TripResult.fromJson(Map<String, dynamic> json) {
    return TripResult(
      sessionId: json['session_id'] ?? '',
      costSavingsRub: (json['cost_savings_rub'] as num?)?.toDouble(),
      distanceKm: (json['distance_km'] as num?)?.toDouble(),
      durationSeconds: (json['duration_seconds'] as num?)?.toDouble(),
      smoothScore: json['smooth_score'] as int?,
      harshAccelCount: json['harsh_accel_count'] as int?,
      harshBrakeCount: json['harsh_brake_count'] as int?,
      roadAnomaliesCount: (json['road_anomalies_count'] as int?) ?? 0,
      trafficJamSeconds: (json['traffic_jam_seconds'] as num?)?.toDouble() ?? 0,
      isPending: false,
    );
  }

  TripResult copyWith({bool? isPending}) {
    return TripResult(
      sessionId: sessionId,
      costSavingsRub: costSavingsRub,
      distanceKm: distanceKm,
      durationSeconds: durationSeconds,
      smoothScore: smoothScore,
      harshAccelCount: harshAccelCount,
      harshBrakeCount: harshBrakeCount,
      roadAnomaliesCount: roadAnomaliesCount,
      trafficJamSeconds: trafficJamSeconds,
      isPending: isPending ?? this.isPending,
    );
  }

  String get formattedDuration {
    if (durationSeconds == null) return '0 ч 00 мин';
    final sec = durationSeconds!;
    final hours = (sec / 3600).toInt();
    final minutes = ((sec % 3600) / 60).toInt();
    return '$hours ч ${minutes.toString().padLeft(2, '0')} мин';
  }

  String get formattedDistance {
    if (distanceKm == null) return '0 км';
    final km = distanceKm!;
    if (km < 1) return '${(km * 1000).toInt()} м';
    final formatted = km.toStringAsFixed(1).replaceAll(RegExp(r'\.0$'), '');
    return '$formatted км';
  }

  String get formattedSavings {
    if (costSavingsRub == null) return '—';
    final val = costSavingsRub!;
    return '${val >= 0 ? '+' : ''}${val.toStringAsFixed(2)} ₽';
  }

  int get idleMinutes => (trafficJamSeconds / 60).toInt();
}
