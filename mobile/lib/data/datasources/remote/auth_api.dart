import 'package:dio/dio.dart';
import '../../../domain/models/auth_exception.dart';
import '../../models/auth_dto.dart';

/// Auth API client for /api/v1/auth/* endpoints.
///
/// Every failure surfaces as [AuthException] so callers never have to inspect
/// raw `DioException` strings to know what went wrong.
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
      throw _mapError(e);
    }
  }

  /// POST /api/v1/auth/register
  ///
  /// When [guestToken] is given it is sent explicitly as the Bearer credential
  /// so the backend can prove the guest session (`_guest_proof`) before merging.
  Future<AuthTokenResponse> register({
    required String login,
    required String password,
    String? guestToken,
    String? guestId,
  }) async {
    return _submitCredentials(
      path: '/api/v1/auth/register',
      login: login,
      password: password,
      guestToken: guestToken,
      guestId: guestId,
    );
  }

  /// POST /api/v1/auth/login
  Future<AuthTokenResponse> login({
    required String login,
    required String password,
    String? guestToken,
    String? guestId,
  }) async {
    return _submitCredentials(
      path: '/api/v1/auth/login',
      login: login,
      password: password,
      guestToken: guestToken,
      guestId: guestId,
    );
  }

  Future<AuthTokenResponse> _submitCredentials({
    required String path,
    required String login,
    required String password,
    String? guestToken,
    String? guestId,
  }) async {
    try {
      final response = await dio.post(
        path,
        data: CredentialsRequest(
          login: login,
          password: password,
          guestId: guestId,
        ).toJson(),
        options: Options(
          headers: guestToken != null
              ? {'Authorization': 'Bearer $guestToken'}
              : null,
        ),
      );
      return AuthTokenResponse.fromJson(response.data);
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  /// GET /api/v1/auth/me (verify/refresh session)
  Future<AuthTokenResponse> getMe() async {
    try {
      final response = await dio.get('/api/v1/auth/me');
      return AuthTokenResponse.fromJson(response.data);
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  AuthException _mapError(DioException e) => AuthException.fromDio(e);
}
