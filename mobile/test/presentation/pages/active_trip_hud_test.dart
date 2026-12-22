import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/infrastructure/native/display_bridge.dart';
import 'package:mobile/presentation/pages/active_trip_page.dart';
import 'package:mobile/presentation/widgets/theme.dart';
import 'package:mobile/presentation/widgets/swipe_to_stop_rail.dart';
import 'package:mobile/providers/recording_provider.dart';
import 'package:mobile/providers/sync_provider.dart';

class _StationaryRecording extends RecordingSessionController {
  @override
  RecordingState build() => const RecordingState(
    sessionId: 'real-session',
    userId: 'owner',
    isRecording: true,
    metrics: TripMetrics(elapsedSeconds: 61),
  );
}

/// Every device under test starts with the same queue label: online.
const _online = 'Готов';

/// Stands in for `com.autoxak.mobile/display`, which no widget test has.
///
/// [radii] is the raw platform payload — exactly what `MainActivity` sends.
void _mockDisplay(Map<String, double>? radii) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(DisplayBridge.methodChannel, (call) async {
        if (call.method != 'getScreenCornerRadii') return null;
        return radii;
      });
}

/// The radii the painter actually used, i.e. what reached the canvas.
ScreenCornerRadii _paintedRadii(WidgetTester tester) {
  final painter = tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((paint) => paint.painter)
      .whereType<ScreenPerimeterPainter>()
      .single;
  return painter.radii;
}

Color _paintedColor(WidgetTester tester) {
  final painter = tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((paint) => paint.painter)
      .whereType<ScreenPerimeterPainter>()
      .single;
  return painter.color;
}

Widget _hud({
  required RecordingSessionController Function() recording,
  required String syncLabel,
  EdgeInsets? viewPadding,
}) {
  return ProviderScope(
    overrides: [
      recordingSessionProvider.overrideWith(recording),
      syncStatusLabelProvider.overrideWith((ref) async => syncLabel),
    ],
    child: MaterialApp(
      theme: AppTheme.buildTheme(),
      // The fallback path reads the view's insets, so the test controls them
      // the same way a real phone does.
      home: MediaQuery(
        data: MediaQueryData(viewPadding: viewPadding ?? EdgeInsets.zero),
        child: const ActiveTripHudPage(),
      ),
    ),
  );
}

void main() {
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(DisplayBridge.methodChannel, null);
  });

  testWidgets('a rounded phone paints the exact per-corner hardware radii', (
    tester,
  ) async {
    // 79QK6HIN9DAIT4US-shaped glass: four different radii, as `RoundedCorner`
    // reports them once MainActivity has divided by the display density.
    _mockDisplay(const {
      'topLeft': 30.0,
      'topRight': 30.0,
      'bottomLeft': 24.0,
      'bottomRight': 24.0,
    });

    await tester.pumpWidget(
      _hud(
        recording: _StationaryRecording.new,
        syncLabel: _online,
        viewPadding: const EdgeInsets.only(top: 24),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      _paintedRadii(tester),
      const ScreenCornerRadii(
        topLeft: 30,
        topRight: 30,
        bottomLeft: 24,
        bottomRight: 24,
      ),
      reason: 'the hardware radii must win over any fallback',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a rectangular screen paints a square perimeter', (tester) async {
    _mockDisplay(const {
      'topLeft': 0.0,
      'topRight': 0.0,
      'bottomLeft': 0.0,
      'bottomRight': 0.0,
    });

    await tester.pumpWidget(
      _hud(recording: _StationaryRecording.new, syncLabel: _online),
    );
    await tester.pumpAndSettle();

    expect(_paintedRadii(tester), ScreenCornerRadii.zero);
    expect(_paintedRadii(tester).isRounded, isFalse);
  });

  testWidgets('an unreadable display with insets falls back to a round corner', (
    tester,
  ) async {
    // The channel answers nothing at all — an older API, or a platform that
    // simply has no `RoundedCorner`. The cutout still proves the panel is not
    // a plain rectangle, so a square border would be clipped.
    _mockDisplay(null);

    await tester.pumpWidget(
      _hud(
        recording: _StationaryRecording.new,
        syncLabel: _online,
        viewPadding: const EdgeInsets.only(bottom: 48),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      _paintedRadii(tester),
      const ScreenCornerRadii(
        topLeft: kFallbackRoundedCornerRadius,
        topRight: kFallbackRoundedCornerRadius,
        bottomLeft: kFallbackRoundedCornerRadius,
        bottomRight: kFallbackRoundedCornerRadius,
      ),
    );
  });

  testWidgets('a display that reports nothing and has no insets stays square', (
    tester,
  ) async {
    _mockDisplay(null);

    await tester.pumpWidget(
      _hud(recording: _StationaryRecording.new, syncLabel: _online),
    );
    await tester.pumpAndSettle();

    expect(_paintedRadii(tester), ScreenCornerRadii.zero);
  });

  testWidgets('«Офлайн: 2» shows «Интернет не подключен» on the HUD', (
    tester,
  ) async {
    // The old check compared against the literal 'Офлайн: 0', so two queued
    // trips read as a live connection.
    await tester.pumpWidget(
      _hud(recording: _StationaryRecording.new, syncLabel: 'Офлайн: 2'),
    );
    await tester.pumpAndSettle();

    expect(find.text('Интернет\nне подключен'), findsOneWidget);
    expect(find.text('Интернет\nподключен'), findsNothing);
    expect(find.byIcon(Icons.wifi_off), findsOneWidget);
  });

  testWidgets('«Готов» shows the connected pill', (tester) async {
    await tester.pumpWidget(
      _hud(recording: _StationaryRecording.new, syncLabel: 'Готов'),
    );
    await tester.pumpAndSettle();

    expect(find.text('Интернет\nподключен'), findsOneWidget);
    expect(find.byIcon(Icons.wifi), findsOneWidget);
  });

  testWidgets('road bumps never drop the live index below 100', (tester) async {
    // Z-Veto: a bump is the road's doing. «Тест: неровность» proves the count
    // rises while the driver does nothing — the score and the perimeter must
    // not react to it.
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    _mockDisplay(const {
      'topLeft': 20.0,
      'topRight': 20.0,
      'bottomLeft': 20.0,
      'bottomRight': 20.0,
    });

    await tester.pumpWidget(
      _hud(recording: _RoughRecording.new, syncLabel: _online),
    );
    await tester.pumpAndSettle();

    // 8 bumps in 61 seconds is 7.9/min — over the old 6/min red threshold.
    expect(find.text('8'), findsOneWidget, reason: 'the bumps are still counted');
    expect(find.text('100/100'), findsOneWidget);
    expect(
      _paintedColor(tester),
      AppTheme.colorAccentGreen,
      reason: 'bumps must not turn the perimeter red',
    );
    expect(_paintedColor(tester), isNot(AppTheme.colorAccentRed));
    expect(_paintedColor(tester), isNot(AppTheme.colorAccentYellow));
  });

  testWidgets('the HUD lays out without overflow at 360x640, 390x844 and the '
      'physical phone size', (tester) async {
    for (final size in const [
      Size(360, 640),
      Size(390, 844),
      // 79QK6HIN9DAIT4US in logical pixels: 1080x2400 at 2.75x.
      Size(392.7, 872.7),
    ]) {
      tester.view.physicalSize = size * 2.75;
      tester.view.devicePixelRatio = 2.75;
      _mockDisplay(const {
        'topLeft': 32.0,
        'topRight': 32.0,
        'bottomLeft': 32.0,
        'bottomRight': 32.0,
      });

      await tester.pumpWidget(
        _hud(
          recording: _StationaryRecording.new,
          syncLabel: _online,
          viewPadding: const EdgeInsets.only(top: 24, bottom: 48),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester.takeException(),
        isNull,
        reason: 'no overflow at $size',
      );
      expect(find.text('Индекс плавности'), findsOneWidget);
      expect(find.byType(SwipeToStopRail), findsOneWidget);
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  for (final width in [320.0, 430.0]) {
    testWidgets('Stationary HUD stays honest with no overflow at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      _mockDisplay(const {
        'topLeft': 24.0,
        'topRight': 24.0,
        'bottomLeft': 24.0,
        'bottomRight': 24.0,
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            recordingSessionProvider.overrideWith(_StationaryRecording.new),
            syncStatusLabelProvider.overrideWith((ref) async => 'Готов'),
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

  testWidgets('Opening HUD alone never pretends a recording was started', (
    tester,
  ) async {
    _mockDisplay(null);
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
