import 'recording_provider.dart';
import 'database_provider.dart';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../data/datasources/local/secure_storage.dart';
import '../data/datasources/remote/auth_api.dart';
import '../data/datasources/remote/dio_client.dart';
import '../data/repositories_impl/auth_repository_impl.dart';
import '../domain/models/auth_session.dart';
import '../env.dart';

/// Secure storage provider
final secureStorageProvider = Provider((ref) {
  return SecureStorage();
});

/// Callback invoked when a protected endpoint answers `401`.
typedef AuthUnauthorizedCallback = void Function(
  int? statusCode,
  String? failedToken,
);

/// Hook for the `401` case — the offline sync engine listens here so local
/// trips are kept (status `PENDING`) until the owner signs in again.
final reauthRequiredProvider = StateProvider<bool>((ref) => false);

final authUnauthorizedHandlerProvider = Provider<AuthUnauthorizedCallback>((
  ref,
) {
  return (statusCode, failedToken) {
    final activeToken = ref.read(authProvider).asData?.value?.token;
    if (statusCode == 401 &&
        failedToken != null &&
        failedToken == activeToken) {
      ref.read(reauthRequiredProvider.notifier).state = true;
    }
  };
});

/// Dio client provider — the Bearer token is read from [SecureStorage] on every
/// request, so login/logout/guest-merge take effect without rebuilding Dio.
final dioClientProvider = Provider<Dio>((ref) {
  final storage = ref.watch(secureStorageProvider);
  return DioClientFactory.create(
    baseUrl: AppEnvironment.backendUrl,
    loadAuthToken: storage.getToken,
    onUnauthorized: (statusCode, failedToken) =>
        ref.read(authUnauthorizedHandlerProvider)(statusCode, failedToken),
  );
});

/// Auth API provider
final authApiProvider = Provider((ref) {
  final dio = ref.watch(dioClientProvider);
  return AuthApi(dio);
});

/// Auth repository provider
final authRepositoryProvider = Provider((ref) {
  final api = ref.watch(authApiProvider);
  final storage = ref.watch(secureStorageProvider);
  return AuthRepository(api: api, storage: storage);
});

/// Auth state — holds current session and login state
class AuthNotifier extends AsyncNotifier<AuthSession?> {
  late AuthRepository _authRepository;
  Future<void> _authQueue = Future.value();

  Future<T> _serialize<T>(Future<T> Function() operation) {
    final result = _authQueue.then((_) => operation());
    _authQueue = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  @override
  Future<AuthSession?> build() {
    _authRepository = ref.watch(authRepositoryProvider);
    return _serialize(() async {
      await _resumePendingMigration();
      return _authRepository.getCurrentSession();
    });
  }

  Future<void> _resumePendingMigration() async {
    final pending = await _authRepository.pendingMigration;
    if (pending == null) return;
    final from = pending['from_user_id'] as String?;
    final to = pending['to_user_id'] as String?;
    if (from == null || to == null) {
      throw StateError('Повреждён журнал переноса поездок');
    }
    final db = await ref.read(appDatabaseProvider.future);
    await db.migrateGuestData(from, to);
    await _authRepository.completePendingMigration();
  }

  /// Continue as guest
  Future<void> continueAsGuest() => _serialize(_continueAsGuest);

  Future<void> _continueAsGuest() async {
    await _resumePendingMigration();
    final current = state.asData?.value;
    if (current != null &&
        current.isGuest &&
        !ref.read(reauthRequiredProvider)) {
      return;
    }
    await ref.read(recordingSessionProvider.notifier).stopForAuthChange();
    state = const AsyncValue.loading();
    try {
      final session = await _authRepository.continueAsGuest(
        previousGuest: current != null && current.isGuest ? current : null,
      );
      await _resumePendingMigration();
      ref.read(reauthRequiredProvider.notifier).state = false;
      state = AsyncValue.data(session);
    } catch (e, st) {
      final journalPending = await _authRepository.pendingMigration != null;
      state = current == null || journalPending
          ? AsyncValue.error(e, st)
          : AsyncValue.data(current);
      rethrow;
    }
  }

  /// Register with credentials, merging the guest session if one is active.
  ///
  /// The guest session is captured *before* switching to `loading`, because a
  /// loading state no longer carries the previous data. It is rethrown so the
  /// auth screen can show the typed [AuthException] instead of a generic error.
  Future<void> register({required String login, required String password}) =>
      _serialize(() => _register(login: login, password: password));

  Future<void> _register({
    required String login,
    required String password,
  }) async {
    await _resumePendingMigration();
    final previous = state.asData?.value;
    final guestSession = _activeGuestSession();
    final omitGuestProof = ref.read(reauthRequiredProvider);
    await ref.read(recordingSessionProvider.notifier).stopForAuthChange();
    state = const AsyncValue.loading();
    try {
      final session = await _authRepository.register(
        login: login,
        password: password,
        guestSession: guestSession,
        omitGuestProof: omitGuestProof,
      );
      if (guestSession != null && guestSession.userId != session.userId) {
        final db = await ref.read(appDatabaseProvider.future);
        await db.migrateGuestData(guestSession.userId, session.userId);
        await _authRepository.completePendingMigration();
      }
      ref.read(reauthRequiredProvider.notifier).state = false;
      state = AsyncValue.data(session);
    } catch (e, st) {
      final journalPending = await _authRepository.pendingMigration != null;
      state = previous == null || journalPending
          ? AsyncValue.error(e, st)
          : AsyncValue.data(previous);
      rethrow;
    }
  }

  /// Login with credentials, merging the guest session if one is active.
  Future<void> login({required String login, required String password}) =>
      _serialize(() => _login(login: login, password: password));

  Future<void> _login({required String login, required String password}) async {
    await _resumePendingMigration();
    final previous = state.asData?.value;
    final guestSession = _activeGuestSession();
    final omitGuestProof = ref.read(reauthRequiredProvider);
    await ref.read(recordingSessionProvider.notifier).stopForAuthChange();
    state = const AsyncValue.loading();
    try {
      final session = await _authRepository.login(
        login: login,
        password: password,
        guestSession: guestSession,
        omitGuestProof: omitGuestProof,
      );
      if (guestSession != null && guestSession.userId != session.userId) {
        final db = await ref.read(appDatabaseProvider.future);
        await db.migrateGuestData(guestSession.userId, session.userId);
        await _authRepository.completePendingMigration();
      }
      ref.read(reauthRequiredProvider.notifier).state = false;
      state = AsyncValue.data(session);
    } catch (e, st) {
      final journalPending = await _authRepository.pendingMigration != null;
      state = previous == null || journalPending
          ? AsyncValue.error(e, st)
          : AsyncValue.data(previous);
      rethrow;
    }
  }

  Future<void> updateActiveCarId(String carId) =>
      _serialize(() => _updateActiveCarId(carId));

  Future<void> _updateActiveCarId(String carId) async {
    final session = state.asData?.value;
    if (session == null) return;
    final storage = ref.read(secureStorageProvider);
    final bundle = await storage.readBundle();
    final stored = bundle?['session'];
    if (stored is Map &&
        stored['user_id'] == session.userId &&
        stored['token'] == session.token) {
      final sessionData = Map<String, dynamic>.from(stored);
      sessionData['car_id'] = carId;
      await storage.writeBundle(
        session: sessionData,
        pendingMigration: bundle?['pending_migration'] as Map<String, dynamic>?,
      );
    }
    if (state.asData?.value?.userId == session.userId) {
      state = AsyncValue.data(session.copyWith(carId: carId));
    }
  }

  /// The guest session to merge, if the current owner is a guest.
  AuthSession? _activeGuestSession() {
    final current = state.asData?.value;
    if (current == null || !current.isGuest) return null;
    // The backend rejects a merge without both the id and a valid Bearer token.
    if (current.userId.isEmpty || current.token.isEmpty) return null;
    return current;
  }

  /// Logout
  Future<void> logout() => _serialize(_logout);

  Future<void> _logout() async {
    await _resumePendingMigration();
    await ref.read(recordingSessionProvider.notifier).stopForAuthChange();
    await _authRepository.logout();
    ref.read(reauthRequiredProvider.notifier).state = false;
    state = const AsyncValue.data(null);
  }
}

/// Auth state provider
final authProvider = AsyncNotifierProvider<AuthNotifier, AuthSession?>(
  () => AuthNotifier(),
);
