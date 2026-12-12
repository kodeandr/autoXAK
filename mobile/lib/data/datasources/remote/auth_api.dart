import 'package:dio/dio.dart';
import '../../models/auth_dto.dart';

/// Auth API client for /api/v1/auth/* endpoints
class AuthApi {
  final Dio dio;

  AuthApi(this.dio);

  /// POST /api/v1/auth/guest
  Future<AuthTokenResponse> continueAsGuest({
    String? guestId,
    String? carId,
  }) async {
    try {
      final response = await dio.post(
        '/api/v1/auth/guest',
        data: GuestRequest(
          guestId: guestId,
          carId: carId ?? 'haval_jolion_15t_4wd',
        ).toJson(),
      );
      return AuthTokenResponse.fromJson(response.data);
    } on DioException catch (e) {
      _handleDioError(e);
      rethrow;
    }
  }

  /// POST /api/v1/auth/register
  Future<AuthTokenResponse> register({
    required String login,
    required String password,
    String? guestToken,
    String? guestId,
  }) async {
    try {
      final options = Options(
        headers: guestToken != null
            ? {'Authorization': 'Bearer $guestToken'}
            : null,
      );
      final response = await dio.post(
        '/api/v1/auth/register',
        data: CredentialsRequest(
          login: login,
          password: password,
          guestId: guestId,
        ).toJson(),
        options: options,
      );
      return AuthTokenResponse.fromJson(response.data);
    } on DioException catch (e) {
      _handleDioError(e);
      rethrow;
    }
  }

  /// POST /api/v1/auth/login
  Future<AuthTokenResponse> login({
    required String login,
    required String password,
    String? guestToken,
    String? guestId,
  }) async {
    try {
      final options = Options(
        headers: guestToken != null
            ? {'Authorization': 'Bearer $guestToken'}
            : null,
      );
      final response = await dio.post(
        '/api/v1/auth/login',
        data: CredentialsRequest(
          login: login,
          password: password,
          guestId: guestId,
        ).toJson(),
        options: options,
      );
      return AuthTokenResponse.fromJson(response.data);
    } on DioException catch (e) {
      _handleDioError(e);
      rethrow;
    }
  }

  /// GET /api/v1/auth/me (verify/refresh session)
  Future<AuthTokenResponse> getMe() async {
    try {
      final response = await dio.get('/api/v1/auth/me');
      return AuthTokenResponse.fromJson(response.data);
    } on DioException catch (e) {
      _handleDioError(e);
      rethrow;
    }
  }

  void _handleDioError(DioException e) {
    // Log or handle specific error codes as needed
    // 429 = rate limit (brute-force lockout) — Retry-After in headers
    // 401 = unauthorized
    // 400/409/422 = validation error
  }
}
