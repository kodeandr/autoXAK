/// Recording DTOs for /api/v2/trips* endpoints
/// Includes VehicleProfile, GPSPoint, MotionPoint, TripCreate, TripChunk, TripComplete

class VehicleProfile {
  final String vehicleId;
  final String? make;
  final String? model;
  final int? year;
  final String? transmission;
  final String fuelType; // "gasoline", "diesel", "unknown"
  final double? massKg;
  final double? displacementL;
  final bool? turbo;

  const VehicleProfile({
    required this.vehicleId,
    this.make,
    this.model,
    this.year,
    this.transmission,
    this.fuelType = 'unknown',
    this.massKg,
    this.displacementL,
    this.turbo,
  });

  factory VehicleProfile.fromJson(Map<String, dynamic> json) {
    return VehicleProfile(
      vehicleId: json['vehicle_id'] as String? ?? json['vehicleId'] as String,
      make: json['make'] as String?,
      model: json['model'] as String?,
      year: json['year'] as int?,
      transmission: json['transmission'] as String?,
      fuelType: json['fuel_type'] as String? ?? json['fuelType'] as String? ?? 'unknown',
      massKg: (json['mass_kg'] as num?)?.toDouble() ?? (json['massKg'] as num?)?.toDouble(),
      displacementL: (json['displacement_l'] as num?)?.toDouble() ?? (json['displacementL'] as num?)?.toDouble(),
      turbo: json['turbo'] as bool?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'vehicle_id': vehicleId,
      if (make != null) 'make': make,
      if (model != null) 'model': model,
      if (year != null) 'year': year,
      if (transmission != null) 'transmission': transmission,
      'fuel_type': fuelType,
      if (massKg != null) 'mass_kg': massKg,
      if (displacementL != null) 'displacement_l': displacementL,
      if (turbo != null) 'turbo': turbo,
    };
  }
}

class DeviceMetadata {
  final String? appVersion;
  final String? userAgent;
  final String? placement;

  const DeviceMetadata({
    this.appVersion,
    this.userAgent,
    this.placement,
  });

  factory DeviceMetadata.fromJson(Map<String, dynamic> json) {
    return DeviceMetadata(
      appVersion: json['app_version'] as String? ?? json['appVersion'] as String?,
      userAgent: json['user_agent'] as String? ?? json['userAgent'] as String?,
      placement: json['placement'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (appVersion != null) 'app_version': appVersion,
      if (userAgent != null) 'user_agent': userAgent,
      if (placement != null) 'placement': placement,
    };
  }
}

class GPSPoint {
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

  const GPSPoint({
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

  factory GPSPoint.fromJson(Map<String, dynamic> json) {
    return GPSPoint(
      timestampMs: json['timestamp_ms'] as int? ?? json['timestampMs'] as int,
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      speedMps: (json['speed_mps'] as num?)?.toDouble() ?? (json['speedMps'] as num?)?.toDouble(),
      accuracyM: (json['accuracy_m'] as num?)?.toDouble() ?? (json['accuracyM'] as num?)?.toDouble(),
      speedSource: json['speed_source'] as String? ?? json['speedSource'] as String,
      altitudeM: (json['altitude_m'] as num?)?.toDouble() ?? (json['altitudeM'] as num?)?.toDouble(),
      altitudeAccuracyM: (json['altitude_accuracy_m'] as num?)?.toDouble() ?? (json['altitudeAccuracyM'] as num?)?.toDouble(),
      headingDeg: (json['heading_deg'] as num?)?.toDouble() ?? (json['headingDeg'] as num?)?.toDouble(),
      speedAccuracyMps: (json['speed_accuracy_mps'] as num?)?.toDouble() ?? (json['speedAccuracyMps'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'timestamp_ms': timestampMs,
      'latitude': latitude,
      'longitude': longitude,
      if (speedMps != null) 'speed_mps': speedMps,
      if (accuracyM != null) 'accuracy_m': accuracyM,
      'speed_source': speedSource,
      if (altitudeM != null) 'altitude_m': altitudeM,
      if (altitudeAccuracyM != null) 'altitude_accuracy_m': altitudeAccuracyM,
      if (headingDeg != null) 'heading_deg': headingDeg,
      if (speedAccuracyMps != null) 'speed_accuracy_mps': speedAccuracyMps,
    };
  }
}

class MotionPoint {
  final int timestampMs;
  final double? eventTimestampMs;
  final double? ax; // m/s²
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

  factory MotionPoint.fromJson(Map<String, dynamic> json) {
    return MotionPoint(
      timestampMs: json['timestamp_ms'] as int? ?? json['timestampMs'] as int,
      eventTimestampMs: (json['event_timestamp_ms'] as num?)?.toDouble() ?? (json['eventTimestampMs'] as num?)?.toDouble(),
      ax: (json['ax'] as num?)?.toDouble(),
      ay: (json['ay'] as num?)?.toDouble(),
      az: (json['az'] as num?)?.toDouble(),
      gx: (json['gx'] as num?)?.toDouble(),
      gy: (json['gy'] as num?)?.toDouble(),
      gz: (json['gz'] as num?)?.toDouble(),
      accelerationIncludesGravity: json['acceleration_includes_gravity'] as bool? ?? json['accelerationIncludesGravity'] as bool,
      intervalMs: (json['interval_ms'] as num?)?.toDouble() ?? (json['intervalMs'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'timestamp_ms': timestampMs,
      if (eventTimestampMs != null) 'event_timestamp_ms': eventTimestampMs,
      if (ax != null) 'ax': ax,
      if (ay != null) 'ay': ay,
      if (az != null) 'az': az,
      if (gx != null) 'gx': gx,
      if (gy != null) 'gy': gy,
      if (gz != null) 'gz': gz,
      'acceleration_includes_gravity': accelerationIncludesGravity,
      if (intervalMs != null) 'interval_ms': intervalMs,
    };
  }
}

class TripCreate {
  final String tripId;
  final int startedAtMs;
  final VehicleProfile vehicle;
  final DeviceMetadata? device;

  const TripCreate({
    required this.tripId,
    required this.startedAtMs,
    required this.vehicle,
    this.device,
  });

  factory TripCreate.fromJson(Map<String, dynamic> json) {
    return TripCreate(
      tripId: json['trip_id'] as String? ?? json['tripId'] as String,
      startedAtMs: json['started_at_ms'] as int? ?? json['startedAtMs'] as int,
      vehicle: VehicleProfile.fromJson(json['vehicle'] as Map<String, dynamic>),
      device: json['device'] != null ? DeviceMetadata.fromJson(json['device'] as Map<String, dynamic>) : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'trip_id': tripId,
      'started_at_ms': startedAtMs,
      'vehicle': vehicle.toJson(),
      if (device != null) 'device': device!.toJson(),
    };
  }
}

class TripChunk {
  final List<GPSPoint>? gps;
  final List<MotionPoint>? motion;

  const TripChunk({
    this.gps,
    this.motion,
  });

  factory TripChunk.fromJson(Map<String, dynamic> json) {
    return TripChunk(
      gps: (json['gps'] as List<dynamic>?)?.map((e) => GPSPoint.fromJson(e as Map<String, dynamic>)).toList(),
      motion: (json['motion'] as List<dynamic>?)?.map((e) => MotionPoint.fromJson(e as Map<String, dynamic>)).toList(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (gps != null) 'gps': gps!.map((p) => p.toJson()).toList(),
      if (motion != null) 'motion': motion!.map((p) => p.toJson()).toList(),
    };
  }
}

class ControlMeasurement {
  final double distanceKm;
  final double averageLPer100km;
  final String source; // "trip_computer", "obd", "fillup"
  final bool sameInterval;

  const ControlMeasurement({
    required this.distanceKm,
    required this.averageLPer100km,
    required this.source,
    required this.sameInterval,
  });

  factory ControlMeasurement.fromJson(Map<String, dynamic> json) {
    return ControlMeasurement(
      distanceKm: (json['distance_km'] as num? ?? json['distanceKm'] as num).toDouble(),
      averageLPer100km: (json['average_l_per_100km'] as num? ?? json['averageLPer100km'] as num).toDouble(),
      source: json['source'] as String,
      sameInterval: json['same_interval'] as bool? ?? json['sameInterval'] as bool,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'distance_km': distanceKm,
      'average_l_per_100km': averageLPer100km,
      'source': source,
      'same_interval': sameInterval,
    };
  }
}

class TripComplete {
  final int endedAtMs;
  final int chunkCount;
  final String endReason; // "user", "interrupted", "duration_limit"
  final ControlMeasurement? control;

  const TripComplete({
    required this.endedAtMs,
    required this.chunkCount,
    required this.endReason,
    this.control,
  });

  factory TripComplete.fromJson(Map<String, dynamic> json) {
    return TripComplete(
      endedAtMs: json['ended_at_ms'] as int? ?? json['endedAtMs'] as int,
      chunkCount: json['chunk_count'] as int? ?? json['chunkCount'] as int,
      endReason: json['end_reason'] as String? ?? json['endReason'] as String,
      control: json['control'] != null ? ControlMeasurement.fromJson(json['control'] as Map<String, dynamic>) : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'ended_at_ms': endedAtMs,
      'chunk_count': chunkCount,
      'end_reason': endReason,
      if (control != null) 'control': control!.toJson(),
    };
  }
}
