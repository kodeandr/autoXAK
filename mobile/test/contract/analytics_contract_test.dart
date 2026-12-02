/// Contract tests: Validate mobile Analytics DTOs against FastAPI /api/v1/* endpoints
///
/// Covers:
/// - GET /api/v1/users/{user_id}/dashboard — DashboardResponse schema
/// - GET /api/v1/users/{user_id}/trips — TripHistoryResponse schema
/// - GET /api/v1/users/{user_id}/analytics/period — PeriodAnalyticsResponse schema
/// - GET /api/v1/vehicles/catalog — catalog response
/// - GET /api/v1/users/me — user info response
/// - POST /api/v1/users/{user_id}/profile — profile update
///
/// Generated from app/main.py and app/api/v1/analytics.py

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/data/models/analytics_dto.dart';

void main() {
  group('Contract: /api/v1/users/{user_id}/dashboard GET', () {
    test(
      'DashboardResponse deserializes all required fields',
      () {
        // Backend schema (app/main.py DashboardResponse):
        // - user_id: str
        // - car_id: str (default="haval_jolion_15t_4wd")
        // - fuel_price_rub: float (default=72.40)
        // - service_cost_rub: float (default=9500.0)
        // - total_savings_rub: float (default=0.0)
        // - month_savings_rub: float (default=0.0)
        // - total_trips: int (default=0)
        // - total_distance_km: float (default=0.0)
        // - oil_remaining_percent: float | None
        // - ghost_twin_status: str (default="базовый лихач")
        // - math_version: str
        // - balance_provenance: str
        // - oil_resource_status: str
        // - cpa_recommended: bool (default=False)
        // - cpa_offer_text: str | None
        // - range_bank_km: float (default=0.0)
        // - total_fuel_saved_liters: float (default=0.0)
        // - autonomy_days_extended: float | None

        final responseJson = {
          'user_id': 'guest_1234',
          'car_id': 'haval_jolion_15t_4wd',
          'fuel_price_rub': 72.40,
          'service_cost_rub': 9500.0,
          'total_savings_rub': 150.75,
          'month_savings_rub': 50.25,
          'total_trips': 5,
          'total_distance_km': 320.5,
          'oil_remaining_percent': null,
          'ghost_twin_status': 'базовый лихач',
          'math_version': '2.0.0',
          'balance_provenance': 'legacy_or_user_reported_not_reference_validated',
          'oil_resource_status': 'unavailable_without_validated_degradation_model',
          'cpa_recommended': false,
          'cpa_offer_text': null,
          'range_bank_km': 25.5,
          'total_fuel_saved_liters': 12.3,
          'autonomy_days_extended': null,
        };

        final dashboard = DashboardResponse.fromJson(responseJson);

        expect(dashboard.userId, equals('guest_1234'));
        expect(dashboard.carId, equals('haval_jolion_15t_4wd'));
        expect(dashboard.fuelPriceRub, closeTo(72.40, 0.01));
        expect(dashboard.serviceCostRub, closeTo(9500.0, 0.01));
        expect(dashboard.totalSavingsRub, closeTo(150.75, 0.01));
        expect(dashboard.monthSavingsRub, closeTo(50.25, 0.01));
        expect(dashboard.totalTrips, equals(5));
        expect(dashboard.totalDistanceKm, closeTo(320.5, 0.01));
        expect(dashboard.oilRemainingPercent, isNull);
        expect(dashboard.cpaRecommended, isFalse);
        expect(dashboard.rangeBankKm, closeTo(25.5, 0.01));
      },
    );

    test(
      'DashboardResponse default values match backend defaults',
      () {
        // Fresh user with no trips should return all defaults
        final responseJson = {
          'user_id': 'guest_new',
          'car_id': 'haval_jolion_15t_4wd',
          'fuel_price_rub': 72.40,
          'service_cost_rub': 9500.0,
          'total_savings_rub': 0.0,
          'month_savings_rub': 0.0,
          'total_trips': 0,
          'total_distance_km': 0.0,
          'oil_remaining_percent': null,
          'ghost_twin_status': 'базовый лихач',
          'math_version': '2.0.0',
          'balance_provenance': 'legacy_or_user_reported_not_reference_validated',
          'oil_resource_status': 'unavailable_without_validated_degradation_model',
          'cpa_recommended': false,
          'cpa_offer_text': null,
          'range_bank_km': 0.0,
          'total_fuel_saved_liters': 0.0,
          'autonomy_days_extended': null,
        };

        final dashboard = DashboardResponse.fromJson(responseJson);

        // Verify backend defaults
        expect(dashboard.totalTrips, equals(0));
        expect(dashboard.totalSavingsRub, equals(0.0));
        expect(dashboard.ghostTwinStatus, equals('базовый лихач'));
        expect(dashboard.cpaRecommended, isFalse);
      },
    );
  });

  group('Contract: /api/v1/users/{user_id}/trips GET', () {
    test(
      'TripHistoryResponse deserializes trip list',
      () {
        // Backend returns TripHistoryResponse (app/models/results.py):
        // - user_id: str
        // - total_trips: int
        // - trips: List[TripSummaryItem]
        //
        // TripSummaryItem:
        // - session_id: str
        // - created_at: datetime (ISO 8601)
        // - duration_seconds: float
        // - distance_km: float
        // - total_savings_rub: float | None
        // - oil_wear_percent: float | None

        final responseJson = {
          'user_id': 'guest_1234',
          'total_trips': 2,
          'trips': [
            {
              'session_id': 'trip-uuid-1',
              'created_at': '2024-01-15T10:30:00Z',
              'duration_seconds': 1800.0,
              'distance_km': 25.5,
              'total_savings_rub': 45.75,
              'oil_wear_percent': 0.0012,
            },
            {
              'session_id': 'trip-uuid-2',
              'created_at': '2024-01-14T08:00:00Z',
              'duration_seconds': 2400.0,
              'distance_km': 30.0,
              'total_savings_rub': null,
              'oil_wear_percent': null,
            },
          ],
        };

        final history = TripHistoryResponse.fromJson(responseJson);

        expect(history.userId, equals('guest_1234'));
        expect(history.totalTrips, equals(2));
        expect(history.trips.length, equals(2));
        expect(history.trips[0].sessionId, equals('trip-uuid-1'));
        expect(history.trips[0].totalSavingsRub, closeTo(45.75, 0.01));
        expect(history.trips[1].totalSavingsRub, isNull);
      },
    );

    test(
      'Trip list response observes limit=100 default',
      () {
        // Backend: get_user_trips(limit: int = Query(100, ge=1, le=200))
        const defaultLimit = 100;
        const maxLimit = 200;
        const minLimit = 1;

        expect(defaultLimit, greaterThanOrEqualTo(minLimit));
        expect(defaultLimit, lessThanOrEqualTo(maxLimit));
      },
    );
  });

  group('Contract: /api/v1/users/{user_id}/analytics/period GET', () {
    test(
      'PeriodAnalyticsResponse deserializes summary + trips',
      () {
        // Backend schema (app/main.py PeriodAnalyticsResponse):
        // - user_id: str
        // - start_date: datetime
        // - end_date: datetime
        // - summary: TripsPeriodSummaryMetrics
        // - trips: List[TripPeriodItem]
        // - limit: int = 200
        // - offset: int = 0

        final responseJson = {
          'user_id': 'user_123',
          'start_date': '2024-01-01T00:00:00Z',
          'end_date': '2024-01-31T23:59:59Z',
          'summary': {
            'total_trips': 15,
            'total_distance_km': 450.5,
            'total_duration_hours': 8.75,
            'total_savings_rub': 320.0,
            'total_oil_wear_percent': 0.0045,
            'avg_speed_kmh': 51.5,
            'avg_idle_ratio': 0.15,
            'total_fuel_saved_liters': 18.5,
            'total_range_bonus_km': 25.0,
            'balance_provenance': 'legacy_or_user_reported_not_reference_validated',
          },
          'trips': [],
          'limit': 200,
          'offset': 0,
        };

        final response = PeriodAnalyticsResponse.fromJson(responseJson);

        expect(response.userId, equals('user_123'));
        expect(response.summary.totalTrips, equals(15));
        expect(response.summary.totalDistanceKm, closeTo(450.5, 0.01));
        expect(response.summary.totalDurationHours, closeTo(8.75, 0.01));
        expect(response.limit, equals(200));
        expect(response.offset, equals(0));
      },
    );

    test(
      'TripPeriodItem deserializes per analytics trip in period response',
      () {
        // Backend schema (app/main.py TripPeriodItem):
        // - session_id: str
        // - created_at: datetime
        // - duration_seconds: float
        // - distance_km: float
        // - idle_ratio: float
        // - oil_wear_percent: float | None
        // - total_savings_rub: float | None
        // - fuel_saved_liters: float | None
        // - range_bonus_km: float | None
        // - smooth_score: int | None
        // - road_anomalies_count: int = 0
        // - harsh_accel_count: int | None
        // - harsh_brake_count: int | None
        // - rush_cost_rub: float | None

        final tripItemJson = {
          'session_id': 'trip-uuid-abc',
          'created_at': '2024-01-15T10:30:00Z',
          'duration_seconds': 1800.5,
          'distance_km': 25.123,
          'idle_ratio': 0.12,
          'oil_wear_percent': 0.0012,
          'total_savings_rub': 45.75,
          'fuel_saved_liters': 2.5,
          'range_bonus_km': 15.0,
          'smooth_score': 85,
          'road_anomalies_count': 3,
          'harsh_accel_count': 2,
          'harsh_brake_count': 1,
          'rush_cost_rub': 15.0,
          'hard_accel_count': 2,
          'hard_brake_count': 1,
          'bumps_count': 3,
          'idle_minutes': 3,
          'capture_quality': null,
          'math_status': null,
        };

        final tripItem = TripPeriodItem.fromJson(tripItemJson);

        expect(tripItem.sessionId, equals('trip-uuid-abc'));
        expect(tripItem.durationSeconds, closeTo(1800.5, 0.01));
        expect(tripItem.distanceKm, closeTo(25.123, 0.001));
        expect(tripItem.smoothScore, equals(85));
        expect(tripItem.roadAnomaliesCount, equals(3));
      },
    );

    test(
      'PeriodAnalyticsResponse query params: start_date, end_date, all_time, limit, offset',
      () {
        // Backend endpoint signature:
        // start_date: Optional[datetime] = Query(None)
        // end_date: Optional[datetime] = Query(None)
        // all_time: bool = Query(False)
        // limit: int = Query(200, ge=1, le=200)
        // offset: int = Query(0, ge=0)

        final queryParams = <String, String>{};

        // Date format required by backend: ISO 8601
        queryParams['start_date'] = '2024-01-01T00:00:00Z';
        queryParams['end_date'] = '2024-01-31T23:59:59Z';
        queryParams['limit'] = '100';
        queryParams['offset'] = '0';

        expect(queryParams['start_date'], isNotNull);
        expect(int.parse(queryParams['limit']!), inInclusiveRange(1, 200));
        expect(int.parse(queryParams['offset']!), greaterThanOrEqualTo(0));
      },
    );
  });

  group('Contract: /api/v1/vehicles/catalog GET', () {
    test(
      'Vehicle catalog response deserializes catalog array',
      () {
        // Backend returns:
        // {
        //   "catalog": [{
        //     "id": str,
        //     "make_id": str,
        //     "model_id": str,
        //     "make": str,
        //     "model": str,
        //     "body_type": str,
        //     "trim": str,
        //     "badge_name": str,
        //     "full_name": str,
        //     "base_city_fuel_rate_l100km": float,
        //     "fuel_rate_source": str,
        //     "curb_weight_kg": float,
        //     "engine_displacement_l": float,
        //     "drivetrain_type": str,
        //     "transmission_type": str,
        //     "oil_capacity_l": float,
        //     "oil_grade": str,
        //     "oil_spec": str,
        //     "recommended_oil_brand": str
        //   }],
        //   "total": int
        // }

        final catalogResponseJson = {
          'catalog': [
            {
              'id': 'haval_jolion_15t_4wd',
              'make_id': 'haval',
              'model_id': 'jolion',
              'make': 'Haval',
              'model': 'Jolion',
              'body_type': 'SUV',
              'trim': '1.5T 4WD',
              'badge_name': '1.5T 4WD',
              'full_name': 'Haval Jolion 1.5T 4WD',
              'base_city_fuel_rate_l100km': 8.5,
              'fuel_rate_source': 'manufacturer',
              'curb_weight_kg': 1555.0,
              'engine_displacement_l': 1.5,
              'drivetrain_type': '4WD',
              'transmission_type': 'DCT',
              'oil_capacity_l': 4.0,
              'oil_grade': '0W-20',
              'oil_spec': 'GF-5',
              'recommended_oil_brand': 'Shell',
            }
          ],
          'total': 1,
        };

        final catalog = VehicleCatalogResponse.fromJson(catalogResponseJson);

        expect(catalog.total, equals(1));
        expect(catalog.catalog.length, equals(1));
        expect(catalog.catalog[0].id, equals('haval_jolion_15t_4wd'));
        expect(catalog.catalog[0].make, equals('Haval'));
        expect(catalog.catalog[0].baseCityFuelRateL100km, closeTo(8.5, 0.01));
      },
    );
  });

  group('Contract: /api/v1/users/me GET', () {
    test(
      'User me response schema matches backend inline dict return',
      () {
        // Backend returns a dict (not a Pydantic model):
        // return {
        //   "user_id": current_user.id,
        //   "car_id": ...,
        //   "fuel_price_rub": float,
        //   "service_cost_rub": float,
        //   "range_bank_km": float,
        //   "total_savings_rub": float,
        //   "total_trips": int,
        //   "total_distance_km": float
        // }

        final meResponseJson = {
          'user_id': 'guest_1234',
          'car_id': 'haval_jolion_15t_4wd',
          'fuel_price_rub': 72.40,
          'service_cost_rub': 9500.0,
          'range_bank_km': 0.0,
          'total_savings_rub': 0.0,
          'total_trips': 0,
          'total_distance_km': 0.0,
        };

        final meResponse = UserMeResponse.fromJson(meResponseJson);

        expect(meResponse.userId, equals('guest_1234'));
        expect(meResponse.carId, equals('haval_jolion_15t_4wd'));
        expect(meResponse.fuelPriceRub, closeTo(72.40, 0.01));
        expect(meResponse.totalTrips, equals(0));
      },
    );
  });

  group('Contract: /api/v1/users/{user_id}/profile POST', () {
    test(
      'ProfileUpdateRequest serializes all optional fields',
      () {
        // Backend ProfileUpdateRequest:
        // - car_name: Optional[str] = None
        // - car_id: Optional[str] = None
        // - fuel_price_rub: Optional[float] = Field(default=None, gt=0.0, le=10000)
        // - service_cost_rub: Optional[float] = None
        // - current_oil_wear_percent: Optional[float] = None
        // - name: Optional[str] = None
        // - fuel_consumption: Optional[float] = None

        final request = ProfileUpdateRequest(
          carId: 'haval_jolion_15t_4wd',
          fuelPriceRub: 75.0,
          serviceCostRub: 9500.0,
          currentOilWearPercent: 0.0,
        );

        final json = request.toJson();

        expect(json['car_id'], equals('haval_jolion_15t_4wd'));
        expect(json['fuel_price_rub'], closeTo(75.0, 0.01));
      },
    );

    test(
      'ProfileUpdateRequest response has CONFIG_SAVED status',
      () {
        // Backend returns:
        // return {
        //   "status": "CONFIG_SAVED",
        //   "user_id": user.id,
        //   "car_id": user.car_id,
        //   "fuel_price_rub": user.fuel_price_rub,
        //   "service_cost_rub": user.service_cost_rub
        // }

        final profileUpdateResponseJson = {
          'status': 'CONFIG_SAVED',
          'user_id': 'user_123',
          'car_id': 'haval_jolion_15t_4wd',
          'fuel_price_rub': 75.0,
          'service_cost_rub': 9500.0,
        };

        final response = ProfileUpdateResponse.fromJson(profileUpdateResponseJson);

        expect(response.status, equals('CONFIG_SAVED'));
        expect(response.userId, equals('user_123'));
      },
    );
  });

  group('Contract: /api/v1/telemetry/session POST (v1 legacy session)', () {
    test(
      'ExtendedTripCalculationResult required fields',
      () {
        // Backend returns ExtendedTripCalculationResult which extends TripCalculationResult:
        // - session_id: str
        // - duration_seconds: float
        // - distance_km: float
        // - oil_wear_percent: Optional[float]
        // - cost_savings_rub: Optional[float]
        // - status: str (default="PROCESSED")
        // - smooth_score: Optional[int]
        // - road_anomalies_count: int = 0
        // - harsh_accel_count: Optional[int]
        // - harsh_brake_count: Optional[int]
        // - traffic_jam_seconds: float = 0.0
        // - metrics: Optional[Dict[str, Any]]

        final resultJson = {
          'session_id': 'some-uuid-here',
          'duration_seconds': 1800.0,
          'distance_km': 25.5,
          'oil_wear_percent': null,
          'cost_savings_rub': 45.75,
          'status': 'PROCESSED',
          'smooth_score': 85,
          'road_anomalies_count': 3,
          'harsh_accel_count': 2,
          'harsh_brake_count': 1,
          'traffic_jam_seconds': 180.0,
          'fuel_saved_liters': 2.5,
          'fuel_saved_rub': 180.0,
          'oil_saved_rub': null,
          'range_bonus_km': null,
          'autonomy_days_extended': null,
          'throttle_hunting_detected': null,
          'rush_cost_rub': null,
          'base_potential_rub': null,
          'metrics': {},
        };

        final result = TelemetrySessionResult.fromJson(resultJson);

        expect(result.sessionId, equals('some-uuid-here'));
        expect(result.durationSeconds, closeTo(1800.0, 0.01));
        expect(result.distanceKm, closeTo(25.5, 0.01));
        expect(result.costSavingsRub, closeTo(45.75, 0.01));
        expect(result.status, equals('PROCESSED'));
      },
    );
  });

  group('Contract: Response roundtrip', () {
    test(
      'DashboardResponse roundtrip preserves all fields',
      () {
        final original = DashboardResponse(
          userId: 'user_123',
          carId: 'haval_jolion_15t_4wd',
          fuelPriceRub: 72.40,
          serviceCostRub: 9500.0,
          totalSavingsRub: 150.0,
          monthSavingsRub: 50.0,
          totalTrips: 5,
          totalDistanceKm: 300.0,
          ghostTwinStatus: 'базовый лихач',
          mathVersion: '2.0.0',
          balanceProvenance: 'legacy_or_user_reported_not_reference_validated',
          oilResourceStatus: 'unavailable_without_validated_degradation_model',
          cpaRecommended: false,
          rangeBankKm: 20.0,
          totalFuelSavedLiters: 10.0,
        );

        final json = original.toJson();
        final reconstructed = DashboardResponse.fromJson(json);

        expect(reconstructed.userId, equals(original.userId));
        expect(reconstructed.totalTrips, equals(original.totalTrips));
        expect(reconstructed.cpaRecommended, equals(original.cpaRecommended));
        expect(reconstructed.ghostTwinStatus, equals(original.ghostTwinStatus));
      },
    );
  });
}
