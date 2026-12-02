/// Profile, dashboard, vehicle, and analytics API client
library;

import 'package:dio/dio.dart';

class ProfileApi {
  final Dio _dio;
  ProfileApi(this._dio);

  /// GET /api/v1/users/me — current user info
  Future<Map<String, dynamic>> getMe() async {
    final r = await _dio.get('/api/v1/users/me');
    return r.data as Map<String, dynamic>;
  }

  /// GET /api/v1/users/{user_id}/profile
  Future<Map<String, dynamic>> getProfile(String userId) async {
    final r = await _dio.get('/api/v1/users/$userId/profile');
    return r.data as Map<String, dynamic>;
  }

  /// POST /api/v1/users/{user_id}/profile
  Future<Map<String, dynamic>> updateProfile(
    String userId,
    Map<String, dynamic> data,
  ) async {
    final r = await _dio.post(
      '/api/v1/users/$userId/profile',
      data: data,
    );
    return r.data as Map<String, dynamic>;
  }

  /// GET /api/v1/users/{user_id}/dashboard — pre-trip dashboard data
  Future<Map<String, dynamic>> getDashboard(String userId) async {
    final r = await _dio.get('/api/v1/users/$userId/dashboard');
    return r.data as Map<String, dynamic>;
  }

  /// GET /api/v1/users/{user_id}/trips — trip history list
  Future<Map<String, dynamic>> getTripsHistory(
    String userId, {
    int limit = 100,
  }) async {
    final r = await _dio.get(
      '/api/v1/users/$userId/trips',
      queryParameters: {'limit': limit},
    );
    return r.data as Map<String, dynamic>;
  }

  /// GET /api/v1/users/{user_id}/analytics/period — period analytics (7/30 days)
  Future<Map<String, dynamic>> getAnalyticsPeriod(
    String userId, {
    int days = 7,
    String? startDate,
    String? endDate,
    int limit = 200,
    int offset = 0,
  }) async {
    final params = {
      'limit': limit,
      'offset': offset,
      if (startDate != null) 'start_date': startDate,
      if (endDate != null) 'end_date': endDate,
      if (startDate == null && endDate == null) 'all_time': 'true',
    };
    final r = await _dio.get(
      '/api/v1/users/$userId/analytics/period',
      queryParameters: params,
    );
    return r.data as Map<String, dynamic>;
  }

  /// GET /api/v1/users/{user_id}/progress — weekly/monthly smoothness progress
  Future<Map<String, dynamic>> getProgress(
    String userId, {
    int days = 7,
    int utcOffsetMinutes = 0,
  }) async {
    final r = await _dio.get(
      '/api/v1/users/$userId/progress',
      queryParameters: {
        'days': days,
        'utc_offset_minutes': utcOffsetMinutes,
      },
    );
    return r.data as Map<String, dynamic>;
  }

  /// GET /api/v1/vehicles/catalog — vehicle catalog
  Future<Map<String, dynamic>> getVehicleCatalog() async {
    final r = await _dio.get('/api/v1/vehicles/catalog');
    return r.data as Map<String, dynamic>;
  }

  /// POST /api/v1/vehicles/synthesize — synthesize custom vehicle
  Future<Map<String, dynamic>> synthesizeVehicle(
    Map<String, dynamic> params,
  ) async {
    final r = await _dio.post('/api/v1/vehicles/synthesize', data: params);
    return r.data as Map<String, dynamic>;
  }
}
