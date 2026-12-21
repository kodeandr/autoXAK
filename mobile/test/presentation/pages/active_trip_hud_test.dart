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
      expect(find.text('0.00 км'), findsOneWidget);
      expect(find.text('0.00 ₽'), findsOneWidget);
      expect(find.text('GPS\nпоиск…'), findsOneWidget);
      expect(find.text('Онлайн'), findsNothing);
      expect(find.text('Дистанция'), findsOneWidget);
      expect(find.text('Неровности'), findsOneWidget);
      expect(tester.getSize(find.byType(SwipeToStopRail)).width, width - 32);
      expect(tester.takeException(), isNull);
    });
  }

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
    expect(find.text('0.00 км'), findsOneWidget);
    expect(find.text('0.00 ₽'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
