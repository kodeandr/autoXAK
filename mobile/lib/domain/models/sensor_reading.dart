/// Sensor data models matching backend schemas from app/schemas/recordings.py
/// and app/models/telemetry.py — plain Dart, no codegen required.
library;

/// GPS point (1 Hz nominal).
/// Matches app/schemas/recordings.py:GPSPoint
class GpsPoint {
  final int timestampMs;
  final double latitude;
  final double longitude;
  final double? speedMps;
  final double? accuracyM;
  final String speedSource; // "gps", "derived", "missing"
  final double? altitudeM;
  final double? altitudeAccuracyM;
  final double? headingDeg;
  final double? speedAccuracyMps;

  const GpsPoint({
    required this.timestampMs,
    required this.latitude,
    required this.longitude,
    this.speedMps,
    this.accuracyM,
    required this.speedSource,
    this.altitudeM,
    this.altitudeAccuracyM,
    this.headingDeg,
    this.speedAccuracyMps,
  });

  factory GpsPoint.fromJson(Map<String, dynamic> json) => GpsPoint(
        timestampMs: (json['timestamp_ms'] as num).toInt(),
        latitude: (json['latitude'] as num).toDouble(),
        longitude: (json['longitude'] as num).toDouble(),
        speedMps: (json['speed_mps'] as num?)?.toDouble(),
        accuracyM: (json['accuracy_m'] as num?)?.toDouble(),
        speedSource: json['speed_source'] as String,
        altitudeM: (json['altitude_m'] as num?)?.toDouble(),
        altitudeAccuracyM: (json['altitude_accuracy_m'] as num?)?.toDouble(),
        headingDeg: (json['heading_deg'] as num?)?.toDouble(),
        speedAccuracyMps: (json['speed_accuracy_mps'] as num?)?.toDouble(),
      );

  Map<String, dynamic> toJson() {
    final m = <String, dynamic>{
      'timestamp_ms': timestampMs,
      'latitude': latitude,
      'longitude': longitude,
      'speed_mps': speedMps,
      'accuracy_m': accuracyM,
      'speed_source': speedSource,
      // Backend drops null optional fields to preserve legacy wire hashes.
      if (altitudeM != null) 'altitude_m': altitudeM,
      if (altitudeAccuracyM != null) 'altitude_accuracy_m': altitudeAccuracyM,
      if (headingDeg != null) 'heading_deg': headingDeg,
      if (speedAccuracyMps != null) 'speed_accuracy_mps': speedAccuracyMps,
    };
    return m;
  }
}

/// Motion point (50 Hz nominal).
/// Matches app/schemas/recordings.py:MotionPoint
class MotionPoint {
  final int timestampMs;
  final double? eventTimestampMs;
  final double? ax; // m/s² (includes gravity)
  final double? ay;
  final double? az;
  final double? gx; // degrees/s
  final double? gy;
  final double? gz;
  final bool accelerationIncludesGravity;
  final double? intervalMs;

  const MotionPoint({
    required this.timestampMs,
    this.eventTimestampMs,
    this.ax,
    this.ay,
    this.az,
    this.gx,
    this.gy,
    this.gz,
    required this.accelerationIncludesGravity,
    this.intervalMs,
  });

  factory MotionPoint.fromJson(Map<String, dynamic> json) => MotionPoint(
        timestampMs: (json['timestamp_ms'] as num).toInt(),
        eventTimestampMs: (json['event_timestamp_ms'] as num?)?.toDouble(),
        ax: (json['ax'] as num?)?.toDouble(),
        ay: (json['ay'] as num?)?.toDouble(),
        az: (json['az'] as num?)?.toDouble(),
        gx: (json['gx'] as num?)?.toDouble(),
        gy: (json['gy'] as num?)?.toDouble(),
        gz: (json['gz'] as num?)?.toDouble(),
        accelerationIncludesGravity:
            json['acceleration_includes_gravity'] as bool? ?? true,
        intervalMs: (json['interval_ms'] as num?)?.toDouble(),
      );

  Map<String, dynamic> toJson() => {
        'timestamp_ms': timestampMs,
        'event_timestamp_ms': eventTimestampMs,
        'ax': ax,
        'ay': ay,
        'az': az,
        'gx': gx,
        'gy': gy,
        'gz': gz,
        'acceleration_includes_gravity': accelerationIncludesGravity,
        'interval_ms': intervalMs,
      };
}

/// Legacy telemetry point (POST /api/v1/telemetry/session).
/// Matches app/models/telemetry.py:TelemetryPoint
class TelemetryPoint {
  final double t; // seconds since trip start
  final double? ax;
  final double? ay;
  final double? az;
  final double? gx;
  final double? gy;
  final double? gz;
  final double? speed; // m/s (from GPS)
  final double? lat;
  final double? lon;

  const TelemetryPoint({
    required this.t,
    this.ax,
    this.ay,
    this.az,
    this.gx,
    this.gy,
    this.gz,
    this.speed,
    this.lat,
    this.lon,
  });

  factory TelemetryPoint.fromJson(Map<String, dynamic> json) =>
      TelemetryPoint(
        t: (json['t'] as num).toDouble(),
        ax: (json['ax'] as num?)?.toDouble(),
        ay: (json['ay'] as num?)?.toDouble(),
        az: (json['az'] as num?)?.toDouble(),
        gx: (json['gx'] as num?)?.toDouble(),
        gy: (json['gy'] as num?)?.toDouble(),
        gz: (json['gz'] as num?)?.toDouble(),
        speed: (json['speed'] as num?)?.toDouble(),
        lat: (json['lat'] as num?)?.toDouble(),
        lon: (json['lon'] as num?)?.toDouble(),
      );

  Map<String, dynamic> toJson() => {
        't': t,
        'ax': ax,
        'ay': ay,
        'az': az,
        'gx': gx,
        'gy': gy,
        'gz': gz,
        'speed': speed,
        'lat': lat,
        'lon': lon,
      };
}

extension _NumX on num? {
  double? toDooubleSafe() {
    final v = this;
    if (v == null) return null;
    return v.toDouble();
  }
}
