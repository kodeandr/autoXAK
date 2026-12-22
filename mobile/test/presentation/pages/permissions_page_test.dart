import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/domain/models/auth_session.dart';
import 'package:mobile/infrastructure/native/sensor_bridge.dart';
import 'package:mobile/presentation/pages/permissions_page.dart';
import 'package:mobile/presentation/widgets/theme.dart';
import 'package:mobile/providers/auth_provider.dart';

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

/// The `permission_handler` plugin channel: every permission denied.
///
/// Denied is deliberate — with everything granted the page auto-starts a trip
/// and leaves through GoRouter, which is not what this layout test is about.
void _denyEverything() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (call) async {
          switch (call.method) {
            case 'checkPermissionStatus':
              return 0; // PermissionStatus.denied
            case 'checkServiceStatus':
              return 1;
            default:
              return null;
          }
        },
      );
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(SensorBridge.methodChannel, (call) async {
        switch (call.method) {
          case 'getAndroidSdkVersion':
            return 34;
          case 'isIgnoringBatteryOptimizations':
            return false;
          default:
            return null;
        }
      });
}

void main() {
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SensorBridge.methodChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter.baseflow.com/permissions/methods'),
          null,
        );
  });

  testWidgets('the last card clears the Android system bar', (tester) async {
    // 79QK6HIN9DAIT4US reports a 48dp gesture/navigation inset. The old list
    // used a flat `EdgeInsets.all(16)`, so the bottom card sat under ◁ ◯ ▢.
    const bottomInset = 48.0;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    _denyEverything();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [authProvider.overrideWith(_FakeAuthNotifier.new)],
        child: MaterialApp(
          theme: AppTheme.buildTheme(),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              viewPadding: EdgeInsets.only(top: 24, bottom: bottomInset),
              padding: EdgeInsets.only(top: 24, bottom: bottomInset),
            ),
            child: const PermissionsSheet(),
          ),
        ),
      ),
    );
    // The page auto-starts a trip once everything is granted; that path needs
    // a live recorder, so settle only the first frame's work.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final cta = find.text('Перейти к поездке');
    await tester.scrollUntilVisible(
      cta,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    final ctaRect = tester.getRect(cta);
    expect(
      ctaRect.bottom,
      lessThanOrEqualTo(844 - bottomInset),
      reason: 'the CTA must end above the system bar, not under it',
    );
  });
}
