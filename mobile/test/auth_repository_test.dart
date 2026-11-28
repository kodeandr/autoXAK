import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:dio/dio.dart';
import 'package:mobile/data/datasources/local/secure_storage.dart';
import 'package:mobile/data/datasources/remote/auth_api.dart';
import 'package:mobile/data/models/auth_dto.dart';
import 'package:mobile/data/repositories_impl/auth_repository_impl.dart';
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
      // Arrange
      when(() => mockStorage.getToken())
          .thenAnswer((_) async => 'stored_token');
      when(() => mockStorage.getUserId())
          .thenAnswer((_) async => 'stored_user_id');
      when(() => mockStorage.getIsGuest()).thenAnswer((_) async => false);

      // Act
      final session = await authRepository.getCurrentSession();

      // Assert
      expect(session, isNotNull);
      expect(session!.token, 'stored_token');
      expect(session.userId, 'stored_user_id');
      expect(session.isGuest, false);
    });

    test('logout clears session and storage', () async {
      // Arrange: storage has a valid session
      when(() => mockStorage.getToken())
          .thenAnswer((_) async => 'token');
      when(() => mockStorage.getUserId())
          .thenAnswer((_) async => 'user123');
      when(() => mockStorage.getIsGuest()).thenAnswer((_) async => false);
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

  group('AuthRepository - Brute-force Lockout', () {
    test('parseLockoutDuration extracts Retry-After header from 429 response', () {
      // Arrange
      final mockResponse = Response(
        requestOptions: RequestOptions(path: '/api/v1/auth/login'),
        statusCode: 429,
        statusMessage: 'Too Many Requests',
      );
      mockResponse.headers.set('Retry-After', '300');

      final dioException = DioException(
        requestOptions: RequestOptions(path: '/api/v1/auth/login'),
        response: mockResponse,
        type: DioExceptionType.badResponse,
      );

      // Act
      final lockoutDuration = AuthRepository.parseLockoutDuration(dioException);

      // Assert
      expect(lockoutDuration, isNotNull);
      expect(lockoutDuration!.inSeconds, 300);
    });

    test('parseLockoutDuration returns null for non-429 responses', () {
      // Arrange
      final mockResponse = Response(
        requestOptions: RequestOptions(path: '/api/v1/auth/login'),
        statusCode: 401,
      );

      final dioException = DioException(
        requestOptions: RequestOptions(path: '/api/v1/auth/login'),
        response: mockResponse,
        type: DioExceptionType.badResponse,
      );

      // Act
      final lockoutDuration = AuthRepository.parseLockoutDuration(dioException);

      // Assert
      expect(lockoutDuration, isNull);
    });

    test('parseLockoutDuration returns 5 min fallback when Retry-After is missing', () {
      // Arrange
      final mockResponse = Response(
        requestOptions: RequestOptions(path: '/api/v1/auth/login'),
        statusCode: 429,
      );

      final dioException = DioException(
        requestOptions: RequestOptions(path: '/api/v1/auth/login'),
        response: mockResponse,
        type: DioExceptionType.badResponse,
      );

      // Act
      final lockoutDuration = AuthRepository.parseLockoutDuration(dioException);

      // Assert
      expect(lockoutDuration, isNotNull);
      expect(lockoutDuration!.inMinutes, 5);
    });
  });
}
