/// Trip and analytics models
class TripSummary {
  final String id;
  final double savings;
  final DateTime date;
  final int durationSeconds;
  final double distanceKm;
  final int harshStarts;
  final int harshBrakes;
  final int idleSeconds;
  final int bumpCount;
  final double smoothnessScore;
  final String syncStatus;

  const TripSummary({
    required this.id,
    required this.savings,
    required this.date,
    required this.durationSeconds,
    required this.distanceKm,
    required this.harshStarts,
    required this.harshBrakes,
    required this.idleSeconds,
    required this.bumpCount,
    required this.smoothnessScore,
    required this.syncStatus,
  });

  factory TripSummary.fromJson(Map<String, dynamic> json) {
    return TripSummary(
      id: json['id'] as String? ?? '',
      savings: (json['savings'] as num?)?.toDouble() ?? 0.0,
      date: DateTime.parse(json['date'] as String? ?? '2024-01-01'),
      durationSeconds: json['duration_seconds'] as int? ?? 0,
      distanceKm: (json['distance_km'] as num?)?.toDouble() ?? 0.0,
      harshStarts: json['harsh_starts'] as int? ?? 0,
      harshBrakes: json['harsh_brakes'] as int? ?? 0,
      idleSeconds: json['idle_seconds'] as int? ?? 0,
      bumpCount: json['bump_count'] as int? ?? 0,
      smoothnessScore: (json['smoothness_score'] as num?)?.toDouble() ?? 0.0,
      syncStatus: json['sync_status'] as String? ?? 'synced',
    );
  }
}

class AnalyticsData {
  final double totalSavings;
  final int totalTrips;
  final List<TripSummary> trips;
  final int offlineQueueCount;

  const AnalyticsData({
    required this.totalSavings,
    required this.totalTrips,
    required this.trips,
    required this.offlineQueueCount,
  });

  factory AnalyticsData.empty() {
    return const AnalyticsData(
      totalSavings: 0.0,
      totalTrips: 0,
      trips: [],
      offlineQueueCount: 0,
    );
  }
}
