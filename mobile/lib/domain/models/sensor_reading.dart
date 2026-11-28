/// Sensor data models matching backend schemas from app/schemas/recordings.py
/// and app/models/telemetry.py
import 'package:freezed_annotation/freezed_annotation.dart';

part 'sensor_reading.freezed.dart';
part 'sensor_reading.g.dart';

/// GPS point (1 Hz nominal)
/// Matches app/schemas/recordings.py:GPSPoint
@freezed
class GpsPoint with _$GpsPoint {
  const factory GpsPoint({
    required int timestampMs,
    required double latitude,
    required double longitude,
    double? speedMps,
    double? accuracyM,
    required String speedSource, // "gps", "derived", "missing"
    double? altitudeM,
    double? altitudeAccuracyM,
    double? headingDeg,
    double? speedAccuracyMps,
  }) = _GpsPoint;

  factory GpsPoint.fromJson(Map<String, dynamic> json) =>
      _$GpsPointFromJson(json);
}

/// Motion point (50 Hz nominal)
/// Matches app/schemas/recordings.py:MotionPoint
@freezed
class MotionPoint with _$MotionPoint {
  const factory MotionPoint({
    required int timestampMs,
    double? eventTimestampMs,
    double? ax, // m/s² (includes gravity)
    double? ay,
    double? az,
    double? gx, // degrees/s
    double? gy,
    double? gz,
    required bool accelerationIncludesGravity,
    double? intervalMs,
  }) = _MotionPoint;

  factory MotionPoint.fromJson(Map<String, dynamic> json) =>
      _$MotionPointFromJson(json);
}

/// Legacy telemetry point (from /api/v1/telemetry/session)
/// Matches app/models/telemetry.py:TelemetryPoint
@freezed
class TelemetryPoint with _$TelemetryPoint {
  const factory TelemetryPoint({
    required double t, // seconds since trip start
    double? ax,
    double? ay,
    double? az,
    double? gx,
    double? gy,
    double? gz,
    double? speed,
    double? lat,
    double? lon,
  }) = _TelemetryPoint;

  factory TelemetryPoint.fromJson(Map<String, dynamic> json) =>
      _$TelemetryPointFromJson(json);
}

/// Vehicle recording context
@freezed
class RecordingVehicle with _$RecordingVehicle {
  const factory RecordingVehicle({
    required String userId,
    required String vehicleId,
    String? make,
    String? model,
    int? year,
    String? transmission,
    String? fuelType, // "gasoline", "diesel", "unknown"
    double? massKg,
    double? displacementL,
    bool? turbo,
    required int createdAt, // ms since epoch
    required int updatedAt,
  }) = _RecordingVehicle;

  factory RecordingVehicle.fromJson(Map<String, dynamic> json) =>
      _$RecordingVehicleFromJson(json);
}

/// Active trip metadata (single recording session)
@freezed
class ActiveTrip with _$ActiveTrip {
  const factory ActiveTrip({
    required String sessionId,
    required String userId,
    required String carId,
    required int startedAtMs, // monotonic elapsed ms (trip start)
    required int startedAtWallMs, // wall clock ms (for pause detection)
    @Default(0) int accumulatedActiveMs,
    required int lastCheckpointMs,
    @Default(0.0) double liveDistanceKm,
    @Default(0) int liveHarshStarts,
    @Default(0) int liveHarshBrakes,
    @Default(0) int liveBumpsCount,
    required int createdAt,
  }) = _ActiveTrip;

  factory ActiveTrip.fromJson(Map<String, dynamic> json) =>
      _$ActiveTripFromJson(json);
}

/// Immutable telemetry chunk (append-only)
@freezed
class ActiveTripChunk with _$ActiveTripChunk {
  const factory ActiveTripChunk({
    required String sessionId,
    required int sequence,
    required String telemetryStream, // JSON array of TelemetryPoint
    required String gpsSamples, // JSON array of GPSPoint
    required String motionSamples, // JSON array of MotionPoint
    required int minTimestampMs,
    required int maxTimestampMs,
    required int pointCount,
    required int createdAt,
  }) = _ActiveTripChunk;

  factory ActiveTripChunk.fromJson(Map<String, dynamic> json) =>
      _$ActiveTripChunkFromJson(json);
}

/// Completed trip awaiting upload (pending sync)
@freezed
class PendingTrip with _$PendingTrip {
  const factory PendingTrip({
    required String sessionId,
    required String userId,
    required String carId,
    required int startedAtMs,
    required int endedAtMs,
    required int createdAt,
    String? telemetryStream, // JSON for v1 endpoint
    String? gpsSamples,
    String? motionSamples,
    required String endReason, // "user", "interrupted", "duration_limit"
    required String status, // "PENDING", "UPLOADING", "SYNCED", "FAILED_PERMANENT"
    @Default(0) int uploadAttempts,
    String? lastError,
    int? lastAttemptAt,
    String? serverResult, // JSON of ExtendedTripCalculationResult
  }) = _PendingTrip;

  factory PendingTrip.fromJson(Map<String, dynamic> json) =>
      _$PendingTripFromJson(json);
}

/// v2 API chunk for chunked upload
@freezed
class PendingChunk with _$PendingChunk {
  const factory PendingChunk({
    required String sessionId,
    required int sequence,
    required String payloadHash, // SHA-256 of {gps, motion}
    String? gpsSamples,
    String? motionSamples,
    int? minTimestampMs,
    int? maxTimestampMs,
    required int createdAt,
    @Default("PENDING") String status, // "PENDING", "UPLOADED", "ACKNOWLEDGED"
  }) = _PendingChunk;

  factory PendingChunk.fromJson(Map<String, dynamic> json) =>
      _$PendingChunkFromJson(json);
}
