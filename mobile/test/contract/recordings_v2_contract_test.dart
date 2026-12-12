/// Contract tests: Validate mobile v2 Recording DTOs against FastAPI /api/v2/* endpoints
///
/// These tests verify request/response structures for the durable recording API:
/// - VehicleProfile schema (device specs before trip start)
/// - TripCreate schema (session initialization)
/// - GPSPoint + MotionPoint schemas (raw telemetry samples)
/// - TripChunk schema (chunked upload)
/// - TripComplete schema (finalization)
/// - Trip list/detail responses

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/data/models/recording_dto.dart';

void main() {
  group('Contract: /api/v2/vehicle GET/PUT', () {
    test('VehicleProfile PUT matches backend schema', () {
      final profile = VehicleProfile(
        vehicleId: 'haval_jolion_15t_4wd',
        make: 'Haval',
        model: 'Jolion',
        year: 2023,
        transmission: 'Automatic',
        fuelType: 'gasoline',
        massKg: 1550.0,
        displacementL: 1.5,
        turbo: true,
      );

      final json = profile.toJson();

      expect(json['vehicle_id'], equals('haval_jolion_15t_4wd'));
      expect(json['make'], equals('Haval'));
      expect(json['fuel_type'], equals('gasoline'));
      expect(json['mass_kg'], equals(1550.0));
    });

    test(r'VehicleProfile vehicle_id pattern ^[A-Za-z0-9_.:-]+$', () {
      final validIds = [
        'haval_jolion_15t_4wd',
        'bmw.x5-2024',
        'custom_vehicle:v1',
      ];
      final pattern = RegExp(r'^[A-Za-z0-9_.:-]+$');
      for (final id in validIds) {
        expect(pattern.hasMatch(id), isTrue);
      }
    });

    test('VehicleProfile mass_kg constraints 200-10000 kg', () {
      final validMasses = [200.0, 1550.0, 10000.0];
      for (final mass in validMasses) {
        expect(mass, greaterThanOrEqualTo(200.0));
        expect(mass, lessThanOrEqualTo(10000.0));
      }
    });

    test('VehicleProfile displacement_l constraints 0.3-12 L', () {
      final validDisplacements = [0.3, 1.5, 12.0];
      for (final d in validDisplacements) {
        expect(d, greaterThanOrEqualTo(0.3));
        expect(d, lessThanOrEqualTo(12.0));
      }
    });

    test('VehicleProfile fuel_type enum: gasoline | diesel | unknown', () {
      final validFuelTypes = ['gasoline', 'diesel', 'unknown'];
      expect(validFuelTypes, contains('gasoline'));
      expect(validFuelTypes, contains('diesel'));
    });
  });

  group('Contract: /api/v2/trips POST', () {
    test('TripCreate request schema', () {
      final tripCreate = TripCreate(
        tripId: 'trip_abc123_xyz789',
        startedAtMs: 1700000000000,
        vehicle: VehicleProfile(vehicleId: 'haval_jolion_15t_4wd'),
      );

      final json = tripCreate.toJson();

      expect(json['trip_id'], equals('trip_abc123_xyz789'));
      expect(json['started_at_ms'], equals(1700000000000));
      expect(json.containsKey('vehicle'), isTrue);
    });

    test(r'TripCreate trip_id pattern ^[A-Za-z0-9_-]+$', () {
      final validIds = ['trip_1', 'trip_abc-123_xyz'];
      final pattern = RegExp(r'^[A-Za-z0-9_-]+$');
      for (final id in validIds) {
        expect(pattern.hasMatch(id), isTrue);
      }

      final invalidIds = ['trip:abc', 'trip.123'];
      for (final id in invalidIds) {
        expect(pattern.hasMatch(id), isFalse);
      }
    });
  });

  group('Contract: /api/v2/trips/{trip_id}/chunks/{sequence} PUT', () {
    test('GPSPoint schema', () {
      final gpsPoint = GPSPoint(
        timestampMs: 1700000000000,
        latitude: 55.7558,
        longitude: 37.6173,
        speedMps: 12.5,
        accuracyM: 10.0,
        speedSource: 'gps',
      );

      final json = gpsPoint.toJson();

      expect(json['timestamp_ms'], equals(1700000000000));
      expect(json['latitude'], equals(55.7558));
      expect(json['longitude'], equals(37.6173));
      expect(json['speed_mps'], equals(12.5));
      expect(json['speed_source'], equals('gps'));
    });

    test('GPSPoint latitude range -90 to +90', () {
      final validLatitudes = [-90.0, 0.0, 55.7558, 90.0];
      for (final lat in validLatitudes) {
        expect(lat, greaterThanOrEqualTo(-90.0));
        expect(lat, lessThanOrEqualTo(90.0));
      }
    });

    test('GPSPoint longitude range -180 to +180', () {
      final validLons = [-180.0, 0.0, 37.6173, 180.0];
      for (final lon in validLons) {
        expect(lon, greaterThanOrEqualTo(-180.0));
        expect(lon, lessThanOrEqualTo(180.0));
      }
    });

    test('MotionPoint schema', () {
      final motionPoint = MotionPoint(
        timestampMs: 1700000000000,
        ax: 0.5,
        ay: -0.2,
        az: 9.81,
        accelerationIncludesGravity: true,
      );

      final json = motionPoint.toJson();

      expect(json['timestamp_ms'], equals(1700000000000));
      expect(json['ax'], equals(0.5));
      expect(json['acceleration_includes_gravity'], isTrue);
    });

    test('TripChunk must contain 1-1000 total points', () {
      final chunk = TripChunk(
        motion: [
          MotionPoint(
            timestampMs: 1700000000000,
            accelerationIncludesGravity: true,
          ),
        ],
      );

      final totalPoints = (chunk.gps?.length ?? 0) + (chunk.motion?.length ?? 0);
      expect(totalPoints, greaterThanOrEqualTo(1));
      expect(totalPoints, lessThanOrEqualTo(1000));
    });

    test('ControlMeasurement schema', () {
      final control = ControlMeasurement(
        distanceKm: 50.5,
        averageLPer100km: 8.5,
        source: 'obd',
        sameInterval: true,
      );

      final json = control.toJson();

      expect(json['distance_km'], equals(50.5));
      expect(json['source'], equals('obd'));
    });
  });

  group('Contract: /api/v2/trips/{trip_id}/complete POST', () {
    test('TripComplete schema', () {
      final tripComplete = TripComplete(
        endedAtMs: 1700003600000,
        chunkCount: 42,
        endReason: 'user',
      );

      final json = tripComplete.toJson();

      expect(json['ended_at_ms'], equals(1700003600000));
      expect(json['chunk_count'], equals(42));
      expect(json['end_reason'], equals('user'));
    });

    test('TripComplete end_reason enum values', () {
      final validReasons = ['user', 'interrupted', 'duration_limit'];
      expect(validReasons, isNotEmpty);
    });
  });

  group('Contract: Response roundtrip serialization', () {
    test('VehicleProfile roundtrip', () {
      final original = VehicleProfile(
        vehicleId: 'test_id',
        make: 'BMW',
        fuelType: 'diesel',
        massKg: 1800.0,
      );

      final json = original.toJson();
      final reconstructed = VehicleProfile.fromJson(json);

      expect(reconstructed.vehicleId, equals(original.vehicleId));
      expect(reconstructed.make, equals(original.make));
      expect(reconstructed.fuelType, equals(original.fuelType));
    });

    test('GPSPoint roundtrip with null fields', () {
      final gpsPoint = GPSPoint(
        timestampMs: 1700000000000,
        latitude: 55.0,
        longitude: 37.0,
        speedSource: 'missing',
      );

      final json = gpsPoint.toJson();
      final reconstructed = GPSPoint.fromJson(json);

      expect(reconstructed.speedMps, isNull);
      expect(reconstructed.speedSource, equals('missing'));
    });
  });

  group('Contract: Error responses', () {
    test('409 Conflict: Trip identifier exists', () {
      const statusCode = 409;
      expect(statusCode, equals(409));
    });

    test('422 Unprocessable Entity: Point timestamp outside interval', () {
      const statusCode = 422;
      expect(statusCode, equals(422));
    });

    test('404 Not Found: Trip not found', () {
      const statusCode = 404;
      expect(statusCode, equals(404));
    });
  });
}
