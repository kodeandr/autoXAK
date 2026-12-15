import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../domain/models/auth_session.dart';
import '../pages/auth_page.dart';
import '../pages/dashboard_page.dart';
import '../pages/permissions_page.dart';
import '../pages/active_trip_page.dart';
import '../pages/trip_summary_page.dart';
import '../pages/garage_page.dart';
import '../pages/history_page.dart';

/// Routes that require an authenticated owner (guest counts as authenticated).
const Set<String> _protectedRoutes = {
  '/',
  '/active_trip',
  '/garage',
  '/history',
  '/trip_summary',
};

/// Reads the current auth state for the route guard.
typedef AuthStateReader = AsyncValue<AuthSession?> Function();

/// Main app routing via go_router.
///
/// [readAuthState] is pulled on every redirect so the guard sees the live
/// session; when omitted (tests, previews) the guard is inert.
GoRouter createAppRouter({AuthStateReader? readAuthState}) {
  return GoRouter(
    routes: [
      GoRoute(path: '/', builder: (context, state) => const DashboardPage()),
      GoRoute(path: '/auth', builder: (context, state) => const AuthPage()),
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
        builder: (context, state) =>
            TripSummaryPage(sessionId: state.extra as String?),
      ),
      GoRoute(path: '/garage', builder: (context, state) => const GaragePage()),
      GoRoute(
        path: '/history',
        builder: (context, state) => const HistoryPage(),
      ),
    ],
    redirect: (context, state) => resolveRouteRedirect(
      location: state.matchedLocation,
      authState: readAuthState?.call(),
    ),
  );
}

/// Route guard decision, extracted so it can be tested without a widget tree.
///
/// While the session is still restoring we stay put: bouncing to `/auth` on a
/// cold start would flash the login screen before the stored session loads.
String? resolveRouteRedirect({
  required String location,
  required AsyncValue<AuthSession?>? authState,
}) {
  if (authState == null) return null; // No session source wired up.
  if (authState.isLoading && !authState.hasValue) return null;

  final isAuthenticated = authState.asData?.value != null;
  final isProtected = _protectedRoutes.contains(location);
  final isAuthRoute = location == '/auth';

  if (!isAuthenticated && isProtected) return '/auth';
  if (isAuthenticated && isAuthRoute) return '/';
  return null;
}
