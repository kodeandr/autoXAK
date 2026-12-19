import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile/presentation/widgets/swipe_to_stop_rail.dart';
import 'package:mobile/presentation/widgets/theme.dart';

const _trackKey = ValueKey('swipe-to-stop-track');
const _thumbKey = ValueKey('swipe-to-stop-thumb');

Future<void> _pumpRail(
  WidgetTester tester, {
  required double screenWidth,
  required Future<void> Function() onStop,
  bool enabled = true,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(screenWidth, 640);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.buildTheme(),
      home: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Align(
              alignment: Alignment.topCenter,
              child: SwipeToStopRail(onStop: onStop, enabled: enabled),
            ),
          ),
        ),
      ),
    ),
  );
}

double _thumbLeft(WidgetTester tester) =>
    tester.getTopLeft(find.byKey(_thumbKey)).dx;

/// Account for the gesture recognizer's touch slop rather than assuming every
/// pixel of the initial pointer movement is delivered as a drag update.
Future<TestGesture> _dragTo(WidgetTester tester, double fraction) async {
  final track = tester.getRect(find.byKey(_trackKey));
  final restingLeft = track.left + 4;
  final maxDrag = track.width - 56 - 2 * 4;
  final gesture = await tester.startGesture(
    tester.getCenter(find.byKey(_thumbKey)),
  );
  await gesture.moveBy(const Offset(20, 0));
  await tester.pump();
  final currentDx = _thumbLeft(tester) - restingLeft;
  await gesture.moveBy(Offset(maxDrag * fraction - currentDx, 0));
  await tester.pump();
  return gesture;
}

void main() {
  for (final screenWidth in <double>[320, 430]) {
    group('SwipeToStopRail on ${screenWidth.toInt()}px screen', () {
      testWidgets('fills available width, is 64px high, and never overflows', (
        tester,
      ) async {
        await _pumpRail(tester, screenWidth: screenWidth, onStop: () async {});

        final railRect = tester.getRect(find.byType(SwipeToStopRail));
        final thumbRect = tester.getRect(find.byKey(_thumbKey));
        expect(railRect.width, screenWidth - 32);
        expect(railRect.height, 64);
        expect(railRect.left, 16);
        expect(railRect.right, screenWidth - 16);
        expect(thumbRect.width, 56);
        expect(thumbRect.left, railRect.left + 4);
        expect(find.text('Свайп для завершения'), findsOneWidget);
        expect(tester.takeException(), isNull);

        final gesture = await _dragTo(tester, 1);
        expect(
          tester.getRect(find.byKey(_thumbKey)).right,
          closeTo(railRect.right - 4, 0.01),
        );
        expect(tester.takeException(), isNull);
        await gesture.cancel();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });

      testWidgets('below 75 percent animates back without stopping', (
        tester,
      ) async {
        var stops = 0;
        await _pumpRail(
          tester,
          screenWidth: screenWidth,
          onStop: () async {
            stops++;
          },
        );
        final start = _thumbLeft(tester);
        final gesture = await _dragTo(tester, 0.74);
        final draggedLeft = _thumbLeft(tester);
        expect(find.text('Свайп для завершения'), findsOneWidget);
        expect(find.text('Отпустите для остановки'), findsNothing);
        await gesture.up();
        await tester.pump();
        expect(stops, 0);
        expect(_thumbLeft(tester), greaterThan(start));
        await tester.pump(const Duration(milliseconds: 110));
        expect(_thumbLeft(tester), greaterThan(start));
        expect(_thumbLeft(tester), lessThan(draggedLeft));
        await tester.pumpAndSettle();
        expect(_thumbLeft(tester), closeTo(start, 0.01));
        expect(stops, 0);
        expect(tester.takeException(), isNull);
      });

      for (final fraction in <double>[0.75, 1]) {
        testWidgets('release at $fraction stops exactly once', (tester) async {
          var stops = 0;
          final pending = Completer<void>();
          await _pumpRail(
            tester,
            screenWidth: screenWidth,
            onStop: () {
              stops++;
              return pending.future;
            },
          );

          final gesture = await _dragTo(tester, fraction);
          expect(find.text('Отпустите для остановки'), findsOneWidget);
          expect(stops, 0); // Crossing alone must not complete the trip.
          await gesture.up();
          await tester.pump();
          expect(stops, 1);
          expect(find.text('Завершаем поездку…'), findsOneWidget);

          // Further gestures while the future is pending cannot duplicate it.
          await tester.drag(find.byKey(_trackKey), const Offset(-200, 0));
          await tester.pump();
          expect(stops, 1);
          pending.complete();
          await tester.pumpAndSettle();
          expect(find.text('Поездка завершена'), findsOneWidget);
          await tester.drag(find.byKey(_trackKey), const Offset(250, 0));
          await tester.pumpAndSettle();
          expect(stops, 1);
          expect(tester.takeException(), isNull);
        });
      }

      testWidgets('cancel above threshold snaps back without stopping', (
        tester,
      ) async {
        var stops = 0;
        await _pumpRail(
          tester,
          screenWidth: screenWidth,
          onStop: () async {
            stops++;
          },
        );
        final start = _thumbLeft(tester);
        final gesture = await _dragTo(tester, 0.9);
        await gesture.cancel();
        await tester.pump();
        expect(_thumbLeft(tester), greaterThan(start));
        await tester.pumpAndSettle();
        expect(_thumbLeft(tester), closeTo(start, 0.01));
        expect(stops, 0);
        expect(tester.takeException(), isNull);
      });

      testWidgets('failed stop resets and allows a retry', (tester) async {
        var attempts = 0;
        await _pumpRail(
          tester,
          screenWidth: screenWidth,
          onStop: () async {
            attempts++;
            if (attempts == 1) throw StateError('Storage unavailable');
          },
        );
        final start = _thumbLeft(tester);
        var gesture = await _dragTo(tester, 1);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(attempts, 1);
        expect(_thumbLeft(tester), closeTo(start, 0.01));
        expect(find.text('Свайп для завершения'), findsOneWidget);
        expect(tester.takeException(), isNull);

        gesture = await _dragTo(tester, 1);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(attempts, 2);
        expect(find.text('Поездка завершена'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('disabled rail ignores drags', (tester) async {
        var stops = 0;
        await _pumpRail(
          tester,
          screenWidth: screenWidth,
          enabled: false,
          onStop: () async {
            stops++;
          },
        );
        final start = _thumbLeft(tester);
        await tester.drag(find.byKey(_thumbKey), const Offset(500, 0));
        await tester.pumpAndSettle();
        expect(_thumbLeft(tester), start);
        expect(stops, 0);
        expect(tester.takeException(), isNull);
      });
    });
  }
}
