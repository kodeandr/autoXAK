import 'package:go_router/go_router.dart';
import '../pages/auth_page.dart';
import '../pages/dashboard_page.dart';
import '../pages/permissions_page.dart';
import '../pages/active_trip_page.dart';
import '../pages/trip_summary_page.dart';
import '../pages/garage_page.dart';
import '../pages/history_page.dart';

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
      GoRoute(
        path: '/permissions',
        builder: (context, state) => const PermissionsSheet(),
      ),
      GoRoute(
        path: '/active_trip',
        builder: (context, state) => const ActiveTripHudPage(),
      ),
      GoRoute(
        path: '/trip_summary',
        builder: (context, state) => const TripSummaryPage(),
      ),
      GoRoute(
        path: '/garage',
        builder: (context, state) => const GaragePage(),
      ),
      GoRoute(
        path: '/history',
        builder: (context, state) => const HistoryPage(),
      ),
    ],
    redirect: (context, state) {
      // Could add auth redirect logic here
      return null;
    },
  );
}
