import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/presentation/pages/active_trip_page.dart';
import 'package:mobile/presentation/widgets/theme.dart';
import 'package:mobile/presentation/widgets/swipe_to_stop_rail.dart';
import 'package:mobile/providers/recording_provider.dart';

class _StationaryRecording extends RecordingSessionController {
  @override
  RecordingState build() => const RecordingState(
    sessionId: 'real-session',
    userId: 'owner',
    isRecording: true,
    metrics: TripMetrics(elapsedSeconds: 61),
  );
}

void main() {
  for (final width in [320.0, 430.0]) {
    testWidgets('Stationary HUD stays honest with no overflow at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            recordingSessionProvider.overrideWith(_StationaryRecording.new),
          ],
          child: MaterialApp(
            theme: AppTheme.buildTheme(),
            home: const ActiveTripHudPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Поездка активна'), findsOneWidget);
      expect(find.text('01:01'), findsOneWidget);
      // The distance uses the web's `formatDistance`, which drops a trailing
      // «.0» and keeps sub-kilometre values honest.
      expect(find.text('0 км'), findsOneWidget);
      expect(find.text('0.00 ₽'), findsOneWidget);
      // Two sensor pills, side by side.
      expect(find.text('GPS\nпоиск…'), findsOneWidget);
      expect(find.textContaining('Интернет'), findsOneWidget);
      expect(find.text('Влияет на точность итога'), findsOneWidget);
      expect(find.text('Онлайн'), findsNothing);
      expect(find.text('Дистанция'), findsOneWidget);
      expect(find.text('Неровности'), findsOneWidget);
      // The smoothness row is part of the Figma HUD.
      expect(find.text('Индекс плавности'), findsOneWidget);
      expect(find.text('100/100'), findsOneWidget);
      expect(tester.getSize(find.byType(SwipeToStopRail)).width, width - 32);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the perimeter glow follows the bump rate', (tester) async {
    // A rough trip (>= 6 bumps per minute) turns the border red.
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          recordingSessionProvider.overrideWith(_RoughRecording.new),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(),
          home: const ActiveTripHudPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final border = tester
        .widgetList<DecoratedBox>(find.byType(DecoratedBox))
        .map((box) => box.decoration)
        .whereType<BoxDecoration>()
        .where((d) => d.border != null)
        .toList();
    expect(border, isNotEmpty);
    expect(
      border.any((d) => (d.border as Border).top.color == AppTheme.colorAccentRed),
      isTrue,
      reason: 'a rough trip must paint the red #F87171 perimeter',
    );
    // And the score reflects it rather than staying at a perfect 100.
    expect(find.text('100/100'), findsNothing);
  });

  testWidgets('Opening HUD alone never pretends a recording was started', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.buildTheme(),
          home: const ActiveTripHudPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Нет активной поездки'), findsOneWidget);
    expect(
      tester.widget<SwipeToStopRail>(find.byType(SwipeToStopRail)).enabled,
      isFalse,
    );
    expect(find.text('0 км'), findsOneWidget);
    expect(find.text('0.00 ₽'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

/// 61 seconds, 8 bumps: well over the 6/min red threshold.
class _RoughRecording extends RecordingSessionController {
  @override
  RecordingState build() => const RecordingState(
    sessionId: 'rough-session',
    userId: 'owner',
    isRecording: true,
    metrics: TripMetrics(elapsedSeconds: 61, bumpCount: 8, gpsLocked: true),
  );
}
