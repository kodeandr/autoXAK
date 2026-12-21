/// Bounded, schema-valid projection of persisted chunks into the wire formats
/// of `app/models/telemetry.py` (`RawCapture`, `TripSessionPayload`) and
/// `app/schemas/recordings.py` (`GPSPoint`, `MotionPoint`, `TripChunk`).
///
/// Chunks are read with keyset pagination, so a multi-hour trip never has its
/// chunk rows, decoded lists and JSON strings alive at the same time.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import '../../domain/models/sensor_reading.dart';
import '../datasources/local/app_database.dart';

/// One motion sample fused with the newest GPS fix that precedes it.
class FusedSample {
  final int timestampMs;
  final MotionPoint motion;
  final GpsPoint? gps;

  const FusedSample({
    required this.timestampMs,
    required this.motion,
    required this.gps,
  });
}

class ChunkStreamBuilder {
  /// Backend ceilings: `TelemetryPoint` list and `RawCapture` stream limits.
  /// Chunks are produced by [TelemetryBuffer] with at most 500 points, so a
  /// stored chunk always fits one wire chunk.
  static const int maxTelemetrySamples = 500000;
  static const int maxRawGpsSamples = 100000;
  static const int maxRawMotionSamples = 500000;

  /// `TripChunk.bound_total_points` allows 1..1000 points in total.
  static const int maxPointsPerWireChunk = 1000;

  /// A GPS fix older than this is not fused into a motion sample.
  static const int gpsFusionWindowMs = 5000;

  /// `TripSessionPayload` requires at least this many points without raw data.
  static const int minTelemetrySamples = 50;

  /// `RawCapture` / `TripSessionPayload` maximum session length.
  static const int maxSessionMs = 86400000;

  static const int _gpsHistory = 64;

  // ── chunk decoding + integrity ───────────────────────────────

  /// SHA-256 of a stored chunk, computed exactly like
  /// `AppDatabase.finalizeActiveTripToPending` does at write time.
  static String hashChunk(String? gpsJson, String? motionJson) {
    final canonical = jsonEncode({
      'gps': jsonDecode(gpsJson ?? '[]'),
      'motion': jsonDecode(motionJson ?? '[]'),
    });
    return sha256.convert(utf8.encode(canonical)).toString();
  }

  static List<GpsPoint> decodeGps(String? json) {
    if (json == null || json.isEmpty) return const [];
    return (jsonDecode(json) as List)
        .map((p) => GpsPoint.fromJson(Map<String, dynamic>.from(p as Map)))
        .toList();
  }

  static List<MotionPoint> decodeMotion(String? json) {
    if (json == null || json.isEmpty) return const [];
    return (jsonDecode(json) as List)
        .map((p) => MotionPoint.fromJson(Map<String, dynamic>.from(p as Map)))
        .toList();
  }

  // ── sanitizers (make every point schema-valid) ───────────────

  /// Keep only points the backend `GPSPoint` model accepts, ordered strictly by
  /// timestamp and inside the recording interval.
  static List<GpsPoint> sanitizeGps(
    List<GpsPoint> points, {
    required int startedAtMs,
    required int endedAtMs,
  }) {
    final kept = <GpsPoint>[];
    for (final p in points) {
      if (p.timestampMs <= 0 ||
          p.timestampMs < startedAtMs ||
          p.timestampMs > endedAtMs) {
        continue;
      }
      if (!p.latitude.isFinite ||
          !p.longitude.isFinite ||
          p.latitude.abs() > 90 ||
          p.longitude.abs() > 180) {
        continue;
      }
      final speed = p.speedMps;
      if (speed != null && (!speed.isFinite || speed < 0 || speed > 150)) {
        continue;
      }
      final accuracy = p.accuracyM;
      if (accuracy != null &&
          (!accuracy.isFinite || accuracy < 0 || accuracy > 100000)) {
        continue;
      }
      // `speed_source` is "missing" exactly when `speed_mps` is null.
      final String source;
      if (speed == null) {
        source = 'missing';
      } else {
        source = (p.speedSource == 'derived') ? 'derived' : 'gps';
      }
      kept.add(
        GpsPoint(
          timestampMs: p.timestampMs,
          latitude: p.latitude,
          longitude: p.longitude,
          speedMps: speed,
          accuracyM: accuracy,
          speedSource: source,
          altitudeM: _boundedFinite(p.altitudeM, 100000),
          altitudeAccuracyM: _boundedNonNegative(p.altitudeAccuracyM, 100000),
          headingDeg: _boundedNonNegative(p.headingDeg, 360),
          speedAccuracyMps: _boundedNonNegative(p.speedAccuracyMps, 150),
        ),
      );
    }
    return _strictlyIncreasing(kept, (p) => p.timestampMs);
  }

  /// Keep only motion points the backend `MotionPoint` model accepts.
  static List<MotionPoint> sanitizeMotion(
    List<MotionPoint> points, {
    required int startedAtMs,
    required int endedAtMs,
  }) {
    final kept = <MotionPoint>[];
    for (final p in points) {
      if (p.timestampMs <= 0 ||
          p.timestampMs < startedAtMs ||
          p.timestampMs > endedAtMs) {
        continue;
      }
      final interval = p.intervalMs;
      if (interval != null && (!interval.isFinite || interval < 0)) continue;
      final eventTs = p.eventTimestampMs;
      if (eventTs != null && (!eventTs.isFinite || eventTs < 0)) continue;
      kept.add(
        MotionPoint(
          timestampMs: p.timestampMs,
          eventTimestampMs: eventTs,
          ax: _finite(p.ax),
          ay: _finite(p.ay),
          az: _finite(p.az),
          gx: _finite(p.gx),
          gy: _finite(p.gy),
          gz: _finite(p.gz),
          accelerationIncludesGravity: p.accelerationIncludesGravity,
          intervalMs: interval,
        ),
      );
    }
    return _strictlyIncreasing(kept, (p) => p.timestampMs);
  }

  static double? _finite(double? value) =>
      (value != null && value.isFinite) ? value : null;

  static double? _boundedFinite(double? value, double limit) =>
      (value != null && value.isFinite && value.abs() <= limit) ? value : null;

  static double? _boundedNonNegative(double? value, double limit) =>
      (value != null && value.isFinite && value >= 0 && value <= limit)
      ? value
      : null;

  static List<T> _strictlyIncreasing<T>(
    List<T> points,
    int Function(T) timestampOf,
  ) {
    points.sort((a, b) => timestampOf(a).compareTo(timestampOf(b)));
    final result = <T>[];
    int? previous;
    for (final point in points) {
      final ts = timestampOf(point);
      if (previous != null && ts <= previous) continue;
      previous = ts;
      result.add(point);
    }
    return result;
  }

  // ── vehicle snapshot ─────────────────────────────────────────

  /// `VehicleProfile.vehicle_id` pattern in `app/schemas/recordings.py`.
  static final RegExp vehicleIdPattern = RegExp(r'^[A-Za-z0-9_.:-]+$');

  /// Coerce any stored snapshot map into a schema-valid `VehicleProfile` body,
  /// or `null` when it has no usable `vehicle_id`.
  static Map<String, dynamic>? wireVehicleProfile(Map<String, dynamic> raw) {
    final id = raw['vehicle_id'];
    if (id is! String || id.isEmpty || !vehicleIdPattern.hasMatch(id)) {
      return null;
    }
    // Build through RecordingVehicleRow so the wire field filter lives in one
    // place and never leaks local-only columns (`display_name`, fuel usage).
    return RecordingVehicleRow(
      userId: '',
      vehicleId: id,
      make: raw['make'] as String?,
      model: raw['model'] as String?,
      year: raw['year'] as int?,
      transmission: raw['transmission'] as String?,
      fuelType: raw['fuel_type'] as String?,
      massKg: (raw['mass_kg'] as num?)?.toDouble(),
      displacementL: (raw['displacement_l'] as num?)?.toDouble(),
      turbo: raw['turbo'] is bool
          ? ((raw['turbo'] as bool) ? 1 : 0)
          : raw['turbo'] as int?,
      createdAt: 0,
      updatedAt: 0,
    ).toWireProfile();
  }

  static String safeVehicleId(String carId, String owner) {
    final cleaned = carId.replaceAll(RegExp(r'[^A-Za-z0-9_.:-]'), '_');
    if (cleaned.isNotEmpty) return cleaned;
    final ownerPart = owner.replaceAll(RegExp(r'[^A-Za-z0-9_.:-]'), '_');
    return 'vehicle_${ownerPart.isEmpty ? 'owner' : ownerPart}';
  }

  /// A minimal but valid profile when the owner has no saved vehicle yet.
  static Map<String, dynamic> minimalVehicleProfile({
    required String carId,
    required String owner,
  }) => {'vehicle_id': safeVehicleId(carId, owner), 'fuel_type': 'unknown'};

  /// The snapshot persisted on `active_trip` → `pending_trips` at trip start.
  static Map<String, dynamic> vehicleSnapshotFor(
    RecordingVehicleRow? saved, {
    required String carId,
    required String owner,
  }) {
    if (saved != null && vehicleIdPattern.hasMatch(saved.vehicleId)) {
      return saved.toWireProfile();
    }
    return minimalVehicleProfile(carId: carId, owner: owner);
  }

  // ── trip-level helpers ───────────────────────────────────────

  /// `end_reason` is a backend literal: `user | interrupted | duration_limit`.
  static String normalizeEndReason(String reason) {
    switch (reason) {
      case 'user':
      case 'interrupted':
      case 'duration_limit':
        return reason;
      default:
        // Anything else (e.g. a legacy 'manual') records a user stop.
        return 'user';
    }
  }

  /// A trip end that never precedes its last stored sample and never exceeds
  /// the backend's 24-hour ceiling.
  static int effectiveEndAtMs(
    int startedAtMs,
    int endedAtMs,
    int? lastSampleTs,
  ) {
    final ceiling = startedAtMs + maxSessionMs;
    var end = endedAtMs;
    if (lastSampleTs != null && lastSampleTs > end) end = lastSampleTs;
    if (end < startedAtMs) end = startedAtMs;
    if (end > ceiling) end = ceiling;
    return end;
  }

  static int effectiveStartAtMs(PendingTripRow trip) =>
      trip.startedAtMs > 0 ? trip.startedAtMs : trip.endedAtMs;

  // ── streamed chunk iteration ─────────────────────────────────

  /// Yield fused samples chunk by chunk: anchors each valid motion sample to
  /// the newest GPS fix within [gpsFusionWindowMs] and enforces a strictly
  /// increasing timestamp across the whole trip.
  static Stream<FusedSample> fusedSamples(
    AppDatabase db,
    PendingTripRow trip, {
    int batchSize = 50,
  }) async* {
    final start = effectiveStartAtMs(trip);
    final ceiling = start + maxSessionMs;
    final history = <GpsPoint>[];
    var cursor = -1;
    var lastTimestamp = -1;
    while (true) {
      final batch = await db.iteratePendingChunks(
        trip.sessionId,
        userId: trip.userId,
        startAfter: cursor,
        batchSize: batchSize,
      );
      if (batch.isEmpty) break;
      for (final chunk in batch) {
        cursor = chunk.sequence;
        final gps = sanitizeGps(
          decodeGps(chunk.gpsSamples),
          startedAtMs: start,
          endedAtMs: ceiling,
        );
        if (gps.isNotEmpty) {
          history.addAll(gps);
          if (history.length > _gpsHistory) {
            history.removeRange(0, history.length - _gpsHistory);
          }
        }
        final motion = sanitizeMotion(
          decodeMotion(chunk.motionSamples),
          startedAtMs: start,
          endedAtMs: ceiling,
        );
        for (final point in motion) {
          if (point.timestampMs <= lastTimestamp) continue;
          final ax = point.ax, ay = point.ay, az = point.az;
          if (ax == null || ay == null || az == null) continue;
          if (ax.abs() > 200 || ay.abs() > 200 || az.abs() > 200) continue;
          lastTimestamp = point.timestampMs;
          GpsPoint? nearest;
          for (final fix in history) {
            if (fix.timestampMs > point.timestampMs) break;
            if (point.timestampMs - fix.timestampMs <= gpsFusionWindowMs) {
              nearest = fix;
            }
          }
          yield FusedSample(
            timestampMs: point.timestampMs,
            motion: point,
            gps: nearest,
          );
        }
      }
      if (batch.length < batchSize) break;
    }
  }

  /// Validate every persisted chunk before either upload path is selected.
  static Future<void> verifyChunks(AppDatabase db, PendingTripRow trip) async {
    var cursor = -1;
    while (true) {
      final batch = await db.iteratePendingChunks(
        trip.sessionId,
        userId: trip.userId,
        startAfter: cursor,
      );
      if (batch.isEmpty) break;
      for (final chunk in batch) {
        cursor = chunk.sequence;
        if (chunk.payloadHash.isEmpty ||
            hashChunk(chunk.gpsSamples, chunk.motionSamples) !=
                chunk.payloadHash) {
          throw const FormatException('Chunk integrity check failed');
        }
        // Reject any local data that the wire projection would omit instead
        // of deleting the original chunks after an incomplete upload.
        wireChunkPayload(
          chunk,
          startedAtMs: effectiveStartAtMs(trip),
          endedAtMs: effectiveStartAtMs(trip) + maxSessionMs,
        );
      }
      if (batch.length < 50) break;
    }
  }

  /// Count valid fused samples and detect gaps across chunk boundaries.
  static Future<({int count, bool hasGap})> inspectFusedSamples(
    AppDatabase db,
    PendingTripRow trip,
  ) async {
    var count = 0;
    var hasGap = false;
    int? previous;
    await for (final sample in fusedSamples(db, trip)) {
      if (previous != null && sample.timestampMs - previous > 2000) {
        hasGap = true;
      }
      previous = sample.timestampMs;
      count++;
    }
    return (count: count, hasGap: hasGap);
  }

  /// Count of valid fused samples, computed without retaining them.
  static Future<int> countFusedSamples(
    AppDatabase db,
    PendingTripRow trip, {
    int batchSize = 50,
  }) async {
    var count = 0;
    await for (final _ in fusedSamples(db, trip, batchSize: batchSize)) {
      count++;
    }
    return count;
  }

  /// The v2 `TripChunk` body for one stored chunk. Sanitized and capped at
  /// 1000 total points so the upload can never be rejected by
  /// `TripChunk.bound_total_points`.
  static Map<String, dynamic> wireChunkPayload(
    PendingChunkRow chunk, {
    required int startedAtMs,
    required int endedAtMs,
  }) {
    final originalGps = decodeGps(chunk.gpsSamples);
    final originalMotion = decodeMotion(chunk.motionSamples);
    final gps = sanitizeGps(
      originalGps,
      startedAtMs: startedAtMs,
      endedAtMs: endedAtMs,
    );
    final motion = sanitizeMotion(
      originalMotion,
      startedAtMs: startedAtMs,
      endedAtMs: endedAtMs,
    );
    if (gps.length != originalGps.length ||
        motion.length != originalMotion.length) {
      throw const FormatException('A sample cannot be represented in v2');
    }
    if (gps.length + motion.length > maxPointsPerWireChunk) {
      throw const FormatException('Persisted chunk exceeds v2 point limit');
    }
    return {
      'gps': gps.map((p) => p.toJson()).toList(),
      'motion': motion.map((p) => p.toJson()).toList(),
    };
  }

  /// The v1 `telemetry_stream`: every fused sample, strided down to the
  /// backend's 500,000-point ceiling. Deterministic for a given database.
  static Future<List<Map<String, dynamic>>> buildTelemetryStream(
    AppDatabase db,
    PendingTripRow trip, {
    int batchSize = 50,
  }) async {
    final total = await countFusedSamples(db, trip, batchSize: batchSize);
    final stride = total <= maxTelemetrySamples
        ? 1
        : (total / maxTelemetrySamples).ceil();
    final stream = <Map<String, dynamic>>[];
    var index = 0;
    await for (final sample in fusedSamples(db, trip, batchSize: batchSize)) {
      final position = index++;
      if (position % stride != 0) continue;
      if (stream.length >= maxTelemetrySamples) break;
      final speed = sample.gps?.speedMps;
      stream.add({
        // Epoch seconds, as the backend's reference-math comparison and the
        // `Derived telemetry must be inside its raw recording interval` rule
        // both expect (the web client sends `Date.now()/1000`).
        't': sample.timestampMs / 1000.0,
        'ax': sample.motion.ax!,
        'ay': sample.motion.ay!,
        'az': sample.motion.az!,
        'gx': sample.motion.gx ?? 0.0,
        'gy': sample.motion.gy ?? 0.0,
        'gz': sample.motion.gz ?? 0.0,
        'speed': (speed != null && speed.isFinite && speed >= 0 && speed <= 150)
            ? speed
            : 0.0,
        'lat': sample.gps?.latitude,
        'lon': sample.gps?.longitude,
      });
    }
    return stream;
  }

  /// Detect raw-v1 sample-limit overflow without materializing the raw streams.
  static Future<bool> rawLimitsExceeded(
    AppDatabase db,
    PendingTripRow trip, {
    int batchSize = 50,
  }) async {
    final start = effectiveStartAtMs(trip);
    final ceiling = start + maxSessionMs;
    var gpsCount = 0;
    var motionCount = 0;
    var cursor = -1;
    var lastGpsTs = -1;
    var lastMotionTs = -1;
    while (true) {
      final batch = await db.iteratePendingChunks(
        trip.sessionId,
        userId: trip.userId,
        startAfter: cursor,
        batchSize: batchSize,
      );
      if (batch.isEmpty) break;
      for (final chunk in batch) {
        cursor = chunk.sequence;
        for (final point in sanitizeGps(
          decodeGps(chunk.gpsSamples),
          startedAtMs: start,
          endedAtMs: ceiling,
        )) {
          if (point.timestampMs <= lastGpsTs) {
            throw const FormatException('Raw GPS timestamps overlap');
          }
          lastGpsTs = point.timestampMs;
          if (++gpsCount > maxRawGpsSamples) return true;
        }
        for (final point in sanitizeMotion(
          decodeMotion(chunk.motionSamples),
          startedAtMs: start,
          endedAtMs: ceiling,
        )) {
          if (point.timestampMs <= lastMotionTs) {
            throw const FormatException('Raw motion timestamps overlap');
          }
          lastMotionTs = point.timestampMs;
          if (++motionCount > maxRawMotionSamples) return true;
        }
      }
      if (batch.length < batchSize) break;
    }
    return false;
  }

  /// The v1 `raw_recording` for trips with fewer than 50 fused samples.
  ///
  /// The backend's v1 path stores its own durable recording under the same
  /// session id, so these trips must never be created through `POST /v2/trips`.
  static Future<Map<String, dynamic>> buildRawRecording(
    AppDatabase db,
    PendingTripRow trip, {
    int batchSize = 50,
  }) async {
    final start = effectiveStartAtMs(trip);
    final ceiling = start + maxSessionMs;
    final gps = <GpsPoint>[];
    final motion = <MotionPoint>[];
    var cursor = -1;
    var lastGpsTs = -1;
    var lastMotionTs = -1;
    while (true) {
      final batch = await db.iteratePendingChunks(
        trip.sessionId,
        userId: trip.userId,
        startAfter: cursor,
        batchSize: batchSize,
      );
      if (batch.isEmpty) break;
      for (final chunk in batch) {
        cursor = chunk.sequence;
        for (final point in sanitizeGps(
          decodeGps(chunk.gpsSamples),
          startedAtMs: start,
          endedAtMs: ceiling,
        )) {
          if (gps.length >= maxRawGpsSamples) {
            throw const FormatException('Raw GPS sample limit exceeded');
          }
          if (point.timestampMs <= lastGpsTs) {
            throw const FormatException('Raw GPS timestamps overlap');
          }
          lastGpsTs = point.timestampMs;
          gps.add(point);
        }
        for (final point in sanitizeMotion(
          decodeMotion(chunk.motionSamples),
          startedAtMs: start,
          endedAtMs: ceiling,
        )) {
          if (motion.length >= maxRawMotionSamples) {
            throw const FormatException('Raw motion sample limit exceeded');
          }
          if (point.timestampMs <= lastMotionTs) {
            throw const FormatException('Raw motion timestamps overlap');
          }
          lastMotionTs = point.timestampMs;
          motion.add(point);
        }
      }
      if (batch.length < batchSize) break;
    }
    final lastSampleTs = math.max(
      gps.isEmpty ? -1 : gps.last.timestampMs,
      motion.isEmpty ? -1 : motion.last.timestampMs,
    );
    final end = effectiveEndAtMs(
      start,
      trip.endedAtMs,
      lastSampleTs < 0 ? null : lastSampleTs,
    );
    return {
      'started_at_ms': start,
      'ended_at_ms': end,
      'gps': gps.map((p) => p.toJson()).toList(),
      'motion': motion.map((p) => p.toJson()).toList(),
      'end_reason': normalizeEndReason(trip.endReason),
      'permissions': const <String, dynamic>{},
    };
  }
}
