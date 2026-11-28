import 'package:go_router/go_router.dart';
import '../pages/auth_page.dart';
import '../pages/dashboard_page.dart';

/// Main app routing via go_router
GoRouter createAppRouter() {
  return GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => const DashboardPage(),
      ),
      GoRoute(
        path: '/auth',
        builder: (context, state) => const AuthPage(),
      ),
    ],
    redirect: (context, state) {
      // Could add auth redirect logic here
      return null;
    },
  );
}
