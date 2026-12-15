import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:dio/dio.dart';
import 'package:mobile/data/datasources/local/secure_storage.dart';
import 'package:mobile/data/datasources/remote/auth_api.dart';
import 'package:mobile/data/models/auth_dto.dart';
import 'package:mobile/data/repositories_impl/auth_repository_impl.dart';
import 'package:mobile/domain/models/auth_exception.dart';
import 'package:mobile/domain/models/auth_session.dart';

class MockAuthApi extends Mock implements AuthApi {}

class MockSecureStorage extends Mock implements SecureStorage {}

void main() {
  group('AuthRepository', () {
    late MockAuthApi mockApi;
    late MockSecureStorage mockStorage;
    late AuthRepository authRepository;

    setUp(() {
      mockApi = MockAuthApi();
      mockStorage = MockSecureStorage();
      authRepository = AuthRepository(api: mockApi, storage: mockStorage);
    });

    test('continueAsGuest creates guest session and saves to storage', () async {
      // Arrange
      final mockResponse = AuthTokenResponse(
        token: 'guest_token_123',
        userId: 'guest_abc123',
        name: 'Гость',
        carId: 'haval_jolion_15t_4wd',
        isGuest: true,
      );
      when(() => mockApi.continueAsGuest())
          .thenAnswer((_) async => mockResponse);
      when(() => mockStorage.saveToken(any()))
          .thenAnswer((_) async => {});
      when(() => mockStorage.saveUserId(any()))
          .thenAnswer((_) async => {});
      when(() => mockStorage.saveIsGuest(any()))
          .thenAnswer((_) async => {});
      when(() => mockStorage.saveName(any()))
          .thenAnswer((_) async => {});
      when(() => mockStorage.saveCarId(any()))
          .thenAnswer((_) async => {});

      // Act
      final session = await authRepository.continueAsGuest();

      // Assert
      expect(session.token, 'guest_token_123');
      expect(session.userId, 'guest_abc123');
      expect(session.isGuest, true);
      verify(() => mockStorage.saveToken('guest_token_123')).called(1);
      verify(() => mockStorage.saveUserId('guest_abc123')).called(1);
      verify(() => mockStorage.saveIsGuest(true)).called(1);
    });

    test('login merges guest session when guest is active', () async {
      // Arrange
      final mockResponse = AuthTokenResponse(
        token: 'account_token_456',
        userId: 'account_user_456',
        name: 'John Doe',
        carId: 'haval_jolion_15t_4wd',
        isGuest: false,
      );

      when(() => mockApi.login(
            login: 'johndoe',
            password: 'SecurePass123',
            guestToken: 'guest_token',
            guestId: 'guest_123',
          )).thenAnswer((_) async => mockResponse);
      when(() => mockStorage.saveToken(any()))
          .thenAnswer((_) async => {});
      when(() => mockStorage.saveUserId(any()))
          .thenAnswer((_) async => {});
      when(() => mockStorage.saveIsGuest(any()))
          .thenAnswer((_) async => {});
      when(() => mockStorage.saveName(any()))
          .thenAnswer((_) async => {});
      when(() => mockStorage.saveCarId(any()))
          .thenAnswer((_) async => {});

      // Act
      final session = await authRepository.login(
        login: 'johndoe',
        password: 'SecurePass123',
        guestSession: const AuthSession(
          token: 'guest_token',
          userId: 'guest_123',
          name: 'Гость',
          carId: 'haval_jolion_15t_4wd',
          isGuest: true,
        ),
      );

      // Assert
      expect(session.userId, 'account_user_456');
      expect(session.isGuest, false);
      verify(() => mockStorage.saveToken('account_token_456')).called(1);
      verify(() => mockStorage.saveUserId('account_user_456')).called(1);
      verify(() => mockStorage.saveIsGuest(false)).called(1);
    });

    test('register saves session and clears guest status', () async {
      // Arrange
      final mockResponse = AuthTokenResponse(
        token: 'new_account_token',
        userId: 'new_account_user',
        name: 'Jane Smith',
        carId: 'haval_jolion_15t_4wd',
        isGuest: false,
      );

      when(() => mockApi.register(
            login: 'janesmith',
            password: 'SecurePass456',
            guestToken: null,
            guestId: null,
          )).thenAnswer((_) async => mockResponse);
      when(() => mockStorage.saveToken(any()))
          .thenAnswer((_) async => {});
      when(() => mockStorage.saveUserId(any()))
          .thenAnswer((_) async => {});
      when(() => mockStorage.saveIsGuest(any()))
          .thenAnswer((_) async => {});
      when(() => mockStorage.saveName(any()))
          .thenAnswer((_) async => {});
      when(() => mockStorage.saveCarId(any()))
          .thenAnswer((_) async => {});

      // Act
      final session = await authRepository.register(
        login: 'janesmith',
        password: 'SecurePass456',
      );

      // Assert
      expect(session.userId, 'new_account_user');
      expect(session.isGuest, false);
      verify(() => mockStorage.saveToken('new_account_token')).called(1);
      verify(() => mockStorage.saveIsGuest(false)).called(1);
    });

    test('getCurrentSession loads from storage if not in memory', () async {
      // Arrange — offline startup: /me is unreachable, the saved profile is used.
      when(() => mockStorage.getToken())
          .thenAnswer((_) async => 'stored_token');
      when(() => mockStorage.getUserId())
          .thenAnswer((_) async => 'stored_user_id');
      when(() => mockStorage.getIsGuest()).thenAnswer((_) async => false);
      when(() => mockStorage.getName()).thenAnswer((_) async => 'Иван');
      when(() => mockStorage.getCarId()).thenAnswer((_) async => 'jolion_2021');
      when(() => mockApi.getMe()).thenThrow(
        const AuthException(statusCode: 401, message: 'expired'),
      );

      // Act
      final session = await authRepository.getCurrentSession();

      // Assert
      expect(session, isNotNull);
      expect(session!.token, 'stored_token');
      expect(session.userId, 'stored_user_id');
      expect(session.name, 'Иван');
      expect(session.carId, 'jolion_2021');
      expect(session.isGuest, false);
    });

    test('getCurrentSession returns null when nothing is stored', () async {
      when(() => mockStorage.getToken()).thenAnswer((_) async => null);
      when(() => mockStorage.getUserId()).thenAnswer((_) async => null);

      expect(await authRepository.getCurrentSession(), isNull);
    });

    test('logout clears session and storage', () async {
      // Arrange: storage has a valid session
      when(() => mockStorage.getToken())
          .thenAnswer((_) async => 'token');
      when(() => mockStorage.getUserId())
          .thenAnswer((_) async => 'user123');
      when(() => mockStorage.getIsGuest()).thenAnswer((_) async => false);
      when(() => mockStorage.getName()).thenAnswer((_) async => 'Иван');
      when(() => mockStorage.getCarId()).thenAnswer((_) async => 'car');
      when(() => mockApi.getMe()).thenThrow(
        const AuthException(statusCode: 401, message: 'expired'),
      );
      when(() => mockStorage.clear()).thenAnswer((_) async {});

      // Load a session into memory
      final before = await authRepository.getCurrentSession();
      expect(before, isNotNull);

      // Act
      await authRepository.logout();

      // Assert: in-memory cache cleared, so null must come from storage
      // After clear(), storage would return null in production. Here we update
      // the stubs to reflect cleared state.
      when(() => mockStorage.getToken()).thenAnswer((_) async => null);

      expect(await authRepository.getCurrentSession(), null);
      verify(() => mockStorage.clear()).called(1);
    });
  });

  group('AuthException - Brute-force Lockout', () {
    DioException responseWith(int status, {String? retryAfter, dynamic body}) {
      final response = Response(
        requestOptions: RequestOptions(path: '/api/v1/auth/login'),
        statusCode: status,
        statusMessage: 'Too Many Requests',
        data: body,
      );
      if (retryAfter != null) response.headers.set('Retry-After', retryAfter);
      return DioException(
        requestOptions: RequestOptions(path: '/api/v1/auth/login'),
        response: response,
        type: DioExceptionType.badResponse,
      );
    }

    test('parses Retry-After from a 429 response', () {
      final e = AuthException.fromDio(responseWith(429, retryAfter: '300'));

      expect(e.statusCode, 429);
      expect(e.isRateLimited, isTrue);
      expect(e.retryAfterSeconds, 300);
    });

    test('uses the exact value the backend sent, not a fixed countdown', () {
      final e = AuthException.fromDio(responseWith(429, retryAfter: '17'));
      expect(e.retryAfterSeconds, 17);
    });

    test('leaves retryAfterSeconds null for non-429 responses', () {
      final e = AuthException.fromDio(responseWith(401, retryAfter: '3009'));

      expect(e.statusCode, 401);
      expect(e.retryAfterSeconds, isNull);
      expect(e.isRateLimited, isFalse);
    });

    test('does not invent a wait time when the header is missing', () {
      final e = AuthException.fromDio(responseWith(429));

      expect(e.isRateLimited, isTrue);
      expect(e.retryAfterSeconds, isNull);
      expect(e.message, contains('попыток'));
    });

    test('prefers the backend Russian detail over the generic message', () {
      final e = AuthException.fromDio(
        responseWith(401, body: {'detail': 'Неверный логин или пароль'}),
      );
      expect(e.message, 'Неверный логин или пароль');
    });

    test('transport failures carry no status code', () {
      final e = AuthException.fromDio(
        DioException.connectionError(
          requestOptions: RequestOptions(path: '/api/v1/auth/login'),
          reason: 'offline',
        ),
      );
      expect(e.statusCode, isNull);
      expect(e.isNetworkError, isTrue);
    });
  });
}
