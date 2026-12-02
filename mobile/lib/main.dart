import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'env.dart';
import 'presentation/widgets/theme.dart';
import 'presentation/routes/app_router.dart';

void main() {
  runApp(
    const ProviderScope(child: AutoXAKApp()),
  );
}

class AutoXAKApp extends StatelessWidget {
  const AutoXAKApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'autoXAK — ${AppEnvironment.flavor}',
      theme: AppTheme.buildTheme(),
      routerConfig: createAppRouter(),
      debugShowCheckedModeBanner: false,
    );
  }
}
