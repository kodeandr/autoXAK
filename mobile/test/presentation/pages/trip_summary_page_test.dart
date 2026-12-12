import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/data/datasources/local/app_database.dart';
import 'package:mobile/presentation/pages/trip_summary_page.dart';
import 'package:mobile/presentation/widgets/theme.dart';
import 'package:mobile/providers/recovery_provider.dart';

void main() {
  testWidgets('Unsynced local trip never claims credited benefit', (
    tester,
  ) async {
    const id = 'stored-session';
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localTripProvider(id).overrideWith(
            (ref) async => const PendingTripRow(
              sessionId: id,
              userId: 'owner',
              carId: 'car',
              startedAtMs: 1000000,
              endedAtMs: 1061000,
              createdAt: 1061000,
              endReason: 'user',
              status: 'PENDING',
              uploadAttempts: 0,
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(),
          home: const TripSummaryPage(sessionId: id),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Поездка сохранена на устройстве'), findsOneWidget);
    expect(
      find.textContaining('Экономия ещё не рассчитана и не зачислена'),
      findsOneWidget,
    );
    expect(find.text('Время поездки: 01:01'), findsOneWidget);
    expect(find.text(id), findsOneWidget);
    expect(find.text('Выгода сохранена'), findsNothing);
    expect(find.text('Забрать в копилку'), findsNothing);
  });

  testWidgets('Missing trip cannot display stale live metrics', (tester) async {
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

  testWidgets('Another owner sees no summary for an inaccessible session', (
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
}
