import '../../domain/models/auth_exception.dart';
import '../../domain/models/auth_session.dart';
import '../datasources/local/secure_storage.dart';
import '../datasources/remote/auth_api.dart';
import '../models/auth_dto.dart';

/// Authentication repository — business logic for auth flows
class AuthRepository {
  final AuthApi api;
  final SecureStorage storage;

  AuthRepository({required this.api, required this.storage});

  AuthSession? _currentSession;

  Future<Map<String, dynamic>?> get pendingMigration async {
    final bundle = await storage.readBundle();
    final pending = bundle?['pending_migration'];
    if (pending == null) return null;
    final session = bundle?['session'];
    if (pending is! Map ||
        session is! Map ||
        session['token'] is! String ||
        session['user_id'] is! String ||
        pending['to_user_id'] != session['user_id'] ||
        !SecureStorage.jwtSubjectMatches(
          session['token'] as String,
          session['user_id'] as String,
        )) {
      throw StateError('Повреждён журнал переноса поездок');
    }
    return Map<String, dynamic>.from(pending);
  }

  Future<void> completePendingMigration() async {
    final bundle = await storage.readBundle();
    if (bundle == null) return;
    final session = bundle['session'];
    if (session is Map) {
      await storage.writeBundle(session: Map<String, dynamic>.from(session));
    }
  }

  /// Online verification refreshes the profile; offline startup keeps the
  /// atomically stored owner session to avoid orphaning queued trips.
  Future<AuthSession?> getCurrentSession() async {
    if (_currentSession != null) return _currentSession;
    final stored = await _readStoredSession();
    if (stored == null) return null;
    try {
      return await verifySession();
    } on AuthException catch (e) {
      if (e.isNetworkError || e.isUnauthorized) {
        _currentSession = stored;
        return stored;
      }
      rethrow;
    }
  }

  Future<AuthSession> verifySession() async {
    final response = await api.getMe();
    final session = _sessionFromResponse(response);
    _validateOwner(session);
    await _saveSession(session);
    _currentSession = session;
    return session;
  }

  Future<AuthSession> continueAsGuest() async {
    final response = await api.continueAsGuest();
    final session = _sessionFromResponse(response);
    _validateOwner(session);
    await _saveSession(session);
    _currentSession = session;
    return session;
  }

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
    return _adopt(response, guestSession: guestSession);
  }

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
    return _adopt(response, guestSession: guestSession);
  }

  Future<AuthSession> _adopt(
    AuthTokenResponse response, {
    AuthSession? guestSession,
  }) async {
    final session = _sessionFromResponse(response);
    _validateOwner(session);
    final pending =
        guestSession != null && guestSession.userId != session.userId
        ? {'from_user_id': guestSession.userId, 'to_user_id': session.userId}
        : null;
    await _saveSession(session, pendingMigration: pending);
    _currentSession = session;
    return session;
  }

  Future<void> logout() async {
    _currentSession = null;
    await storage.clear();
  }

  Future<AuthSession?> _readStoredSession() async {
    final bundle = await storage.readBundle();
    final value = bundle?['session'];
    if (value is! Map) return null;
    try {
      final session = AuthSession(
        token: value['token'] as String,
        userId: value['user_id'] as String,
        name: value['name'] as String? ?? value['user_id'] as String,
        carId: value['car_id'] as String? ?? 'haval_jolion_15t_4wd',
        isGuest: value['is_guest'] as bool? ?? false,
      );
      _validateOwner(session);
      return session;
    } on Object {
      return null;
    }
  }

  AuthSession _sessionFromResponse(AuthTokenResponse response) => AuthSession(
    token: response.token,
    userId: response.userId,
    name: response.name,
    carId: response.carId,
    isGuest: response.isGuest,
  );

  void _validateOwner(AuthSession session) {
    if (!SecureStorage.jwtSubjectMatches(session.token, session.userId)) {
      throw const AuthException(message: 'Сессия не соответствует владельцу');
    }
  }

  Future<void> _saveSession(
    AuthSession session, {
    Map<String, dynamic>? pendingMigration,
  }) async {
    await storage.writeBundle(
      session: {
        'token': session.token,
        'user_id': session.userId,
        'name': session.name,
        'car_id': session.carId,
        'is_guest': session.isGuest,
      },
      pendingMigration: pendingMigration,
    );
  }
}
