import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'env.dart';
import 'presentation/widgets/theme.dart';
import 'presentation/routes/app_router.dart';
import 'providers/auth_provider.dart';

void main() {
  final container = ProviderContainer();
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const AutoXAKApp(),
    ),
  );
}

class AutoXAKApp extends StatefulWidget {
  const AutoXAKApp({super.key});

  @override
  State<AutoXAKApp> createState() => _AutoXAKAppState();
}

class _AutoXAKAppState extends State<AutoXAKApp> {
  late final ProviderContainer _container;
  late final GoRouter _router;

  @override
  void initState() {
    super.initState();
    // The router reads the session from the shared container, so the guard
    // sees login/logout without rebuilding the router itself.
    _container = ProviderScope.containerOf(context, listen: false);
    _router = createAppRouter(
      readAuthState: () => _container.read(authProvider),
    );
  }

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'autoXAK — ${AppEnvironment.flavor}',
      theme: AppTheme.buildTheme(),
      routerConfig: _router,
      debugShowCheckedModeBanner: false,
    );
  }
}
