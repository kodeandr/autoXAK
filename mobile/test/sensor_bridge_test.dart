import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/infrastructure/native/sensor_bridge.dart';

void main() {
  const codec = StandardMessageCodec();

  test(
    'decodes a real native codec batch including nested maps and session',
    () {
      final encoded = codec.encodeMessage({
        'gps': [
          {
            'timestamp_ms': 1700000000000,
            'latitude': 55.7558,
            'longitude': 37.6173,
            'speed_source': 'gps',
            'speed_mps': 12.5,
            'accuracy_m': null,
            'altitude_m': -15.0,
            'altitude_accuracy_m': 3.0,
          },
        ],
        'motion': [
          {
            'timestamp_ms': 1700000000023,
            'event_timestamp_ms': 23.5,
            'ax': 0.5,
            'ay': -0.2,
            'az': 9.81,
            'gx': 5.0,
            'gy': -2.0,
            'gz': 1.0,
            'interval_ms': 23.5,
            'acceleration_includes_gravity': true,
          },
        ],
        'telemetry': [
          {'t': 0.0235, 'speed': 12.5, 'ax': null},
        ],
        'batchTimestampMs': 1700000010000,
        'session_id': '550e8400-e29b-41d4-a716-446655440000',
        'is_final': true,
      });
      final decoded = codec.decodeMessage(encoded) as Map<Object?, Object?>;
      final rawGps = (decoded['gps'] as List<Object?>).single;
      expect(rawGps, isA<Map<Object?, Object?>>());
      expect(rawGps, isNot(isA<Map<String, dynamic>>()));

      final event = SensorEvent.fromMap(decoded);
      expect(event.gpsPoints.single.latitude, 55.7558);
      expect(event.gpsPoints.single.speedMps, 12.5);
      expect(event.gpsPoints.single.altitudeM, -15.0);
      expect(event.gpsPoints.single.accuracyM, isNull);
      expect(event.gpsPoints.single.headingDeg, isNull);
      expect(event.motionPoints.single.eventTimestampMs, 23.5);
      expect(event.motionPoints.single.intervalMs, 23.5);
      expect(event.motionPoints.single.gx, 5.0);
      expect(event.motionPoints.single.accelerationIncludesGravity, isTrue);
      expect(event.telemetryPoints.single.t, 0.0235);
      expect(event.telemetryPoints.single.ax, isNull);
      expect(event.sessionId, '550e8400-e29b-41d4-a716-446655440000');
      expect(event.isFinal, isTrue);
      expect(event.batchTimestampMs, 1700000010000);

      final restored = SensorEvent.fromMap(
        codec.decodeMessage(codec.encodeMessage(event.toMap())),
      );
      expect(restored.toMap(), event.toMap());
    },
  );

  test('missing and null optional batch fields remain compatible', () {
    for (final fields in [
      <String, Object?>{},
      <String, Object?>{
        'gps': null,
        'motion': null,
        'telemetry': null,
        'session_id': null,
        'is_final': null,
      },
    ]) {
      final event = SensorEvent.fromMap(
        codec.decodeMessage(
          codec.encodeMessage({...fields, 'batchTimestampMs': 1700000010000}),
        ),
      );
      expect(event.gpsPoints, isEmpty);
      expect(event.motionPoints, isEmpty);
      expect(event.telemetryPoints, isEmpty);
      expect(event.sessionId, isNull);
      expect(event.isFinal, isFalse);
    }
  });

  test('empty final batch preserves session completion metadata', () {
    final event = SensorEvent.fromMap(
      codec.decodeMessage(
        codec.encodeMessage({
          'gps': [],
          'motion': [],
          'telemetry': [],
          'batchTimestampMs': 1700000010000,
          'session_id': '550e8400-e29b-41d4-a716-446655440000',
          'is_final': true,
        }),
      ),
    );
    expect(event.gpsPoints, isEmpty);
    expect(event.motionPoints, isEmpty);
    expect(event.telemetryPoints, isEmpty);
    expect(event.sessionId, '550e8400-e29b-41d4-a716-446655440000');
    expect(event.isFinal, isTrue);
  });
}
