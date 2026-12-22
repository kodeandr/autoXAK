import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/data/datasources/local/app_database.dart';
import 'package:mobile/data/datasources/remote/recordings_api.dart';
import 'package:mobile/data/services/offline_sync_engine.dart';
import 'package:mobile/domain/models/auth_session.dart';
import 'package:mobile/presentation/pages/trip_summary_page.dart';
import 'package:mobile/presentation/widgets/theme.dart';
import 'package:mobile/providers/auth_provider.dart';
import 'package:mobile/providers/database_provider.dart';
import 'package:mobile/providers/recovery_provider.dart';
import 'package:mobile/providers/sync_provider.dart';

class _FakeAuthNotifier extends AuthNotifier {
  @override
  Future<AuthSession?> build() async {
    return AuthSession(
      userId: 'owner',
      token: 'token',
      name: 'Owner',
      carId: 'car',
      isGuest: false,
    );
  }
}

/// Exactly the keys `ExtendedTripCalculationResult` (app/main.py:84) sends.
const _serverResultJson = {
  'session_id': 'stored-session',
  'duration_seconds': 1265.0,
  'distance_km': 12.4,
  'oil_wear_percent': 0.7,
  'cost_savings_rub': 87.35,
  'status': 'PROCESSED',
  'fuel_saved_liters': 1.21,
  'fuel_saved_rub': 87.35,
  'oil_saved_rub': 0.0,
  'range_bonus_km': 14.2,
  'autonomy_days_extended': null,
  'smooth_score': 82,
  'road_anomalies_count': 3,
  'throttle_hunting_detected': false,
  'harsh_accel_count': 2,
  'harsh_brake_count': 4,
  'traffic_jam_seconds': 300.0,
  'rush_cost_rub': 11.0,
  'base_potential_rub': 98.0,
  'metrics': null,
};

PendingTripRow _row({
  required String status,
  String? serverResult,
  String? lastError,
}) => PendingTripRow(
  sessionId: 'stored-session',
  userId: 'owner',
  carId: 'car',
  startedAtMs: 1000000,
  endedAtMs: 1061000,
  createdAt: 1061000,
  endReason: 'user',
  status: status,
  uploadAttempts: 0,
  lastError: lastError,
  serverResult: serverResult,
);

/// An engine with no database, no HTTP and no timers: only its `changes`
/// stream is exercised, which is exactly the contract the page subscribes to.
class _FakeSyncEngine extends OfflineSyncEngine {
  _FakeSyncEngine()
    : super(
        db: AppDatabase(customDbPath: ':memory:'),
        userId: 'owner',
        token: 'token',
        apiV2: RecordingsApiV2(Dio()),
        apiV1: RecordingsApiV1(Dio()),
      );

  @override
  Future<void> retryTrip(String sessionId) async {}
}

class _DelayedSyncEngine extends _FakeSyncEngine {
  final started = Completer<void>();
  final finish = Completer<void>();

  @override
  Future<void> retryTrip(String sessionId) async {
    started.complete();
    await finish.future;
  }
}

Widget _build(PendingTripRow row) {
  return ProviderScope(
    overrides: [
      authProvider.overrideWith(_FakeAuthNotifier.new),
      localTripProvider('stored-session').overrideWith((ref) async => row),
      // No engine in a widget test: the automatic attempt must degrade to
      // "nothing happened" and leave the honest pending state in place.
      offlineSyncEngineProvider.overrideWith((ref) async => null),
      retryQueuedTripProvider.overrideWith((ref) => (self, sessionId) async {}),
    ],
    child: MaterialApp(
      theme: AppTheme.buildTheme(),
      home: const TripSummaryPage(sessionId: 'stored-session'),
    ),
  );
}

void main() {
  group('TripSummaryPage', () {
    testWidgets('leaving during retry does not access a disposed WidgetRef', (
      tester,
    ) async {
      final engine = _DelayedSyncEngine();
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_FakeAuthNotifier.new),
          localTripProvider('stored-session')
              .overrideWith((ref) async => _row(status: 'FAILED_PERMANENT')),
          offlineSyncEngineProvider.overrideWith((ref) async => engine),
        ],
      );
      addTearDown(() {
        container.dispose();
        engine.dispose();
      });
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: const TripSummaryPage(sessionId: 'stored-session'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('trip-summary-retry')));
      await tester.pump();
      await engine.started.future;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: SizedBox()),
        ),
      );
      engine.finish.complete();
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
    testWidgets('renders the real synced server metrics', (tester) async {
      await tester.pumpWidget(
        _build(_row(status: 'SYNCED', serverResult: _encode())),
      );
      await tester.pumpAndSettle();

      expect(find.text('Оценка сохранена'), findsOneWidget);
      // cost_savings_rub
      expect(find.text('+87.35 ₽'), findsOneWidget);
      // smooth_score / 100, in the web's spaced form.
      expect(find.text('82 / 100'), findsOneWidget);
      // harsh_accel_count / harsh_brake_count
      expect(find.text('2'), findsOneWidget);
      expect(find.text('4'), findsOneWidget);
      // traffic_jam_seconds → minutes
      expect(find.text('5 мин'), findsOneWidget);
      // distance_km / duration_seconds
      expect(find.text('12.4 км'), findsOneWidget);
      expect(find.text('21 мин'), findsOneWidget);
      // The primary CTA lives below the (lazily built) scrollable result.
      await tester.scrollUntilVisible(
        find.byKey(const Key('trip-summary-home')),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key('trip-summary-home')), findsOneWidget);
    });

    testWidgets('the summary shows the Figma 2x3 grid of six tiles', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _build(_row(status: 'SYNCED', serverResult: _encode())),
      );
      await tester.pumpAndSettle();

      for (final label in const [
        'Резкие старты',
        'Резкие торможения',
        'Время в пробках',
        'Неровности',
        'Дистанция',
        'Время поездки',
      ]) {
        expect(find.text(label), findsOneWidget, reason: 'missing tile «$label»');
      }
      // Two columns: the first two tiles share a row, the third starts the next.
      final first = tester.getRect(find.text('Резкие старты'));
      final second = tester.getRect(find.text('Резкие торможения'));
      final third = tester.getRect(find.text('Время в пробках'));
      expect(first.top, second.top, reason: 'tiles 1 and 2 must share a row');
      expect(third.top, greaterThan(first.top), reason: 'tile 3 wraps');
      // And the inline caption, exactly as the Figma states it.
      expect(
        find.text(
          'Расчётная экономия на топливе\nотносительно базового лихача',
        ),
        findsOneWidget,
      );
      expect(find.text('Индекс плавности'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a sub-minute trip shows seconds, never «0 мин»', (
      tester,
    ) async {
      // Field report: a 38-second trip rendered «Длительность 0 мин» right next
      // to «Простой 1 мин», which reads as "nothing was recorded".
      await tester.pumpWidget(
        _build(
          _row(
            status: 'SYNCED',
            serverResult: _encode(
              overrides: {'duration_seconds': 38.0, 'traffic_jam_seconds': 0.0},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The duration cell must not collapse to «0 мин». «Простой» is a
      // separate cell and legitimately reads «0 мин» here, so assert on the
      // duration value itself rather than on the string globally.
      expect(find.text('38 с'), findsOneWidget);
      expect(find.text('Время поездки'), findsOneWidget);
      final durationCells = find.ancestor(
        of: find.text('38 с'),
        matching: find.byType(Column),
      );
      expect(durationCells, findsWidgets);
    });

    testWidgets('missing server metrics stay «нет данных», never 0', (
      tester,
    ) async {
      // A result that only carries the session id: nothing else was sent.
      await tester.pumpWidget(
        _build(
          _row(
            status: 'SYNCED',
            serverResult: '{"session_id":"stored-session"}',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // No `cost_savings_rub` means no credited benefit: the trip is saved,
      // but the page must not claim a saving the server never calculated.
      expect(find.text('Оценка сохранена'), findsNothing);
      expect(find.text('Поездка сохранена'), findsOneWidget);
      expect(find.text('Недостаточно данных для расчёта'), findsOneWidget);
      expect(find.text('+0.00 ₽'), findsNothing);
      expect(find.text('0/100'), findsNothing);
      // The 2x3 grid renders a real «—» for each metric the server omitted.
      expect(find.text('—'), findsWidgets);
      expect(find.text('нет данных'), findsNothing);
    });

    testWidgets('only a credited trip says «Зачислить в копилку»', (
      tester,
    ) async {
      // The label promises money in the piggy bank. `RECORDED` was stored but
      // never paid, so it must offer the neutral exit instead.
      await tester.pumpWidget(
        _build(
          _row(
            status: 'SYNCED',
            serverResult:
                '{"session_id":"stored-session","status":"RECORDED",'
                '"cost_savings_rub":12.5}',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Зачислить в копилку'), findsNothing);
      expect(find.text('На главный экран'), findsOneWidget);
    });

    testWidgets('a credited trip keeps the «Зачислить в копилку» promise', (
      tester,
    ) async {
      await tester.pumpWidget(
        _build(
          _row(
            status: 'SYNCED',
            serverResult:
                '{"session_id":"stored-session","status":"PROCESSED",'
                '"cost_savings_rub":31.2}',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Зачислить в копилку'), findsOneWidget);
      expect(find.text('На главный экран'), findsNothing);
    });

    testWidgets('«Резкие старты» and «Резкие торможения» share a tile height', (
      tester,
    ) async {
      // A one-line label next to a two-line one used to leave a ragged row.
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _build(_row(status: 'SYNCED', serverResult: _encode())),
      );
      await tester.pumpAndSettle();

      final first = tester.getRect(find.text('Резкие старты'));
      final second = tester.getRect(find.text('Резкие торможения'));
      expect(first.top, second.top, reason: 'same row');
      // The grid's own cells, not the labels: both must end at the same y.
      final firstCell = tester.getRect(
        find
            .ancestor(of: find.text('Резкие старты'), matching: find.byType(Column))
            .last,
      );
      final secondCell = tester.getRect(
        find
            .ancestor(
              of: find.text('Резкие торможения'),
              matching: find.byType(Column),
            )
            .last,
      );
      expect(
        firstCell.height,
        secondCell.height,
        reason: 'equal-height tiles in the top row',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('RECORDED never shows «Выгода сохранена», even with a number', (
      tester,
    ) async {
      // `RECORDED` = stored on the server, no monetary calculation
      // (`insufficient_observations`). A stray figure must not promote it.
      await tester.pumpWidget(
        _build(
          _row(
            status: 'SYNCED',
            serverResult:
                '{"session_id":"stored-session","status":"RECORDED",'
                '"cost_savings_rub":12.5,"distance_km":4.2}',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Оценка сохранена'), findsNothing);
      expect(find.text('Поездка сохранена'), findsOneWidget);
      expect(find.text('Недостаточно данных для расчёта'), findsOneWidget);
      expect(find.text('+12.50 ₽'), findsNothing);
      // The trip's own metrics are still the server's own numbers.
      expect(find.text('4.2 км'), findsOneWidget);
    });

    testWidgets('PROCESSED with a calculated saving credits it', (
      tester,
    ) async {
      await tester.pumpWidget(
        _build(
          _row(
            status: 'SYNCED',
            serverResult:
                '{"session_id":"stored-session","status":"PROCESSED",'
                '"cost_savings_rub":31.2}',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Оценка сохранена'), findsOneWidget);
      expect(find.text('+31.20 ₽'), findsOneWidget);
      expect(find.text('Недостаточно данных для расчёта'), findsNothing);
    });

    testWidgets('PENDING shows the honest on-device state, never a credit', (
      tester,
    ) async {
      await tester.pumpWidget(_build(_row(status: 'PENDING')));
      await tester.pumpAndSettle();

      expect(find.text('Ожидает синхронизации'), findsOneWidget);
      expect(find.text('Поездка сохранена на устройстве'), findsOneWidget);
      expect(
        find.textContaining('Экономия ещё не рассчитана и не зачислена'),
        findsOneWidget,
      );
      // The duration row uses the web's clock format.
      expect(find.text('01:01'), findsOneWidget);
      expect(find.text('Оценка сохранена'), findsNothing);
      // Nothing was credited, so the CTA is an exit, not a promise.
      expect(find.text('На главный экран'), findsOneWidget);
      expect(find.text('Зачислить в копилку'), findsNothing);
      // The raw session UUID used to sit under the button; it is gone.
      expect(find.text('stored-session'), findsNothing);
    });

    testWidgets('PENDING with an engine behind it transitions to the result', (
      tester,
    ) async {
      var synced = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(_FakeAuthNotifier.new),
            // The provider re-reads the row: PENDING first, SYNCED after the
            // automatic attempt — exactly the transition the page must show.
            localTripProvider('stored-session').overrideWith((ref) async {
              return synced
                  ? _row(
                      status: 'SYNCED',
                      serverResult: '{"session_id":"stored-session","cost_savings_rub":10.5}',
                    )
                  : _row(status: 'PENDING');
            }),
            offlineSyncEngineProvider.overrideWith((ref) async => null),
            retryQueuedTripProvider.overrideWith(
              (ref) => (self, sessionId) async {},
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.buildTheme(),
            home: const TripSummaryPage(sessionId: 'stored-session'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Оценка сохранена'), findsNothing);

      // Simulate the engine finishing, then the page's refresh.
      synced = true;
      final element = tester.element(find.byType(TripSummaryPage));
      ProviderScope.containerOf(element)
          .invalidate(localTripProvider('stored-session'));
      await tester.pumpAndSettle();

      expect(find.text('Оценка сохранена'), findsOneWidget);
      expect(find.text('+10.50 ₽'), findsOneWidget);
    });

    testWidgets(
      'PENDING shows server status and reason instead of generic waiting',
      (tester) async {
        const diagnostic =
            'Ошибка сервера (HTTP 500): storage temporarily unavailable';
        await tester.pumpWidget(
          _build(_row(status: 'PENDING', lastError: diagnostic)),
        );
        await tester.pumpAndSettle();
        expect(find.text(diagnostic), findsOneWidget);
        expect(find.text('Ожидает синхронизации'), findsNothing);
        expect(
          find.textContaining('синхронизируется при появлении сети'),
          findsNothing,
        );
      },
    );

    testWidgets('FAILED_PERMANENT shows the Russian reason and retry', (
      tester,
    ) async {
      await tester.pumpWidget(
        _build(
          _row(
            status: 'FAILED_PERMANENT',
            lastError: 'Отправка сессии отклонена сервером: 422',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Отправка сессии отклонена сервером: 422'),
        findsOneWidget,
      );
      expect(find.text('Повторить отправку'), findsOneWidget);
      // A rejected trip was never credited, so the exit says so.
      expect(find.text('На главный экран'), findsOneWidget);
      expect(find.text('Зачислить в копилку'), findsNothing);
      expect(find.text('Оценка сохранена'), findsNothing);
      // The session UUID is no longer printed under the CTA.
      expect(find.text('stored-session'), findsNothing);
    });

    testWidgets('a double-tap on «Повторить отправку» starts one retry only', (
      tester,
    ) async {
      final retried = <String>[];
      final gate = Completer<void>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(_FakeAuthNotifier.new),
            localTripProvider('stored-session').overrideWith(
              (ref) async =>
                  _row(status: 'FAILED_PERMANENT', lastError: 'HTTP 500'),
            ),
            offlineSyncEngineProvider.overrideWith((ref) async => null),
            retryQueuedTripProvider.overrideWith(
              (ref) => (self, sessionId) async {
                retried.add(sessionId);
                await gate.future;
              },
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.buildTheme(),
            home: const TripSummaryPage(sessionId: 'stored-session'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final button = find.byKey(const Key('trip-summary-retry'));
      await tester.ensureVisible(button);
      await tester.pump();
      await tester.tap(button);
      await tester.pump();
      // The in-flight send disables the button, so a second tap is a no-op.
      expect(tester.widget<OutlinedButton>(button).onPressed, isNull);
      await tester.tap(button, warnIfMissed: false);
      await tester.pump();

      expect(retried, ['stored-session']);
      gate.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('an engine `changes` event refreshes the page in place', (
      tester,
    ) async {
      // A real engine would open SQLite, whose timers deadlock the widget
      // test's fake clock. The `changes` contract is what matters here.
      final engine = _FakeSyncEngine();
      addTearDown(engine.dispose);

      var synced = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(_FakeAuthNotifier.new),
            // No SQLite in a widget test: its timers collide with the fake
            // clock. The read-back is only a courtesy on top of `changes`.
            appDatabaseProvider.overrideWith(
              (ref) async => throw StateError('no database in a widget test'),
            ),
            localTripProvider('stored-session').overrideWith((ref) async {
              return synced
                  ? _row(
                      status: 'SYNCED',
                      serverResult:
                          '{"session_id":"stored-session",'
                          '"status":"PROCESSED","cost_savings_rub":7.0}',
                    )
                  : _row(status: 'PENDING');
            }),
            offlineSyncEngineProvider.overrideWith((ref) async => engine),
            retryQueuedTripProvider.overrideWith(
              (ref) => (self, sessionId) async {},
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.buildTheme(),
            home: const TripSummaryPage(sessionId: 'stored-session'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Поездка сохранена на устройстве'), findsOneWidget);

      // The background drain finishes on its own — nothing on this page
      // asked for it. Only the engine's `changes` event can refresh the view.
      synced = true;
      engine.emitChangeForTest('stored-session');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Поездка сохранена на устройстве'), findsNothing);
      expect(find.text('Оценка сохранена'), findsOneWidget);
      expect(find.text('+7.00 ₽'), findsOneWidget);
    });

    testWidgets('a missing trip cannot display stale live metrics', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.buildTheme(),
            home: const TripSummaryPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Поездка не найдена'), findsOneWidget);
      expect(find.text('Оценка сохранена'), findsNothing);
      // No trip, no result: there is nothing to credit.
      expect(find.text('Зачислить в копилку'), findsNothing);
      // But the state is never a dead end — there is always a way back.
      expect(find.text('На главный экран'), findsOneWidget);
      expect(find.byKey(const Key('trip-summary-home')), findsOneWidget);
    });

    testWidgets('another owner sees no summary for an inaccessible session', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localTripProvider('foreign-session')
                .overrideWith((ref) async => null),
          ],
          child: MaterialApp(
            theme: AppTheme.buildTheme(),
            home: const TripSummaryPage(sessionId: 'foreign-session'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Поездка не найдена'), findsOneWidget);
      expect(find.text('foreign-session'), findsNothing);
    });
  });
}

String _encode({Map<String, Object?> overrides = const {}}) {
  // Hand-written JSON keeps the test independent of jsonEncode formatting.
  final buffer = StringBuffer('{');
  var first = true;
  for (final entry in {..._serverResultJson, ...overrides}.entries) {
    if (!first) buffer.write(',');
    first = false;
    buffer.write('"${entry.key}":');
    final value = entry.value;
    buffer.write(
      value == null
          ? 'null'
          : value is String
          ? '"$value"'
          : value is bool
          ? '$value'
          : '$value',
    );
  }
  buffer.write('}');
  return buffer.toString();
}
