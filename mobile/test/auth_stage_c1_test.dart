import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobile/data/datasources/local/secure_storage.dart';
import 'package:mobile/data/datasources/remote/auth_api.dart';
import 'package:mobile/data/datasources/remote/dio_client.dart';
import 'package:mobile/data/repositories_impl/auth_repository_impl.dart';
import 'package:mobile/domain/models/auth_exception.dart';
import 'package:mobile/domain/models/auth_session.dart';
import 'package:mobile/presentation/routes/app_router.dart';

class MockSecureStorage extends Mock implements SecureStorage {}

class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(
  int status,
  Map<String, dynamic> body, {
  Map<String, String> headers = const {},
}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    status,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers.map((k, v) => MapEntry(k, [v])),
    },
  );
}

void main() {
  group('(a) guest merge sends both guest_id and Bearer token', () {
    late _RecordingAdapter adapter;
    late AuthRepository repository;

    setUp(() {
      adapter = _RecordingAdapter((options) async {
        return _jsonBody(200, {
          'status': 'ok',
          'token': 'account_token',
          'user_id': 'account_alice',
          'name': 'alice',
          'car_id': 'haval_jolion_15t_4wd',
          'is_guest': false,
        });
      });
      final dio = Dio(BaseOptions(baseUrl: 'http://localhost:8000'))
        ..httpClientAdapter = adapter;
      final storage = MockSecureStorage();
      when(() => storage.saveToken(any())).thenAnswer((_) async {});
      when(() => storage.saveUserId(any())).thenAnswer((_) async {});
      when(() => storage.saveIsGuest(any())).thenAnswer((_) async {});
      when(() => storage.saveName(any())).thenAnswer((_) async {});
      when(() => storage.saveCarId(any())).thenAnswer((_) async {});
      repository = AuthRepository(api: AuthApi(dio), storage: storage);
    });

    test('login carries the guest proof', () async {
      await repository.login(
        login: 'alice',
        password: 'Sup3rSecret',
        guestSession: const AuthSession(
          userId: 'guest_abc',
          token: 'guest_jwt',
          name: 'Гость',
          carId: 'haval_jolion_15t_4wd',
          isGuest: true,
        ),
      );

      final request = adapter.requests.single;
      expect(request.path, '/api/v1/auth/login');
      expect(request.headers['Authorization'], 'Bearer guest_jwt');
      expect(request.data['guest_id'], 'guest_abc');
    });

    test('register carries the guest proof', () async {
      await repository.register(
        login: 'alice',
        password: 'Sup3rSecret',
        guestSession: const AuthSession(
          userId: 'guest_abc',
          token: 'guest_jwt',
          name: 'Гость',
          carId: 'haval_jolion_15t_4wd',
          isGuest: true,
        ),
      );

      final request = adapter.requests.single;
      expect(request.path, '/api/v1/auth/register');
      expect(request.headers['Authorization'], 'Bearer guest_jwt');
      expect(request.data['guest_id'], 'guest_abc');
    });

    test('login without a guest sends no guest_id', () async {
      await repository.login(login: 'alice', password: 'Sup3rSecret');

      final request = adapter.requests.single;
      expect(request.headers.containsKey('Authorization'), isFalse);
      expect(request.data.containsKey('guest_id'), isFalse);
    });
  });

  group('(b) 429 exposes the exact Retry-After', () {
    test('parses 17 seconds from the header', () async {
      final adapter = _RecordingAdapter((options) async {
        return _jsonBody(
          429,
          {'detail': 'Слишком много попыток. Попробуйте позже'},
          headers: {'Retry-After': '17'},
        );
      });
      final dio = Dio(BaseOptions(baseUrl: 'http://localhost:8000'))
        ..httpClientAdapter = adapter;
      final repository = AuthRepository(
        api: AuthApi(dio),
        storage: MockSecureStorage(),
      );

      try {
        await repository.login(login: 'alice', password: 'Sup3rSecret');
        fail('expected AuthException');
      } on AuthException catch (e) {
        expect(e.statusCode, 429);
        expect(e.retryAfterSeconds, 17);
        expect(e.isRateLimited, isTrue);
        expect(e.message, contains('попыток'));
      }
    });

    test('no fabricated value when the header is absent', () async {
      final adapter = _RecordingAdapter((options) async {
        return _jsonBody(429, {'detail': 'too many'});
      });
      final dio = Dio(BaseOptions(baseUrl: 'http://localhost:8000'))
        ..httpClientAdapter = adapter;

      try {
        await AuthApi(dio).login(login: 'alice', password: 'Sup3rSecret');
        fail('expected AuthException');
      } on AuthException catch (e) {
        expect(e.statusCode, 429);
        expect(e.retryAfterSeconds, isNull);
      }
    });

    test('401 keeps the Russian backend message', () async {
      final adapter = _RecordingAdapter((options) async {
        return _jsonBody(401, {'detail': 'Неверный логин или пароль'});
      });
      final dio = Dio(BaseOptions(baseUrl: 'http://localhost:8000'))
        ..httpClientAdapter = adapter;

      try {
        await AuthApi(dio).login(login: 'alice', password: 'Sup3rSecret');
        fail('expected AuthException');
      } on AuthException catch (e) {
        expect(e.statusCode, 401);
        expect(e.message, 'Неверный логин или пароль');
        expect(e.retryAfterSeconds, isNull);
      }
    });
  });

  group('(c) route guard', () {
    const session = AuthSession(
      userId: 'account_alice',
      token: 'jwt',
      name: 'alice',
      carId: 'haval_jolion_15t_4wd',
      isGuest: false,
    );

    const guest = AuthSession(
      userId: 'guest_abc',
      token: 'guest_jwt',
      name: 'Гость',
      carId: 'haval_jolion_15t_4wd',
      isGuest: true,
    );

    test(
      'unauthenticated users are sent to /auth from every guarded route',
      () {
        for (final route in const [
          '/',
          '/active_trip',
          '/garage',
          '/history',
          '/trip_summary',
        ]) {
          expect(
            resolveRouteRedirect(
              location: route,
              authState: const AsyncValue<AuthSession?>.data(null),
            ),
            '/auth',
            reason: 'route $route must be guarded',
          );
        }
      },
    );

    test('authenticated users pass through guarded routes', () {
      for (final active in const [session, guest]) {
        for (final route in const ['/', '/garage', '/history']) {
          expect(
            resolveRouteRedirect(
              location: route,
              authState: AsyncValue<AuthSession?>.data(active),
            ),
            isNull,
          );
        }
      }
    });

    test('authenticated users are bounced off /auth', () {
      expect(
        resolveRouteRedirect(
          location: '/auth',
          authState: const AsyncValue<AuthSession?>.data(session),
        ),
        '/',
      );
    });

    test('guest may open auth without logging out', () {
      expect(
        resolveRouteRedirect(
          location: '/auth',
          authState: const AsyncValue<AuthSession?>.data(guest),
        ),
        isNull,
      );
    });

    test('reauth redirects an account without discarding its session', () {
      expect(
        resolveRouteRedirect(
          location: '/',
          authState: const AsyncValue<AuthSession?>.data(session),
          reauthRequired: true,
        ),
        '/auth',
      );
      expect(
        resolveRouteRedirect(
          location: '/auth',
          authState: const AsyncValue<AuthSession?>.data(session),
          reauthRequired: true,
        ),
        isNull,
      );
    });

    test('an unauthenticated user may stay on /auth', () {
      expect(
        resolveRouteRedirect(
          location: '/auth',
          authState: const AsyncValue<AuthSession?>.data(null),
        ),
        isNull,
      );
    });

    test('no redirect while the stored session is still restoring', () {
      expect(
        resolveRouteRedirect(
          location: '/',
          authState: const AsyncValue<AuthSession?>.loading(),
        ),
        isNull,
      );
    });
  });

  group('offline startup restore', () {
    test(
      'restores the saved owner profile without hardcoded defaults',
      () async {
        final storage = MockSecureStorage();
        when(() => storage.getToken()).thenAnswer((_) async => 'jwt');
        when(() => storage.getUserId())
            .thenAnswer((_) async => 'account_alice');
        when(() => storage.getIsGuest()).thenAnswer((_) async => false);
        when(() => storage.getName()).thenAnswer((_) async => 'alice');
        when(() => storage.getCarId()).thenAnswer((_) async => 'jolion_2021');

        // Offline: every request fails before reaching the server.
        final dio = Dio(BaseOptions(baseUrl: 'http://localhost:8000'));
        dio.httpClientAdapter = _RecordingAdapter(
          (options) async => throw DioException.connectionError(
            requestOptions: options,
            reason: 'offline',
          ),
        );

        final repository = AuthRepository(api: AuthApi(dio), storage: storage);

        final restored = await repository.getCurrentSession();

        expect(restored, isNotNull);
        expect(restored!.name, 'alice');
        expect(restored.carId, 'jolion_2021');
        expect(restored.userId, 'account_alice');
      },
    );

    test('an expired token still keeps the stored session', () async {
      final storage = MockSecureStorage();
      when(() => storage.getToken()).thenAnswer((_) async => 'jwt');
      when(() => storage.getUserId()).thenAnswer((_) async => 'account_alice');
      when(() => storage.getIsGuest()).thenAnswer((_) async => false);
      when(() => storage.getName()).thenAnswer((_) async => 'alice');
      when(() => storage.getCarId()).thenAnswer((_) async => null);

      final dio = Dio(BaseOptions(baseUrl: 'http://localhost:8000'));
      dio.httpClientAdapter = _RecordingAdapter(
        (options) async => _jsonBody(401, {'detail': 'expired'}),
      );

      final restored = await AuthRepository(
        api: AuthApi(dio),
        storage: storage,
      ).getCurrentSession();

      expect(restored?.userId, 'account_alice');
    });

    test('online startup refreshes the profile from /auth/me', () async {
      final storage = MockSecureStorage();
      when(() => storage.getToken()).thenAnswer((_) async => 'jwt');
      when(() => storage.getUserId()).thenAnswer((_) async => 'stale_id');
      when(() => storage.getIsGuest()).thenAnswer((_) async => false);
      when(() => storage.getName()).thenAnswer((_) async => 'stale');
      when(() => storage.getCarId()).thenAnswer((_) async => 'stale_car');
      when(() => storage.saveToken(any())).thenAnswer((_) async {});
      when(() => storage.saveUserId(any())).thenAnswer((_) async {});
      when(() => storage.saveIsGuest(any())).thenAnswer((_) async {});
      when(() => storage.saveName(any())).thenAnswer((_) async {});
      when(() => storage.saveCarId(any())).thenAnswer((_) async {});

      final dio = Dio(BaseOptions(baseUrl: 'http://localhost:8000'));
      dio.httpClientAdapter = _RecordingAdapter(
        (options) async => _jsonBody(200, {
          'status': 'ok',
          'token': 'fresh_jwt',
          'user_id': 'account_alice',
          'name': 'alice',
          'car_id': 'jolion_2021',
          'is_guest': false,
        }),
      );

      final restored = await AuthRepository(
        api: AuthApi(dio),
        storage: storage,
      ).getCurrentSession();

      expect(restored?.token, 'fresh_jwt');
      expect(restored?.name, 'alice');
      verify(() => storage.saveName('alice')).called(1);
    });
  });

  group('Dio auth interceptor', () {
    late _RecordingAdapter adapter;
    late String? storedToken;
    late List<int?> unauthorizedCalls;
    late Dio dio;

    setUp(() {
      storedToken = 'stored_jwt';
      unauthorizedCalls = [];
      adapter = _RecordingAdapter(
        (options) async => _jsonBody(200, {'ok': true}),
      );
      dio = DioClientFactory.create(
        baseUrl: 'http://localhost:8000',
        loadAuthToken: () async => storedToken,
        onUnauthorized: unauthorizedCalls.add,
      )..httpClientAdapter = adapter;
    });

    test('reads the token dynamically on every protected request', () async {
      await dio.get('/api/v1/users/me/progress');
      expect(
        adapter.requests.last.headers['Authorization'],
        'Bearer stored_jwt',
      );

      storedToken = 'rotated_jwt';
      await dio.get('/api/v1/users/me/progress');
      expect(
        adapter.requests.last.headers['Authorization'],
        'Bearer rotated_jwt',
      );
    });

    test('never sends a stale token to public auth endpoints', () async {
      for (final path in const [
        '/api/v1/auth/guest',
        '/api/v1/auth/login',
        '/api/v1/auth/register',
      ]) {
        await dio.post(path, data: {});
        expect(
          adapter.requests.last.headers.containsKey('Authorization'),
          isFalse,
          reason: '$path must not receive a stale token',
        );
      }
    });

    test('an explicit guest token still wins on login', () async {
      await dio.post(
        '/api/v1/auth/login',
        data: {},
        options: Options(headers: {'Authorization': 'Bearer guest_jwt'}),
      );
      expect(
        adapter.requests.last.headers['Authorization'],
        'Bearer guest_jwt',
      );
    });

    test('401 on a protected route fires the hook, /login does not', () async {
      adapter = _RecordingAdapter(
        (options) async => _jsonBody(401, {'detail': 'expired'}),
      );
      dio.httpClientAdapter = adapter;

      await expectLater(
        dio.get('/api/v1/users/me/progress'),
        throwsA(anything),
      );
      expect(unauthorizedCalls, [401]);

      unauthorizedCalls.clear();
      await expectLater(
        dio.post('/api/v1/auth/login', data: {}),
        throwsA(anything),
      );
      expect(unauthorizedCalls, isEmpty);
    });
  });
}
