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
typedef AuthUnauthorizedCallback = void Function(int? statusCode);

/// Hook for the `401` case — the offline sync engine listens here so local
/// trips are kept (status `PENDING`) until the owner signs in again.
final reauthRequiredProvider = StateProvider<bool>((ref) => false);

final authUnauthorizedHandlerProvider = Provider<AuthUnauthorizedCallback>((
  ref,
) {
  return (statusCode) {
    if (statusCode == 401) {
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
    onUnauthorized: (statusCode) =>
        ref.read(authUnauthorizedHandlerProvider)(statusCode),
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

  @override
  Future<AuthSession?> build() async {
    _authRepository = ref.watch(authRepositoryProvider);
    return _authRepository.getCurrentSession();
  }

  /// Continue as guest
  Future<void> continueAsGuest() async {
    await ref.read(recordingSessionProvider.notifier).stopForAuthChange();
    state = const AsyncValue.loading();
    try {
      final session = await _authRepository.continueAsGuest();
      state = AsyncValue.data(session);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      rethrow;
    }
  }

  /// Register with credentials, merging the guest session if one is active.
  ///
  /// The guest session is captured *before* switching to `loading`, because a
  /// loading state no longer carries the previous data. It is rethrown so the
  /// auth screen can show the typed [AuthException] instead of a generic error.
  Future<void> register({
    required String login,
    required String password,
  }) async {
    final previous = state.asData?.value;
    final guestSession = _activeGuestSession();
    await ref.read(recordingSessionProvider.notifier).stopForAuthChange();
    state = const AsyncValue.loading();
    try {
      final session = await _authRepository.register(
        login: login,
        password: password,
        guestSession: guestSession,
      );
      if (guestSession != null && guestSession.userId != session.userId) {
        final db = await ref.read(appDatabaseProvider.future);
        await db.migrateGuestData(guestSession.userId, session.userId);
      }
      ref.read(reauthRequiredProvider.notifier).state = false;
      state = AsyncValue.data(session);
    } catch (e, st) {
      state = previous == null
          ? AsyncValue.error(e, st)
          : AsyncValue.data(previous);
      rethrow;
    }
  }

  /// Login with credentials, merging the guest session if one is active.
  Future<void> login({required String login, required String password}) async {
    final previous = state.asData?.value;
    final guestSession = _activeGuestSession();
    await ref.read(recordingSessionProvider.notifier).stopForAuthChange();
    state = const AsyncValue.loading();
    try {
      final session = await _authRepository.login(
        login: login,
        password: password,
        guestSession: guestSession,
      );
      if (guestSession != null && guestSession.userId != session.userId) {
        final db = await ref.read(appDatabaseProvider.future);
        await db.migrateGuestData(guestSession.userId, session.userId);
      }
      ref.read(reauthRequiredProvider.notifier).state = false;
      state = AsyncValue.data(session);
    } catch (e, st) {
      state = previous == null
          ? AsyncValue.error(e, st)
          : AsyncValue.data(previous);
      rethrow;
    }
  }

  Future<void> updateActiveCarId(String carId) async {
    final session = state.asData?.value;
    if (session == null) return;
    await ref.read(secureStorageProvider).saveCarId(carId);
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
  Future<void> logout() async {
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
