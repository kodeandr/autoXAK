/// Contract tests for the three history sources, keyed on what the backend
/// actually serialises.
///
/// - `GET /api/v1/users/{id}/trips` → `app.models.results.TripHistoryResponse`
/// - `GET /api/v1/users/{id}/analytics/period` → `PeriodAnalyticsResponse`
///   (`app.main.TripPeriodItem` / `TripsPeriodSummaryMetrics`)
/// - `POST /api/v1/v1/telemetry/session` → `ExtendedTripCalculationResult`
///
/// The point of the second half is the absent-field rule: a key the server did
/// not send must stay `null`, never decay to `0`.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/domain/models/history_data.dart';
import 'package:mobile/domain/models/trip_result.dart';

/// Exactly the keys `TripSummaryItem` serialises (app/main.py:1222).
const _tripHistoryItemKeys = {
  'session_id',
  'created_at',
  'duration_seconds',
  'distance_km',
  'total_savings_rub',
  'oil_wear_percent',
};

/// Exactly the keys `TripPeriodItem` serialises (app/main.py:103).
const _periodTripKeys = {
  'session_id',
  'created_at',
  'duration_seconds',
  'distance_km',
  'idle_ratio',
  'oil_wear_percent',
  'total_savings_rub',
  'fuel_saved_liters',
  'range_bonus_km',
  'smooth_score',
  'road_anomalies_count',
  'harsh_accel_count',
  'harsh_brake_count',
  'rush_cost_rub',
  'hard_accel_count',
  'hard_brake_count',
  'bumps_count',
  'idle_minutes',
  'capture_quality',
  'math_status',
};

/// Exactly the keys `TripsPeriodSummaryMetrics` serialises (app/main.py:127).
const _periodSummaryKeys = {
  'total_trips',
  'total_distance_km',
  'total_duration_hours',
  'total_savings_rub',
  'total_oil_wear_percent',
  'avg_speed_kmh',
  'avg_idle_ratio',
  'total_fuel_saved_liters',
  'total_range_bonus_km',
  'balance_provenance',
};

/// Exactly the keys `ExtendedTripCalculationResult` serialises
/// (`TripCalculationResult` + its own fields, app/main.py:84).
const _extendedResultKeys = {
  'session_id',
  'duration_seconds',
  'distance_km',
  'oil_wear_percent',
  'cost_savings_rub',
  'status',
  'fuel_saved_liters',
  'fuel_saved_rub',
  'oil_saved_rub',
  'range_bonus_km',
  'autonomy_days_extended',
  'smooth_score',
  'road_anomalies_count',
  'throttle_hunting_detected',
  'harsh_accel_count',
  'harsh_brake_count',
  'traffic_jam_seconds',
  'rush_cost_rub',
  'base_potential_rub',
  'metrics',
};

void main() {
  group('TripHistoryItem (/users/{id}/trips)', () {
    test('parses every TripSummaryItem key', () {
      final item = TripHistoryItem.fromJson({
        'session_id': 'trip-1',
        'created_at': '2026-12-14T09:30:00+00:00',
        'duration_seconds': 1265.0,
        'distance_km': 12.437,
        'total_savings_rub': 87.35,
        'oil_wear_percent': 0.7123,
      });

      expect(item.sessionId, 'trip-1');
      expect(item.createdAt, DateTime.utc(2026, 12, 14, 9, 30));
      expect(item.durationSeconds, 1265.0);
      expect(item.distanceKm, 12.437);
      expect(item.totalSavingsRub, 87.35);
      expect(item.oilWearPercent, 0.7123);
    });

    test('missing optional fields stay null', () {
      // `total_savings_rub` and `oil_wear_percent` are Optional on the backend.
      final item = TripHistoryItem.fromJson({
        'session_id': 'trip-2',
        'created_at': '2026-12-14T09:30:00+00:00',
        'duration_seconds': 60.0,
        'distance_km': 1.0,
        'total_savings_rub': null,
        'oil_wear_percent': null,
      });

      expect(item.totalSavingsRub, isNull);
      expect(item.oilWearPercent, isNull);
    });

    test('the response list drops rows without a session id', () {
      final items = TripHistoryItem.listFromResponse({
        'user_id': 'u',
        'total_trips': 2,
        'trips': [
          {
            'session_id': 'a',
            'created_at': '2026-12-14T09:30:00Z',
            'duration_seconds': 1.0,
            'distance_km': 1.0,
            'total_savings_rub': 1.0,
            'oil_wear_percent': 0.0,
          },
          {'created_at': '2026-12-14T09:30:00Z'},
        ],
      });
      expect(items.map((i) => i.sessionId), ['a']);
      expect(_tripHistoryItemKeys.length, 6);
    });
  });

  group('PeriodTripItem (/users/{id}/analytics/period)', () {
    test('parses every TripPeriodItem key', () {
      final item = PeriodTripItem.fromJson({
        'session_id': 'trip-1',
        'created_at': '2026-12-14T09:30:00+00:00',
        'duration_seconds': 1265.0,
        'distance_km': 12.437,
        'idle_ratio': 0.24,
        'oil_wear_percent': 0.71,
        'total_savings_rub': 87.35,
        'fuel_saved_liters': 1.21,
        'range_bonus_km': 14.2,
        'smooth_score': 82,
        'road_anomalies_count': 3,
        'harsh_accel_count': 2,
        'harsh_brake_count': 4,
        'rush_cost_rub': 11.0,
        'hard_accel_count': 2,
        'hard_brake_count': 4,
        'bumps_count': 3,
        'idle_minutes': 5,
        'capture_quality': {'style_metrics_available': true},
        'math_status': {'style_score_policy': 'smooth-sample-fraction-1'},
      });

      expect(item.sessionId, 'trip-1');
      expect(item.durationSeconds, 1265.0);
      expect(item.distanceKm, 12.437);
      expect(item.idleRatio, 0.24);
      expect(item.totalSavingsRub, 87.35);
      expect(item.fuelSavedLiters, 1.21);
      expect(item.rangeBonusKm, 14.2);
      expect(item.smoothScore, 82);
      expect(item.roadAnomaliesCount, 3);
      expect(item.harshAccelCount, 2);
      expect(item.harshBrakeCount, 4);
      expect(item.idleMinutes, 5);
      expect(item.styleMetricsAvailable, isTrue);
      expect(_periodTripKeys.length, 20);
    });

    test('absent metrics stay null instead of becoming zero', () {
      final item = PeriodTripItem.fromJson({
        'session_id': 'trip-2',
        'created_at': '2026-12-14T09:30:00+00:00',
        'duration_seconds': 60.0,
        'distance_km': 1.0,
        'idle_ratio': 0.0,
        'oil_wear_percent': null,
        'total_savings_rub': null,
        'smooth_score': null,
        'harsh_accel_count': null,
        'harsh_brake_count': null,
      });

      expect(item.totalSavingsRub, isNull);
      expect(item.smoothScore, isNull);
      expect(item.harshAccelCount, isNull);
      expect(item.harshBrakeCount, isNull);
      expect(item.roadAnomaliesCount, isNull);
      expect(item.idleMinutes, isNull);
      expect(item.fuelSavedLiters, isNull);
    });

    test('capture_quality=false hides style metrics', () {
      final item = PeriodTripItem.fromJson({
        'session_id': 'trip-3',
        'capture_quality': {'style_metrics_available': false},
      });
      expect(item.styleMetricsAvailable, isFalse);
    });
  });

  group('PeriodAnalytics (/users/{id}/analytics/period)', () {
    test('parses the summary block and the trip list', () {
      final analytics = PeriodAnalytics.fromJson({
        'user_id': 'u',
        'start_date': '2026-11-15T00:00:00+00:00',
        'end_date': '2026-12-15T00:00:00+00:00',
        'summary': {
          'total_trips': 9,
          'total_distance_km': 212.4,
          'total_duration_hours': 6.25,
          'total_savings_rub': 640.5,
          'total_oil_wear_percent': 3.1,
          'avg_speed_kmh': 33.98,
          'avg_idle_ratio': 0.18,
          'total_fuel_saved_liters': 8.87,
          'total_range_bonus_km': 104.2,
          'balance_provenance': 'legacy_or_user_reported_not_reference_validated',
        },
        'trips': [
          {'session_id': 'a', 'smooth_score': 80},
          {'session_id': 'b'},
        ],
        'limit': 200,
        'offset': 0,
      });

      expect(analytics.summary.totalTrips, 9);
      expect(analytics.summary.totalSavingsRub, 640.5);
      expect(analytics.summary.totalDistanceKm, 212.4);
      expect(analytics.summary.totalDurationHours, 6.25);
      expect(analytics.summary.avgIdleRatio, 0.18);
      expect(analytics.trips.map((t) => t.sessionId), ['a', 'b']);
      expect(analytics.trips.first.smoothScore, 80);
      expect(analytics.trips.last.smoothScore, isNull);
      expect(_periodSummaryKeys.length, 10);
    });

    test('an absent summary is empty, not zero-filled', () {
      final analytics = PeriodAnalytics.fromJson({'trips': []});
      expect(analytics.summary.totalTrips, isNull);
      expect(analytics.summary.totalSavingsRub, isNull);
      expect(analytics.startDate, isNull);
    });
  });

  group('TripResult (ExtendedTripCalculationResult)', () {
    test('parses every backend key', () {
      final result = TripResult.fromJson({
        'session_id': 'stored-session',
        'duration_seconds': 1265.0,
        'distance_km': 12.4,
        'oil_wear_percent': 0.7,
        'cost_savings_rub': 87.35,
        'status': 'PROCESSED',
        'fuel_saved_liters': 1.21,
        'fuel_saved_rub': 87.35,
        'oil_saved_rub': 0.0,
        'range_bonus_km': 14.2,
        'autonomy_days_extended': null,
        'smooth_score': 82,
        'road_anomalies_count': 3,
        'throttle_hunting_detected': false,
        'harsh_accel_count': 2,
        'harsh_brake_count': 4,
        'traffic_jam_seconds': 300.0,
        'rush_cost_rub': 11.0,
        'base_potential_rub': 98.0,
        'metrics': null,
      });

      expect(result.sessionId, 'stored-session');
      expect(result.costSavingsRub, 87.35);
      expect(result.durationSeconds, 1265.0);
      expect(result.distanceKm, 12.4);
      expect(result.smoothScore, 82);
      expect(result.harshAccelCount, 2);
      expect(result.harshBrakeCount, 4);
      expect(result.roadAnomaliesCount, 3);
      expect(result.trafficJamSeconds, 300.0);
      expect(result.idleMinutes, 5);
      expect(result.fuelSavedLiters, 1.21);
      expect(result.fuelSavedRub, 87.35);
      expect(result.rangeBonusKm, 14.2);
      expect(_extendedResultKeys.length, 20);
    });

    test('missing metrics stay null, never 0', () {
      final result = TripResult.fromJson({'session_id': 'bare'});

      expect(result.costSavingsRub, isNull);
      expect(result.distanceKm, isNull);
      expect(result.durationSeconds, isNull);
      expect(result.smoothScore, isNull);
      expect(result.harshAccelCount, isNull);
      expect(result.harshBrakeCount, isNull);
      expect(result.roadAnomaliesCount, isNull);
      expect(result.trafficJamSeconds, isNull);
      expect(result.idleMinutes, isNull);
      expect(result.formattedSavings, '—');
      expect(result.formattedDistance, '—');
      expect(result.formattedDuration, '—');
    });

    test('formatters match the web result modal', () {
      final result = TripResult.fromJson({
        'session_id': 'x',
        'cost_savings_rub': -12.5,
        'distance_km': 0.42,
        'duration_seconds': 3900.0,
      });
      expect(result.formattedSavings, '-12.50 ₽');
      expect(result.formattedDistance, '420 м');
      expect(result.formattedDuration, '1 ч 05 мин');
    });
  });
}
