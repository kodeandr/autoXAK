import 'package:dio/dio.dart';
import '../../domain/models/auth_session.dart';
import '../datasources/local/secure_storage.dart';
import '../datasources/remote/auth_api.dart';

/// Authentication repository — business logic for auth flows
class AuthRepository {
  final AuthApi api;
  final SecureStorage storage;

  AuthRepository({
    required this.api,
    required this.storage,
  });

  /// Current in-memory session (for fast checks during app lifecycle)
  AuthSession? _currentSession;

  /// Get current session from memory or storage
  Future<AuthSession?> getCurrentSession() async {
    if (_currentSession != null) return _currentSession;

    final token = await storage.getToken();
    final userId = await storage.getUserId();
    if (token == null || userId == null) return null;

    final isGuest = await storage.getIsGuest();
    _currentSession = AuthSession(
      token: token,
      userId: userId,
      name: 'User', // Could fetch from `/me` for name, but keep simple for MVP
      carId: 'haval_jolion_15t_4wd',
      isGuest: isGuest,
    );
    return _currentSession;
  }

  /// Verify/refresh session via `/api/v1/auth/me`
  Future<AuthSession> verifySession() async {
    final response = await api.getMe();
    final session = AuthSession(
      token: response.token,
      userId: response.userId,
      name: response.name,
      carId: response.carId,
      isGuest: response.isGuest,
    );
    await _saveSession(session);
    _currentSession = session;
    return session;
  }

  /// Continue as guest
  Future<AuthSession> continueAsGuest() async {
    final response = await api.continueAsGuest();
    final session = AuthSession(
      token: response.token,
      userId: response.userId,
      name: response.name,
      carId: response.carId,
      isGuest: response.isGuest,
    );
    await _saveSession(session);
    _currentSession = session;
    return session;
  }

  /// Register with credentials (optionally merge from guest)
  Future<AuthSession> register({
    required String login,
    required String password,
    AuthSession? guestSession,
  }) async {
    final response = await api.register(
      login: login,
      password: password,
      guestToken: guestSession?.token,
      guestId: guestSession?.userId,
    );
    final session = AuthSession(
      token: response.token,
      userId: response.userId,
      name: response.name,
      carId: response.carId,
      isGuest: response.isGuest,
    );
    await _saveSession(session);
    _currentSession = session;
    return session;
  }

  /// Login with credentials (optionally merge from guest)
  Future<AuthSession> login({
    required String login,
    required String password,
    AuthSession? guestSession,
  }) async {
    final response = await api.login(
      login: login,
      password: password,
      guestToken: guestSession?.token,
      guestId: guestSession?.userId,
    );
    final session = AuthSession(
      token: response.token,
      userId: response.userId,
      name: response.name,
      carId: response.carId,
      isGuest: response.isGuest,
    );
    await _saveSession(session);
    _currentSession = session;
    return session;
  }

  /// Parse brute-force lockout from 429 response
  static Duration? parseLockoutDuration(DioException error) {
    if (error.response?.statusCode != 429) return null;
    final retryAfter = error.response?.headers.value('Retry-After');
    if (retryAfter != null) {
      try {
        final seconds = int.parse(retryAfter);
        return Duration(seconds: seconds);
      } catch (_) {
        return const Duration(minutes: 5); // Fallback on parse error
      }
    }
    // No Retry-After header: return 5 min fallback for 429
    return const Duration(minutes: 5);
  }

  /// Logout
  Future<void> logout() async {
    _currentSession = null;
    await storage.clear();
  }

  /// Save session to secure storage
  Future<void> _saveSession(AuthSession session) async {
    await storage.saveToken(session.token);
    await storage.saveUserId(session.userId);
    await storage.saveIsGuest(session.isGuest);
  }
}
