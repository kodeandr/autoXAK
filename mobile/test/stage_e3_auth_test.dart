import 'helpers/test_jwt.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobile/data/datasources/local/app_database.dart';
import 'package:mobile/data/datasources/local/secure_storage.dart';
import 'package:mobile/data/datasources/remote/auth_api.dart';
import 'package:mobile/data/models/auth_dto.dart';
import 'package:mobile/data/repositories_impl/auth_repository_impl.dart';
import 'package:mobile/domain/models/auth_exception.dart';
import 'package:mobile/domain/models/auth_session.dart';
import 'package:mobile/presentation/routes/app_router.dart';
import 'package:mobile/providers/auth_provider.dart';
import 'package:mobile/providers/database_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _AuthApi extends Mock implements AuthApi {}

class _FailingDb extends Mock implements AppDatabase {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test(
    'legacy keys migrate to one atomic bundle and reject wrong JWT owner',
    () async {
      const native = FlutterSecureStorage();
      FlutterSecureStorage.setMockInitialValues({
        'autoxak_jwt_token': testJwt('owner'),
        'autoxak_user_id': 'owner',
        'autoxak_is_guest': 'false',
      });
      final storage = SecureStorage(storage: native);
      final bundle = await storage.readBundle();
      expect((bundle!['session'] as Map)['user_id'], 'owner');
      final values = await native.readAll();
      expect(values.keys, ['autoxak_session_bundle_v1']);
      expect(
        SecureStorage.jwtSubjectMatches(testJwt('other'), 'owner'),
        isFalse,
      );

      FlutterSecureStorage.setMockInitialValues({
        'autoxak_jwt_token': testJwt('other'),
        'autoxak_user_id': 'owner',
      });
      expect(await storage.readBundle(), isNull);
      expect(
        (await native.readAll()).containsKey('autoxak_session_bundle_v1'),
        isFalse,
      );
    },
  );

  test(
    'journal migration finishes before the restored owner is published',
    () async {
      final db = await AppDatabase.open(customDbPath: ':memory:');
      final storage = SecureStorage(storage: const FlutterSecureStorage());
      final api = _AuthApi();
      when(api.getMe).thenThrow(const AuthException(message: 'offline'));
      await db.insertPendingTrip(
        PendingTripRow(
          sessionId: 'guest-trip',
          userId: 'guest',
          carId: 'car',
          startedAtMs: 1,
          endedAtMs: 2,
          createdAt: 2,
          endReason: 'user',
          status: 'PENDING',
          uploadAttempts: 0,
        ),
      );
      await storage.writeBundle(
        session: {
          'token': testJwt('account'),
          'user_id': 'account',
          'name': 'Account',
          'car_id': 'car',
          'is_guest': false,
        },
        pendingMigration: {'from_user_id': 'guest', 'to_user_id': 'account'},
      );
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
      final restored = await container.read(authProvider.future);
      expect(restored?.userId, 'account');
      expect(await db.getPendingTrip('guest-trip', userId: 'guest'), isNull);
      expect(
        await db.getPendingTrip('guest-trip', userId: 'account'),
        isNotNull,
      );
      expect((await storage.readBundle())?['pending_migration'], isNull);
    },
  );

  test('a mismatched bundle cannot be restored', () async {
    final storage = SecureStorage(storage: const FlutterSecureStorage());
    final api = _AuthApi();
    await storage.writeBundle(
      session: {
        'token': testJwt('someone-else'),
        'user_id': 'owner',
        'name': 'Owner',
        'car_id': 'car',
        'is_guest': false,
      },
    );
    expect(
      await AuthRepository(api: api, storage: storage).getCurrentSession(),
      isNull,
    );
    verifyNever(api.getMe);
  });

  test(
    'failed local migration leaves WAL and does not publish target',
    () async {
      final storage = SecureStorage(storage: const FlutterSecureStorage());
      final api = _AuthApi();
      final db = _FailingDb();
      await storage.writeBundle(
        session: {
          'token': testJwt('guest'),
          'user_id': 'guest',
          'name': 'Guest',
          'car_id': 'car',
          'is_guest': true,
        },
      );
      when(api.getMe).thenThrow(const AuthException(message: 'offline'));
      when(
        () => api.login(
          login: 'login',
          password: 'password',
          guestToken: testJwt('guest'),
          guestId: 'guest',
        ),
      ).thenAnswer(
        (_) async => AuthTokenResponse(
          token: testJwt('account'),
          userId: 'account',
          name: 'Account',
          carId: 'car',
          isGuest: false,
        ),
      );
      when(() => db.migrateGuestData('guest', 'account'))
          .thenThrow(StateError('sqlite'));
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => db),
          authRepositoryProvider.overrideWithValue(
            AuthRepository(api: api, storage: storage),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(authProvider.future);
      await expectLater(
        container
            .read(authProvider.notifier)
            .login(login: 'login', password: 'password'),
        throwsStateError,
      );
      expect(container.read(authProvider).asData?.value, isNull);
      final bundle = await storage.readBundle();
      expect(bundle?['pending_migration'], {
        'from_user_id': 'guest',
        'to_user_id': 'account',
      });
      expect((bundle?['session'] as Map)['user_id'], 'account');
    },
  );

  test(
    'active guest is retained and a stale 401 cannot pause a new guest',
    () async {
      final api = _AuthApi();
      final db = await AppDatabase.open(customDbPath: ':memory:');
      addTearDown(db.close);
      final storage = SecureStorage(storage: const FlutterSecureStorage());
      await storage.writeBundle(
        session: {
          'token': testJwt('guest-old'),
          'user_id': 'guest-old',
          'name': 'Guest',
          'car_id': 'car',
          'is_guest': true,
        },
      );
      when(api.getMe).thenThrow(const AuthException(message: 'offline'));
      when(api.continueAsGuest).thenAnswer(
        (_) async => AuthTokenResponse(
          token: testJwt('guest-new'),
          userId: 'guest-new',
          name: 'Guest',
          carId: 'car',
          isGuest: true,
        ),
      );
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => db),
          authRepositoryProvider.overrideWithValue(
            AuthRepository(api: api, storage: storage),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(authProvider.future);
      await container.read(authProvider.notifier).continueAsGuest();
      verifyNever(api.continueAsGuest);
      expect(container.read(authProvider).asData?.value?.userId, 'guest-old');

      container.read(reauthRequiredProvider.notifier).state = true;
      await container.read(authProvider.notifier).continueAsGuest();
      expect(container.read(reauthRequiredProvider), isFalse);
      expect(container.read(authProvider).asData?.value?.userId, 'guest-new');
      container.read(authUnauthorizedHandlerProvider)(
        401,
        testJwt('guest-old'),
      );
      expect(container.read(reauthRequiredProvider), isFalse);
      container.read(authUnauthorizedHandlerProvider)(
        401,
        testJwt('guest-new'),
      );
      expect(container.read(reauthRequiredProvider), isTrue);
    },
  );

  test('recording defers reauth redirect until it stops', () {
    const session = AuthSession(
      userId: 'a',
      token: 't',
      name: 'a',
      carId: 'c',
      isGuest: false,
    );
    String? redirect(bool recording) => resolveRouteRedirect(
      location: '/active_trip',
      authState: const AsyncValue.data(session),
      reauthRequired: true,
      isRecording: recording,
    );
    expect(redirect(true), isNull);
    expect(redirect(false), '/auth');
  });
}
