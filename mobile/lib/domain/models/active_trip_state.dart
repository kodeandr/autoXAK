/// In-memory state of the active recording session
class ActiveTripState {
  final String sessionId;
  final String userId;
  final String carId;
  final int startedAtMs;
  final double activeTripTimeSec;
  final double distanceKm;
  final int harshStarts;
  final int harshBrakes;
  final int bumpsCount;
  final int smoothScore;
  final double? liveEstimateRub;
  final String gpsStatus;  // 'searching', 'connected', 'inaccurate', 'denied', 'unsupported'
  final String glowState;  // 'green', 'yellow', 'red'

  const ActiveTripState({
    required this.sessionId,
    required this.userId,
    required this.carId,
    required this.startedAtMs,
    required this.activeTripTimeSec,
    required this.distanceKm,
    required this.harshStarts,
    required this.harshBrakes,
    required this.bumpsCount,
    required this.smoothScore,
    this.liveEstimateRub,
    required this.gpsStatus,
    required this.glowState,
  });

  ActiveTripState copyWith({
    double? activeTripTimeSec,
    double? distanceKm,
    int? harshStarts,
    int? harshBrakes,
    int? bumpsCount,
    int? smoothScore,
    double? liveEstimateRub,
    String? gpsStatus,
    String? glowState,
  }) {
    return ActiveTripState(
      sessionId: sessionId,
      userId: userId,
      carId: carId,
      startedAtMs: startedAtMs,
      activeTripTimeSec: activeTripTimeSec ?? this.activeTripTimeSec,
      distanceKm: distanceKm ?? this.distanceKm,
      harshStarts: harshStarts ?? this.harshStarts,
      harshBrakes: harshBrakes ?? this.harshBrakes,
      bumpsCount: bumpsCount ?? this.bumpsCount,
      smoothScore: smoothScore ?? this.smoothScore,
      liveEstimateRub: liveEstimateRub ?? this.liveEstimateRub,
      gpsStatus: gpsStatus ?? this.gpsStatus,
      glowState: glowState ?? this.glowState,
    );
  }
}
