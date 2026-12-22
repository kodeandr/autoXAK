import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'env.dart';
import 'data/services/offline_sync_engine.dart';
import 'presentation/widgets/theme.dart';
import 'presentation/routes/app_router.dart';
import 'providers/auth_provider.dart';
import 'providers/sync_provider.dart';
import 'providers/recording_provider.dart';
import 'domain/models/auth_session.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // The Android system bars must match the #121417 page, not the platform
  // default. A light navigation bar shows up as a bright white strip under
  // the app; edge-to-edge is off so the contrast scrim cannot reintroduce it.
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: AppTheme.colorBgRoot,
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarContrastEnforced: false,
    ),
  );
  SystemChrome.setEnabledSystemUIMode(
    SystemUiMode.edgeToEdge,
    overlays: SystemUiOverlay.values,
  );

  final container = ProviderContainer();
  runApp(
    UncontrolledProviderScope(container: container, child: const AutoXAKApp()),
  );
}

/// `--dart-define=SUMMARY_PREVIEW_SESSION=<session_id>` opens the trip summary
/// for a stored session on launch, once.
///
/// Verification builds use this to capture the summary screen on a real phone
/// without recording a live trip first. It is a compile-time constant that is
/// empty in every normal build, so production never sees it.
const String kSummaryPreviewSession = String.fromEnvironment(
  'SUMMARY_PREVIEW_SESSION',
);

class AutoXAKApp extends StatefulWidget {
  const AutoXAKApp({super.key});

  @override
  State<AutoXAKApp> createState() => _AutoXAKAppState();
}

class _RouterRefresh extends ChangeNotifier {
  void refresh() => notifyListeners();
}

class _AutoXAKAppState extends State<AutoXAKApp> {
  late final ProviderContainer _container;
  late final GoRouter _router;
  final _refresh = _RouterRefresh();
  late final ProviderSubscription<AsyncValue<AuthSession?>> _authSubscription;
  late final ProviderSubscription<bool> _reauthSubscription;
  late final ProviderSubscription<bool> _recordingSubscription;
  late final ProviderSubscription<AsyncValue<OfflineSyncEngine?>>
  _engineSubscription;
  StreamSubscription<String?>? _syncChanges;

  @override
  void initState() {
    super.initState();
    // The router reads the session from the shared container, so the guard
    // sees login/logout without rebuilding the router itself.
    _container = ProviderScope.containerOf(context, listen: false);
    _authSubscription = _container.listen(
      authProvider,
      (_, _) => _refresh.refresh(),
    );
    _reauthSubscription = _container.listen(
      reauthRequiredProvider,
      (_, _) => _refresh.refresh(),
    );
    _recordingSubscription = _container.listen(
      recordingSessionProvider.select((state) => state.isRecording),
      (_, _) => _refresh.refresh(),
    );
    // App-wide: a background drain (connectivity regained, retry timer) must
    // refresh the screens even when the user never opened a trip page.
    _engineSubscription = _container.listen(
      offlineSyncEngineProvider,
      (_, next) => _bindSyncChanges(next.value),
      fireImmediately: true,
    );
    _router = createAppRouter(
      readAuthState: () => _container.read(authProvider),
      readReauthRequired: () => _container.read(reauthRequiredProvider),
      readIsRecording: () =>
          _container.read(recordingSessionProvider).isRecording,
      refreshListenable: _refresh,
      // Empty in every normal build; only a verification APK sets it, and it
      // is consumed once so a relaunch behaves like a normal start.
      initialLocation: _previewLocation,
      initialExtra: _previewLocation == null ? null : kSummaryPreviewSession,
    );
  }

  /// The one-shot verification deep-link, resolved synchronously from a marker
  /// file so `initState` can use it.
  String? get _previewLocation {
    if (kSummaryPreviewSession.isEmpty) return null;
    try {
      final dir = Directory.systemTemp;
      final marker = File('${dir.path}/autoxak_preview_used');
      if (marker.existsSync()) return null;
      marker.writeAsStringSync('1');
      return '/trip_summary';
    } catch (_) {
      return null;
    }
  }

  /// Follow the owner-scoped engine: a login / logout swaps it, and each new
  /// instance gets exactly one listener on its `changes` stream.
  void _bindSyncChanges(OfflineSyncEngine? engine) {
    _syncChanges?.cancel();
    _syncChanges = engine?.changes.listen((sessionId) {
      refreshAfterSyncChange(_container, sessionId);
    });
  }

  @override
  void dispose() {
    _router.dispose();
    _authSubscription.close();
    _reauthSubscription.close();
    _recordingSubscription.close();
    _engineSubscription.close();
    _syncChanges?.cancel();
    _refresh.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Consumer(
      builder: (context, ref, _) {
        ref.watch(offlineSyncEngineProvider);
        return MaterialApp.router(
          title: 'autoXAK — ${AppEnvironment.flavor}',
          theme: AppTheme.buildTheme(),
          routerConfig: _router,
          debugShowCheckedModeBanner: false,
        );
      },
    );
  }
}
