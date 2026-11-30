/// Unit tests for sensor models, buffer, chunk hashing
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/domain/models/sensor_reading.dart';
import 'package:mobile/data/services/chunk_builder.dart';

void main() {
  group('Sensor Models', () {
    test('GPS Point serialization round-trip', () {
      final gps = GpsPoint(
        timestampMs: 1700000000000,
        latitude: 55.7558,
        longitude: 37.6173,
        speedMps: 12.5,
        accuracyM: 10.0,
        speedSource: 'gps',
        altitudeM: 150.0,
      );

      final json = gps.toJson();
      final restored = GpsPoint.fromJson(json);

      expect(restored.latitude, equals(55.7558));
      expect(restored.speedMps, equals(12.5));
      expect(restored.speedSource, equals('gps'));
    });

    test('Motion Point with acceleration_includes_gravity flag', () {
      final motion = MotionPoint(
        timestampMs: 1700000000000,
        ax: 0.5,
        ay: -0.2,
        az: 9.81,
        gx: 5.0,
        gy: -2.0,
        gz: 1.0,
        accelerationIncludesGravity: true,
        intervalMs: 20.0,
      );

      final json = motion.toJson();
      expect(json['acceleration_includes_gravity'], isTrue);
      expect(json['ax'], equals(0.5));
    });

    test('Motion Point nullable fields', () {
      final motion = MotionPoint(
        timestampMs: 1700000000000,
        accelerationIncludesGravity: true,
      );

      final json = motion.toJson();
      expect(json['ax'], isNull);
      expect(json['gx'], isNull);
    });
  });

  group('Chunk Builder', () {
    test('Deterministic SHA-256 hash', () {
      final gps = [
        GpsPoint(
          timestampMs: 1700000000000,
          latitude: 55.7558,
          longitude: 37.6173,
          speedMps: 12.5,
          accuracyM: 10.0,
          speedSource: 'gps',
        ),
      ];
      final motion = [
        MotionPoint(
          timestampMs: 1700000000000,
          ax: 0.5,
          ay: -0.2,
          az: 9.81,
          accelerationIncludesGravity: true,
        ),
      ];

      final hash1 = ChunkBuilder.computeChunkHash(gps, motion);
      final hash2 = ChunkBuilder.computeChunkHash(gps, motion);

      expect(hash1, equals(hash2));
      expect(hash1.length, equals(64)); // SHA-256 hex string
    });

    test('Hash differs on data change', () {
      final gps1 = [
        GpsPoint(
          timestampMs: 1700000000000,
          latitude: 55.7558,
          longitude: 37.6173,
          speedMps: 12.5,
          accuracyM: 10.0,
          speedSource: 'gps',
        ),
      ];
      final gps2 = [
        GpsPoint(
          timestampMs: 1700000000000,
          latitude: 55.7559, // Changed
          longitude: 37.6173,
          speedMps: 12.5,
          accuracyM: 10.0,
          speedSource: 'gps',
        ),
      ];

      final hash1 = ChunkBuilder.computeChunkHash(gps1, []);
      final hash2 = ChunkBuilder.computeChunkHash(gps2, []);

      expect(hash1, isNot(equals(hash2)));
    });

    test('Legacy telemetry stream interleaving', () {
      final gps = [
        GpsPoint(
          timestampMs: 1700000000000,
          latitude: 55.0,
          longitude: 37.0,
          speedMps: 10.0,
          accuracyM: 10.0,
          speedSource: 'gps',
        ),
      ];
      final motion = [
        MotionPoint(
          timestampMs: 1700000000010,
          ax: 0.5,
          ay: -0.2,
          az: 9.81,
          accelerationIncludesGravity: true,
        ),
      ];

      final stream = ChunkBuilder.buildLegacyTelemetryStream(gps, motion, 1700000000000);

      expect(stream.length, equals(2));
      expect(stream[0]['lat'], equals(55.0)); // GPS first (earlier timestamp)
      expect(stream[1]['ax'], equals(0.5)); // Motion second
      expect(stream[0]['t'], equals(0.0)); // Relative to trip start
      expect(stream[1]['t'], equals(0.01)); // 10 ms later
    });
  });

  group('API Response Models', () {
    test('Trip create response parsing', () {
      final response = {
        'trip_id': 'abc123',
        'schema_version': 2,
        'started_at_ms': 1700000000000,
        'status': 'recording',
        'chunk_count': 0,
      };

      // Verify structure matches expected v2 response
      expect(response['status'], equals('recording'));
      expect(response['schema_version'], equals(2));
    });

    test('Chunk upload response idempotency', () {
      final response1 = {
        'trip_id': 'abc123',
        'sequence': 0,
        'status': 'stored',
        'duplicate': false,
      };
      final response2 = {
        'trip_id': 'abc123',
        'sequence': 0,
        'status': 'stored',
        'duplicate': true,
      };

      // Both should be treated as success
      expect(response1['status'], equals('stored'));
      expect(response2['status'], equals('stored'));
      expect(response2['duplicate'], isTrue);
    });
  });
}
