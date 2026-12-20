import 'helpers/test_jwt.dart';

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobile/data/datasources/local/app_database.dart';
import 'package:mobile/data/datasources/local/secure_storage.dart';
import 'package:mobile/data/datasources/remote/auth_api.dart';
import 'package:mobile/data/datasources/remote/profile_api.dart';
import 'package:mobile/data/models/auth_dto.dart';
import 'package:mobile/data/repositories_impl/auth_repository_impl.dart';
import 'package:mobile/domain/models/auth_exception.dart';
import 'package:mobile/domain/models/auth_session.dart';
import 'package:mobile/providers/analytics_provider.dart';
import 'package:mobile/providers/auth_provider.dart';
import 'package:mobile/providers/database_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _AuthApi extends Mock implements AuthApi {}

class _ProfileApi extends Mock implements ProfileApi {}

AuthTokenResponse _response(String id, {bool guest = false}) =>
    AuthTokenResponse(
      token: testJwt(id),
      userId: id,
      name: id,
      carId: 'car',
      isGuest: guest,
    );
AuthSession _guest() => AuthSession(
  token: testJwt('guest'),
  userId: 'guest',
  name: 'guest',
  carId: 'car',
  isGuest: true,
);
Map<String, dynamic> _session(String id) => {
  'token': testJwt(id),
  'user_id': id,
  'name': id,
  'car_id': 'car',
  'is_guest': id == 'guest',
};
PendingTripRow _trip(
  String id,
  String owner, {
  String status = 'PENDING',
  String? result,
}) => PendingTripRow(
  sessionId: id,
  userId: owner,
  carId: 'car',
  startedAtMs: 1000,
  endedAtMs: 2000,
  createdAt: 3000,
  endReason: 'user',
  status: status,
  uploadAttempts: 0,
  serverResult: result,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('strict subject and token gating', () async {
    final storage = SecureStorage(storage: const FlutterSecureStorage());
    expect(SecureStorage.jwtSubjectMatches('opaque', 'u'), isFalse);
    final parts = testJwt('u').split('.');
    String payload(Object value) =>
        '${parts[0]}.${base64Url.encode(utf8.encode(jsonEncode(value)))}.${parts[2]}';
    for (final value in [
      <String, dynamic>{},
      {'sub': 1},
      {'sub': null},
      ['u'],
    ]) {
      expect(SecureStorage.jwtSubjectMatches(payload(value), 'u'), isFalse);
    }
    expect(
      SecureStorage.jwtSubjectMatches(
        '${parts[0]}.e2Jyb2tlbg.${parts[2]}',
        'u',
      ),
      isFalse,
    );
    expect(
      SecureStorage.jwtSubjectMatches('${parts[0]}.%%%.${parts[2]}', 'u'),
      isFalse,
    );
    expect(
      SecureStorage.jwtSubjectMatches('${testJwt('u')}.extra', 'u'),
      isFalse,
    );
    expect(SecureStorage.jwtSubjectMatches('a.%%%.b', 'u'), isFalse);
    expect(SecureStorage.jwtSubjectMatches('a.e30.b', 'u'), isFalse);
    expect(SecureStorage.jwtSubjectMatches(testJwt('other'), 'u'), isFalse);
    expect(SecureStorage.jwtSubjectMatches(testJwt(''), ''), isFalse);
    expect(SecureStorage.jwtSubjectMatches(testJwt('u'), 'u'), isTrue);
    await storage.writeBundle(
      session: {..._session('u'), 'token': testJwt('other')},
    );
    expect(await storage.getToken(), isNull);
    await storage.writeBundle(
      session: _session('u'),
      pendingMigration: {'from_user_id': 'guest', 'to_user_id': 'u'},
    );
    expect(await storage.getToken(), isNull);
  });

  for (final register in [false, true]) {
    test(
      'known expired guest ${register ? 'register' : 'login'} omits proof but keeps WAL',
      () async {
        final storage = SecureStorage(storage: const FlutterSecureStorage());
        final api = _AuthApi();
        if (register) {
          when(
            () => api.register(
              login: 'login',
              password: 'password',
              guestToken: null,
              guestId: null,
            ),
          ).thenAnswer((_) async => _response('account'));
        } else {
          when(
            () => api.login(
              login: 'login',
              password: 'password',
              guestToken: null,
              guestId: null,
            ),
          ).thenAnswer((_) async => _response('account'));
        }
        final repo = AuthRepository(api: api, storage: storage);
        if (register) {
          await repo.register(
            login: 'login',
            password: 'password',
            guestSession: _guest(),
            omitGuestProof: true,
          );
        } else {
          await repo.login(
            login: 'login',
            password: 'password',
            guestSession: _guest(),
            omitGuestProof: true,
          );
        }
        expect(await repo.pendingMigration, {
          'from_user_id': 'guest',
          'to_user_id': 'account',
        });
        expect(await storage.getToken(), isNull);
        expect(await repo.getCurrentSession(), isNull);
      },
    );
  }

  test('register retries rejected guest proof only once', () async {
    final storage = SecureStorage(storage: const FlutterSecureStorage());
    final api = _AuthApi();
    when(
      () => api.register(
        login: 'login',
        password: 'password',
        guestToken: testJwt('guest'),
        guestId: 'guest',
      ),
    ).thenThrow(
      const AuthException(
        statusCode: 403,
        message: 'Guest session proof is required',
      ),
    );
    when(
      () => api.register(
        login: 'login',
        password: 'password',
        guestToken: null,
        guestId: null,
      ),
    ).thenAnswer((_) async => _response('account'));
    final repo = AuthRepository(api: api, storage: storage);
    await repo.register(
      login: 'login',
      password: 'password',
      guestSession: _guest(),
    );
    expect(await repo.pendingMigration, {
      'from_user_id': 'guest',
      'to_user_id': 'account',
    });
    expect(await storage.getToken(), isNull);
  });

  test('adoption remains hidden until WAL completion', () async {
    final storage = SecureStorage(storage: const FlutterSecureStorage());
    final api = _AuthApi();
    when(
      () => api.login(
        login: 'login',
        password: 'password',
        guestToken: testJwt('guest'),
        guestId: 'guest',
      ),
    ).thenAnswer((_) async => _response('account'));
    final repo = AuthRepository(api: api, storage: storage);
    await repo.login(
      login: 'login',
      password: 'password',
      guestSession: _guest(),
    );
    expect(await repo.getCurrentSession(), isNull);
    expect(await storage.getToken(), isNull);
    await repo.completePendingMigration();
    expect((await repo.getCurrentSession())?.userId, 'account');
    expect(await storage.getToken(), testJwt('account'));
  });

  test(
    'expired guest proof 403 retries without proof and migrates queue',
    () async {
      final db = await AppDatabase.open(customDbPath: ':memory:');
      final storage = SecureStorage(storage: const FlutterSecureStorage());
      final api = _AuthApi();
      await storage.writeBundle(session: _session('guest'));
      await db.insertPendingTrip(_trip('trip', 'guest'));
      when(api.getMe).thenThrow(const AuthException(message: 'offline'));
      when(
        () => api.login(
          login: 'login',
          password: 'password',
          guestToken: testJwt('guest'),
          guestId: 'guest',
        ),
      ).thenThrow(
        const AuthException(
          statusCode: 403,
          message: 'Guest session proof is required',
        ),
      );
      when(
        () => api.login(
          login: 'login',
          password: 'password',
          guestToken: null,
          guestId: null,
        ),
      ).thenAnswer((_) async => _response('account'));
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => db),
          authRepositoryProvider.overrideWithValue(
            AuthRepository(api: api, storage: storage),
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });
      await container.read(authProvider.future);
      await container
          .read(authProvider.notifier)
          .login(login: 'login', password: 'password');
      expect(await db.getPendingTrip('trip', userId: 'guest'), isNull);
      expect(await db.getPendingTrip('trip', userId: 'account'), isNotNull);
      expect((await storage.readBundle())?['pending_migration'], isNull);
      expect(container.read(authProvider).asData?.value?.userId, 'account');
    },
  );

  test('401 wrong password is not retried without guest proof', () async {
    final api = _AuthApi();
    final storage = SecureStorage(storage: const FlutterSecureStorage());
    when(
      () => api.login(
        login: 'login',
        password: 'wrong',
        guestToken: testJwt('guest'),
        guestId: 'guest',
      ),
    ).thenThrow(const AuthException(statusCode: 401, message: 'wrong'));
    final repo = AuthRepository(api: api, storage: storage);
    await expectLater(
      repo.login(login: 'login', password: 'wrong', guestSession: _guest()),
      throwsA(isA<AuthException>()),
    );
    verifyNever(
      () => api.login(
        login: 'login',
        password: 'wrong',
        guestToken: null,
        guestId: null,
      ),
    );
  });

  test('expired guest replacement migrates local trips', () async {
    final db = await AppDatabase.open(customDbPath: ':memory:');
    final storage = SecureStorage(storage: const FlutterSecureStorage());
    final api = _AuthApi();
    await storage.writeBundle(session: _session('guest'));
    await db.insertPendingTrip(_trip('trip', 'guest'));
    when(api.getMe).thenThrow(const AuthException(message: 'offline'));
    when(api.continueAsGuest)
        .thenAnswer((_) async => _response('new', guest: true));
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWith((ref) async => db),
        authRepositoryProvider.overrideWithValue(
          AuthRepository(api: api, storage: storage),
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    await container.read(authProvider.future);
    container.read(reauthRequiredProvider.notifier).state = true;
    when(api.continueAsGuest)
        .thenThrow(const AuthException(message: 'offline'));
    await expectLater(
      container.read(authProvider.notifier).continueAsGuest(),
      throwsA(isA<AuthException>()),
    );
    expect(container.read(authProvider).asData?.value?.userId, 'guest');
    expect(await db.getPendingTrip('trip', userId: 'guest'), isNotNull);
    when(api.continueAsGuest)
        .thenAnswer((_) async => _response('new', guest: true));
    await container.read(authProvider.notifier).continueAsGuest();
    expect(await db.getPendingTrip('trip', userId: 'guest'), isNull);
    expect(await db.getPendingTrip('trip', userId: 'new'), isNotNull);
    expect(await storage.getToken(), testJwt('new'));
  });

  test('concurrent auth operations serialize through migration', () async {
    final db = await AppDatabase.open(customDbPath: ':memory:');
    final storage = SecureStorage(storage: const FlutterSecureStorage());
    final api = _AuthApi();
    final entered = Completer<void>();
    final release = Completer<void>();
    await storage.writeBundle(session: _session('guest'));
    await db.insertPendingTrip(_trip('trip', 'guest'));
    when(api.getMe).thenThrow(const AuthException(message: 'offline'));
    when(
      () => api.login(
        login: 'login',
        password: 'password',
        guestToken: testJwt('guest'),
        guestId: 'guest',
      ),
    ).thenAnswer((_) async {
      entered.complete();
      await release.future;
      return _response('account');
    });
    when(api.continueAsGuest)
        .thenAnswer((_) async => _response('new', guest: true));
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWith((ref) async => db),
        authRepositoryProvider.overrideWithValue(
          AuthRepository(api: api, storage: storage),
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    await container.read(authProvider.future);
    final notifier = container.read(authProvider.notifier);
    final login = notifier.login(login: 'login', password: 'password');
    await entered.future;
    final guest = notifier.continueAsGuest();
    verifyNever(api.continueAsGuest);
    release.complete();
    await Future.wait([login, guest]);
    expect(await db.getPendingTrip('trip', userId: 'account'), isNotNull);
    expect((await storage.readBundle())?['pending_migration'], isNull);
    expect(container.read(authProvider).asData?.value?.userId, 'new');
  });

  test('synced recorded local trip remains visible and server wins', () async {
    final db = await AppDatabase.open(customDbPath: ':memory:');
    addTearDown(db.close);
    await db.insertPendingTrip(
      _trip(
        'v2',
        'owner',
        status: 'SYNCED',
        result: jsonEncode({'status': 'RECORDED', 'duration_seconds': 10}),
      ),
    );
    await db.insertPendingTrip(
      _trip('private', 'other', status: 'SYNCED', result: '{}'),
    );
    final api = _ProfileApi();
    when(() => api.getTripsHistory('owner', limit: 200))
        .thenAnswer((_) async => {'trips': []});
    when(() => api.getAnalyticsPeriod('owner'))
        .thenAnswer((_) async => {'trips': []});
    final repo = HistoryRepository(db: db, api: api);
    var result = await repo.getHistory('owner');
    expect(result.trips.map((e) => e.sessionId), ['v2']);
    expect(result.trips.single.isSynced, isTrue);
    expect(result.trips.single.durationSeconds, 10);
    expect(result.trips.single.savingsRub, isNull);
    when(() => api.getTripsHistory('owner', limit: 200)).thenAnswer(
      (_) async => {
        'trips': [
          {'session_id': 'v2', 'total_savings_rub': 42},
        ],
      },
    );
    result = await repo.getHistory('owner');
    expect(result.trips, hasLength(1));
    expect(result.trips.single.savingsRub, 42);
  });
}
