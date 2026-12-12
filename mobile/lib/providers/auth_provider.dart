import 'recording_provider.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/datasources/local/secure_storage.dart';
import '../data/datasources/remote/auth_api.dart';
import '../data/datasources/remote/dio_client.dart';
import '../data/repositories_impl/auth_repository_impl.dart';
import '../domain/models/auth_session.dart';

/// Secure storage provider
final secureStorageProvider = Provider((ref) {
  return SecureStorage();
});

/// Dio client provider (authenticated)
final dioClientProvider = Provider((ref) {
  return createAuthenticatedDioClient(null);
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
    }
  }

  /// Register with credentials
  Future<void> register({
    required String login,
    required String password,
  }) async {
    final currentSession = state.asData?.value;
    await ref.read(recordingSessionProvider.notifier).stopForAuthChange();
    state = const AsyncValue.loading();
    try {
      final session = await _authRepository.register(
        login: login,
        password: password,
        guestSession: currentSession?.isGuest == true ? currentSession : null,
      );
      state = AsyncValue.data(session);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  /// Login with credentials
  Future<void> login({required String login, required String password}) async {
    final currentSession = state.asData?.value;
    await ref.read(recordingSessionProvider.notifier).stopForAuthChange();
    state = const AsyncValue.loading();
    try {
      final session = await _authRepository.login(
        login: login,
        password: password,
        guestSession: currentSession?.isGuest == true ? currentSession : null,
      );
      state = AsyncValue.data(session);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  /// Logout
  Future<void> logout() async {
    await ref.read(recordingSessionProvider.notifier).stopForAuthChange();
    await _authRepository.logout();
    state = const AsyncValue.data(null);
  }
}

/// Auth state provider
final authProvider = AsyncNotifierProvider<AuthNotifier, AuthSession?>(
  () => AuthNotifier(),
);
