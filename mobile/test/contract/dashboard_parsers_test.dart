/// Contract tests for the two cockpit endpoints.
///
/// - GET /api/v1/users/{user_id}/dashboard — app.main.DashboardResponse
/// - GET /api/v1/users/{user_id}/progress  — app.services.progress.summarize_progress
///
/// The point of these tests is the *split*: savings and trip counts are
/// dashboard-only, smoothness scores are progress-only. Reading
/// `total_savings_rub` or `ghost_status` from /progress would be inventing
/// fields the endpoint never returns.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/domain/models/dashboard_snapshot.dart';

/// Exactly the keys `DashboardResponse` serialises (app/main.py:150).
const _dashboardKeys = {
  'user_id',
  'car_id',
  'fuel_price_rub',
  'service_cost_rub',
  'total_savings_rub',
  'month_savings_rub',
  'total_trips',
  'total_distance_km',
  'oil_remaining_percent',
  'ghost_twin_status',
  'math_version',
  'balance_provenance',
  'oil_resource_status',
  'cpa_recommended',
  'cpa_offer_text',
  'range_bank_km',
  'total_fuel_saved_liters',
  'autonomy_days_extended',
};

/// Exactly the keys `summarize_progress` returns (app/services/progress.py:28).
const _progressKeys = {
  'days',
  'policy',
  'trip_count',
  'average',
  'previous_average',
  'delta',
  'sufficient_data',
  'points',
  'period_start',
  'period_end',
};

const _pointKeys = {'date', 'score'};

void main() {
  group('DashboardSnapshot', () {
    test('parses every DashboardResponse key', () {
      final json = {
        'user_id': 'user_1',
        'car_id': 'haval_jolion_15t_4wd',
        'fuel_price_rub': 72.4,
        'service_cost_rub': 9500.0,
        'total_savings_rub': 1284.5,
        'month_savings_rub': 318.25,
        'total_trips': 27,
        'total_distance_km': 812.4,
        'oil_remaining_percent': null,
        'ghost_twin_status': 'базовый лихач',
        'math_version': '2.0.0',
        'balance_provenance': 'legacy_or_user_reported_not_reference_validated',
        'oil_resource_status':
            'unavailable_without_validated_degradation_model',
        'cpa_recommended': false,
        'cpa_offer_text': null,
        'range_bank_km': 46.5,
        'total_fuel_saved_liters': 5.75,
        'autonomy_days_extended': null,
      };
      // Guard the fixture itself: if the server schema grows, this set fails.
      expect(json.keys.toSet(), _dashboardKeys);

      final snapshot = DashboardSnapshot.fromJson(json);
      expect(snapshot.userId, 'user_1');
      expect(snapshot.carId, 'haval_jolion_15t_4wd');
      expect(snapshot.fuelPriceRub, 72.4);
      expect(snapshot.serviceCostRub, 9500.0);
      expect(snapshot.totalSavingsRub, 1284.5);
      expect(snapshot.monthSavingsRub, 318.25);
      expect(snapshot.totalTrips, 27);
      expect(snapshot.totalDistanceKm, 812.4);
      expect(snapshot.oilRemainingPercent, isNull);
      expect(snapshot.ghostTwinStatus, 'базовый лихач');
      expect(snapshot.mathVersion, '2.0.0');
      expect(snapshot.cpaRecommended, isFalse);
      expect(snapshot.rangeBankKm, 46.5);
      expect(snapshot.totalFuelSavedLiters, 5.75);
      expect(snapshot.autonomyDaysExtended, isNull);
    });

    test('missing metrics stay null instead of becoming zero', () {
      final snapshot = DashboardSnapshot.fromJson({'user_id': 'user_1'});
      expect(snapshot.carId, isNull);
      expect(snapshot.totalSavingsRub, isNull);
      expect(snapshot.monthSavingsRub, isNull);
      expect(snapshot.totalTrips, isNull);
      expect(snapshot.totalDistanceKm, isNull);
      expect(snapshot.rangeBankKm, isNull);
      expect(snapshot.totalFuelSavedLiters, isNull);
      expect(snapshot.ghostTwinStatus, isNull);
      expect(snapshot.cpaRecommended, isNull);
    });

    test('integers from JSON decode as numbers, not strings', () {
      final snapshot = DashboardSnapshot.fromJson({
        'user_id': 'user_1',
        'total_trips': 0,
        'total_distance_km': 0,
        'total_savings_rub': 0,
      });
      // A genuine server-side zero is data, and must survive as zero.
      expect(snapshot.totalTrips, 0);
      expect(snapshot.totalDistanceKm, 0.0);
      expect(snapshot.totalSavingsRub, 0.0);
    });

    test('blank ghost status is treated as absent', () {
      final snapshot = DashboardSnapshot.fromJson({
        'user_id': 'user_1',
        'ghost_twin_status': '   ',
      });
      expect(snapshot.ghostTwinStatus, isNull);
    });
  });

  group('ProgressSnapshot', () {
    test('parses every summarize_progress key', () {
      final json = {
        'days': 7,
        'policy': 'smooth-sample-fraction-1',
        'trip_count': 9,
        'average': 78.4,
        'previous_average': 71.0,
        'delta': 7.4,
        'sufficient_data': true,
        'points': [
          {'date': '2026-12-09', 'score': null},
          {'date': '2026-12-10', 'score': 76.0},
        ],
        'period_start': '2026-12-09',
        'period_end': '2026-12-15',
      };
      expect(json.keys.toSet(), _progressKeys);
      for (final point in json['points'] as List) {
        expect((point as Map).keys.toSet(), _pointKeys);
      }

      final snapshot = ProgressSnapshot.fromJson(json);
      expect(snapshot.days, 7);
      expect(snapshot.policy, 'smooth-sample-fraction-1');
      expect(snapshot.tripCount, 9);
      expect(snapshot.average, 78.4);
      expect(snapshot.previousAverage, 71.0);
      expect(snapshot.delta, 7.4);
      expect(snapshot.sufficientData, isTrue);
      expect(snapshot.points, hasLength(2));
      expect(snapshot.points.first.score, isNull);
      expect(snapshot.points.last.score, 76.0);
      expect(snapshot.periodStart, '2026-12-09');
      expect(snapshot.periodEnd, '2026-12-15');
    });

    test('an empty week leaves average and delta null', () {
      final snapshot = ProgressSnapshot.fromJson({
        'days': 7,
        'policy': 'smooth-sample-fraction-1',
        'trip_count': 0,
        'average': null,
        'previous_average': null,
        'delta': null,
        'sufficient_data': false,
        'points': [],
        'period_start': '2026-12-09',
        'period_end': '2026-12-15',
      });
      expect(snapshot.tripCount, 0);
      expect(snapshot.average, isNull);
      expect(snapshot.delta, isNull);
      expect(snapshot.sufficientData, isFalse);
      expect(snapshot.points, isEmpty);
    });

    test('never exposes savings or ghost status', () {
      // The endpoint does not return them; a caller that reached for them
      // would have to invent values. The model simply has no such field.
      final snapshot = ProgressSnapshot.fromJson({
        'days': 7,
        'policy': 'smooth-sample-fraction-1',
        'trip_count': 3,
        'average': 80.0,
        'delta': null,
        'sufficient_data': false,
        'points': [],
      });
      expect(snapshot.tripCount, 3);
      // Extra keys in the payload are ignored, not mapped onto other metrics.
      final withExtras = ProgressSnapshot.fromJson({
        'days': 7,
        'total_savings_rub': 450.0,
        'ghost_status': 'базовый лихач',
        'points': [],
      });
      expect(withExtras.average, isNull);
      expect(withExtras.tripCount, isNull);
    });
  });
}
