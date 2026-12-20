import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobile/data/datasources/local/app_database.dart';
import 'package:mobile/data/repositories_impl/auth_repository_impl.dart';
import 'package:mobile/domain/models/auth_session.dart';
import 'package:mobile/domain/models/sensor_reading.dart';
import 'package:mobile/infrastructure/native/sensor_bridge.dart';
import 'package:mobile/providers/auth_provider.dart';
import 'package:mobile/providers/database_provider.dart';
import 'package:mobile/providers/recording_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _AuthRepository extends Mock implements AuthRepository {
  _AuthRepository() {
    when(() => pendingMigration).thenAnswer((_) async => null);
    when(completePendingMigration).thenAnswer((_) async {});
  }
}

class _WakeLock implements RecordingWakeLock {
  @override
  Future<void> setEnabled(bool enabled) async {}
}

class _Bridge extends SensorBridge {
  final events = StreamController<SensorEvent>.broadcast(sync: true);
  final stopRequested = Completer<void>();
  String? sessionId;

  @override
  Stream<SensorEvent> get sensorEventStream => events.stream;

  @override
  Future<void> startRecording({required String sessionId}) async {
    this.sessionId = sessionId;
  }

  @override
  Future<void> stopRecording() async {
    if (!stopRequested.isCompleted) stopRequested.complete();
  }

  void emitFinal() => events.add(
    SensorEvent(
      sessionId: sessionId,
      gpsPoints: const [
        GpsPoint(
          timestampMs: 1700000001000,
          latitude: 55,
          longitude: 37,
          speedMps: 0,
          accuracyM: 5,
          speedSource: 'gps',
        ),
      ],
      motionPoints: const [],
      telemetryPoints: const [],
      batchTimestampMs: 1700000001000,
      isFinal: true,
    ),
  );

  @override
  void dispose() {}
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test(
    'guest login migrates offline trips only after confirmed merge',
    () async {
      final db = await AppDatabase.open(customDbPath: ':memory:');
      final repository = _AuthRepository();
      const guest = AuthSession(
        userId: 'guest',
        token: 'guest-token',
        name: 'Guest',
        carId: 'car',
        isGuest: true,
      );
      const account = AuthSession(
        userId: 'account',
        token: 'account-token',
        name: 'Account',
        carId: 'car',
        isGuest: false,
      );
      when(repository.getCurrentSession).thenAnswer((_) async => guest);
      when(
        () => repository.login(
          login: 'login',
          password: 'password',
          guestSession: guest,
          omitGuestProof: false,
        ),
      ).thenAnswer((_) async => account);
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
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => db),
          authRepositoryProvider.overrideWithValue(repository),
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
      expect(container.read(authProvider).asData?.value, account);
      expect(await db.getPendingTrip('guest-trip', userId: 'guest'), isNull);
      expect(
        await db.getPendingTrip('guest-trip', userId: 'account'),
        isNotNull,
      );
    },
  );

  test('failed guest login preserves the previous session', () async {
    final repository = _AuthRepository();
    const guest = AuthSession(
      userId: 'guest',
      token: 'guest-token',
      name: 'Guest',
      carId: 'car',
      isGuest: true,
    );
    when(repository.getCurrentSession).thenAnswer((_) async => guest);
    when(
      () => repository.login(
        login: 'login',
        password: 'wrong',
        guestSession: guest,
        omitGuestProof: false,
      ),
    ).thenThrow(StateError('wrong password'));
    final container = ProviderContainer(
      overrides: [authRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await container.read(authProvider.future);
    await expectLater(
      container
          .read(authProvider.notifier)
          .login(login: 'login', password: 'wrong'),
      throwsStateError,
    );
    expect(container.read(authProvider).asData?.value, guest);
  });

  for (final action in ['logout', 'login']) {
    test(
      '$action waits for native final persistence before changing auth owner',
      () async {
        final db = await AppDatabase.open(customDbPath: ':memory:');
        final bridge = _Bridge();
        final repository = _AuthRepository();
        const previous = AuthSession(
          userId: 'owner-A',
          token: 'token-A',
          name: 'A',
          carId: 'car-A',
          isGuest: false,
        );
        const next = AuthSession(
          userId: 'owner-B',
          token: 'token-B',
          name: 'B',
          carId: 'car-B',
          isGuest: false,
        );
        when(repository.getCurrentSession).thenAnswer((_) async => previous);
        var credentialsChanged = false;
        Future<void> assertDurableBeforeCredentials() async {
          expect(await db.getAnyActiveTrip('owner-A'), isNull);
          final pending = await db.getPendingTrips('owner-A');
          expect(pending, hasLength(1));
          final chunks = await db.getPendingChunksForTrip(
            pending.single.sessionId,
            userId: 'owner-A',
          );
          expect(
            (jsonDecode(
              chunks.single.gpsSamples!,
            ) as List).single['timestamp_ms'],
            1700000001000,
          );
          credentialsChanged = true;
        }

        when(repository.logout)
            .thenAnswer((_) => assertDurableBeforeCredentials());
        when(
          () => repository.login(
            login: 'account',
            password: 'password',
            guestSession: null,
            omitGuestProof: false,
          ),
        ).thenAnswer((_) async {
          await assertDurableBeforeCredentials();
          return next;
        });
        final container = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWith((ref) async => db),
            authRepositoryProvider.overrideWithValue(repository),
            sensorBridgeProvider.overrideWithValue(bridge),
            recordingWakeLockProvider.overrideWithValue(_WakeLock()),
            recordingClockProvider.overrideWithValue(() => 1700000001000),
            // This test asserts auth/persistence ordering, not the upload:
            // the post-stop drain hook must not reach the network here.
            tripCommittedSyncProvider.overrideWithValue((ref) async {}),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await bridge.events.close();
          await db.close();
        });
        await container.read(authProvider.future);
        final controller = container.read(recordingSessionProvider.notifier);
        final id = await controller.startTrip(
          userId: previous.userId,
          carId: previous.carId,
        );
        final auth = container.read(authProvider.notifier);
        final changing = action == 'logout'
            ? auth.logout()
            : auth.login(login: 'account', password: 'password');
        await bridge.stopRequested.future;
        expect(credentialsChanged, isFalse);
        expect(container.read(authProvider).asData?.value?.userId, 'owner-A');
        expect((await db.getAnyActiveTrip('owner-A'))!.sessionId, id);
        bridge.emitFinal();
        await changing;
        expect(credentialsChanged, isTrue);
        expect(
          container.read(authProvider).asData?.value?.userId,
          action == 'logout' ? isNull : 'owner-B',
        );
        expect(container.read(recordingSessionProvider).sessionId, isNull);
        expect(await db.getPendingTrips('owner-B'), isEmpty);
      },
    );
  }
}
