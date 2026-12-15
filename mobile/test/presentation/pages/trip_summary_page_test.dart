import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/data/datasources/local/app_database.dart';
import 'package:mobile/domain/models/auth_session.dart';
import 'package:mobile/presentation/pages/trip_summary_page.dart';
import 'package:mobile/presentation/widgets/theme.dart';
import 'package:mobile/providers/auth_provider.dart';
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

Widget _build(PendingTripRow row) {
  return ProviderScope(
    overrides: [
      authProvider.overrideWith(_FakeAuthNotifier.new),
      localTripProvider(
        'stored-session',
      ).overrideWith((ref) async => row),
      // No engine in a widget test: the automatic attempt must degrade to
      // "nothing happened" and leave the honest pending state in place.
      offlineSyncEngineProvider.overrideWith((ref) async => null),
      retryQueuedTripProvider.overrideWith(
        (ref) => (self, sessionId) async {},
      ),
    ],
    child: MaterialApp(
      theme: AppTheme.buildTheme(),
      home: const TripSummaryPage(sessionId: 'stored-session'),
    ),
  );
}

void main() {
  group('TripSummaryPage', () {
    testWidgets('renders the real synced server metrics', (tester) async {
      await tester.pumpWidget(_build(_row(status: 'SYNCED', serverResult: _encode())));
      await tester.pumpAndSettle();

      expect(find.text('Выгода сохранена'), findsOneWidget);
      // cost_savings_rub
      expect(find.text('+87.35 ₽'), findsOneWidget);
      // smooth_score / 100
      expect(find.text('82/100'), findsOneWidget);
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

    testWidgets('missing server metrics stay «нет данных», never 0', (
      tester,
    ) async {
      // A result that only carries the session id: nothing else was sent.
      await tester.pumpWidget(
        _build(
          _row(status: 'SYNCED', serverResult: '{"session_id":"stored-session"}'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Выгода сохранена'), findsOneWidget);
      expect(find.text('+0.00 ₽'), findsNothing);
      expect(find.text('0/100'), findsNothing);
      expect(find.text('нет данных'), findsWidgets);
    });

    testWidgets('PENDING shows the honest on-device state, never a credit', (
      tester,
    ) async {
      await tester.pumpWidget(_build(_row(status: 'PENDING')));
      await tester.pumpAndSettle();

      expect(
        find.text('Поездка сохранена на устройстве — ожидает отправки'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Экономия ещё не рассчитана и не зачислена'),
        findsOneWidget,
      );
      expect(find.text('Время поездки: 01:01'), findsOneWidget);
      expect(find.text('stored-session'), findsOneWidget);
      expect(find.text('Выгода сохранена'), findsNothing);
      expect(find.text('Забрать в копилку'), findsNothing);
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
                      serverResult:
                          '{"session_id":"stored-session","cost_savings_rub":10.5}',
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
      expect(find.text('Выгода сохранена'), findsNothing);

      // Simulate the engine finishing, then the page's refresh.
      synced = true;
      final element = tester.element(find.byType(TripSummaryPage));
      ProviderScope.containerOf(element).invalidate(
        localTripProvider('stored-session'),
      );
      await tester.pumpAndSettle();

      expect(find.text('Выгода сохранена'), findsOneWidget);
      expect(find.text('+10.50 ₽'), findsOneWidget);
    });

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
      expect(find.text('На главный экран'), findsOneWidget);
      expect(find.text('Выгода сохранена'), findsNothing);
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
      expect(find.text('Выгода сохранена'), findsNothing);
      expect(find.text('На главный экран'), findsOneWidget);
    });

    testWidgets('another owner sees no summary for an inaccessible session', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localTripProvider(
              'foreign-session',
            ).overrideWith((ref) async => null),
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

String _encode() {
  // Hand-written JSON keeps the test independent of jsonEncode formatting.
  final buffer = StringBuffer('{');
  var first = true;
  for (final entry in _serverResultJson.entries) {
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
