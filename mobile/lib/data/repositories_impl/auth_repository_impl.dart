import '../../domain/models/auth_exception.dart';
import '../../domain/models/auth_session.dart';
import '../datasources/local/secure_storage.dart';
import '../datasources/remote/auth_api.dart';
import '../models/auth_dto.dart';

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

  /// Get the session for app startup.
  ///
  /// Online: `/auth/me` is the source of truth for the owner profile.
  /// Offline: the previously saved profile is restored from storage, so the
  /// app opens with the real name and vehicle instead of a placeholder.
  /// An expired token (401) still yields the stored session — dropping it
  /// would orphan local trips that have not synced yet.
  Future<AuthSession?> getCurrentSession() async {
    if (_currentSession != null) return _currentSession;

    final stored = await _readStoredSession();
    if (stored == null) return null;

    try {
      return await verifySession();
    } on AuthException catch (e) {
      if (e.isNetworkError || e.isUnauthorized) {
        // Offline or expired — keep working against the saved session.
        _currentSession = stored;
        return stored;
      }
      rethrow;
    }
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
    return _adopt(response);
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
    return _adopt(response);
  }

  /// Persist a freshly issued session and make it current.
  Future<AuthSession> _adopt(AuthTokenResponse response) async {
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

  /// Logout
  Future<void> logout() async {
    _currentSession = null;
    await storage.clear();
  }

  /// Read the last session persisted on this device.
  Future<AuthSession?> _readStoredSession() async {
    final token = await storage.getToken();
    final userId = await storage.getUserId();
    if (token == null || userId == null) return null;

    final isGuest = await storage.getIsGuest();
    final name = await storage.getName();
    final carId = await storage.getCarId();

    return AuthSession(
      token: token,
      userId: userId,
      name: name ?? (isGuest ? 'Гость' : userId),
      carId: carId ?? 'haval_jolion_15t_4wd',
      isGuest: isGuest,
    );
  }

  /// Save session to secure storage
  Future<void> _saveSession(AuthSession session) async {
    await storage.saveToken(session.token);
    await storage.saveUserId(session.userId);
    await storage.saveIsGuest(session.isGuest);
    await storage.saveName(session.name);
    await storage.saveCarId(session.carId);
  }
}
