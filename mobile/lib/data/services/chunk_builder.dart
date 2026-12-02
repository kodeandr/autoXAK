/// Chunk builder: deterministic SHA-256 hashing for idempotency
library;

import 'dart:convert';
import 'package:crypto/crypto.dart';

import '../../domain/models/sensor_reading.dart';

class ChunkBuilder {
  /// Build a v2 API chunk and compute SHA-256 hash
  /// Used for idempotent upload detection
  static String computeChunkHash(
    List<GpsPoint> gps,
    List<MotionPoint> motion,
  ) {
    final payload = {
      'gps': gps.map((p) => p.toJson()).toList(),
      'motion': motion.map((p) => p.toJson()).toList(),
    };

    // Canonical JSON: sorted keys, no spaces, no NaN
    final jsonStr = jsonEncode(payload);
    return sha256.convert(utf8.encode(jsonStr)).toString();
  }

  /// Build request body for v2 chunk upload (/api/v2/trips/{id}/chunks/{seq})
  static Map<String, dynamic> buildChunkPayload(
    List<GpsPoint> gps,
    List<MotionPoint> motion,
  ) {
    return {
      'gps': gps.map((p) => p.toJson()).toList(),
      'motion': motion.map((p) => p.toJson()).toList(),
    };
  }

  /// Build legacy v1 telemetry stream from GPS + motion
  /// Format: [{t, ax, ay, az, gx, gy, gz, speed, lat, lon}, ...]
  static List<Map<String, dynamic>> buildLegacyTelemetryStream(
    List<GpsPoint> gps,
    List<MotionPoint> motion,
    int tripStartedAtMs,
  ) {
    final combined = <(int, dynamic)>[];

    for (final p in gps) {
      combined.add((p.timestampMs, ('gps', p)));
    }
    for (final p in motion) {
      combined.add((p.timestampMs, ('motion', p)));
    }

    combined.sort((a, b) => a.$1.compareTo(b.$1));

    final result = <Map<String, dynamic>>[];
    for (final (_, data) in combined) {
      if (data.$1 == 'gps') {
        final p = data.$2 as GpsPoint;
        result.add({
          't': (p.timestampMs - tripStartedAtMs) / 1000.0,
          'lat': p.latitude,
          'lon': p.longitude,
          'speed': p.speedMps,
        });
      } else {
        final p = data.$2 as MotionPoint;
        result.add({
          't': (p.timestampMs - tripStartedAtMs) / 1000.0,
          'ax': p.ax,
          'ay': p.ay,
          'az': p.az,
          'gx': p.gx,
          'gy': p.gy,
          'gz': p.gz,
        });
      }
    }

    return result;
  }
}
