import 'dart:async';

import 'package:dio/dio.dart';

/// Loads the active Bearer token right before every request.
typedef AuthTokenLoader = Future<String?> Function();

/// Invoked when a protected endpoint answers `401`.
typedef UnauthorizedHandler = FutureOr<void> Function(
  int? statusCode,
  String? failedToken,
);

/// Create a Dio HTTP client with a session-aware auth interceptor.
///
/// The token is *not* captured at construction time: [loadAuthToken] is called
/// for each request, so a login/logout is picked up without rebuilding the Dio
/// instance (which would recreate every API client that depends on it).
class DioClientFactory {
  /// Endpoints that must never receive a stale stored token. `login` and
  /// `register` still pass a guest token explicitly via `Options.headers`
  /// when merging a guest session — that explicit header always wins.
  static const List<String> publicPaths = [
    '/api/v1/auth/guest',
    '/api/v1/auth/login',
    '/api/v1/auth/register',
    '/api/v1/auth/yandex',
  ];

  static bool isPublicPath(String path) {
    for (final publicPath in publicPaths) {
      if (path == publicPath || path.startsWith('$publicPath/')) return true;
    }
    return false;
  }

  /// A sync client is tied to one immutable credential and cancellation scope.
  static Dio createForSync({
    required String baseUrl,
    required String token,
    required CancelToken cancelToken,
  }) {
    final dio = create(baseUrl: baseUrl);
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          options.headers['Authorization'] = 'Bearer $token';
          options.cancelToken = cancelToken;
          handler.next(options);
        },
      ),
    );
    return dio;
  }

  static Dio create({
    required String baseUrl,
    AuthTokenLoader? loadAuthToken,
    UnauthorizedHandler? onUnauthorized,
  }) {
    final dio = Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(seconds: 30),
        sendTimeout: const Duration(seconds: 30),
        contentType: Headers.jsonContentType,
        headers: {'Accept': 'application/json'},
      ),
    );

    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          final path = options.uri.path;
          final hasExplicitAuth = options.headers.containsKey('Authorization');
          if (!hasExplicitAuth &&
              !isPublicPath(path) &&
              loadAuthToken != null) {
            final token = await loadAuthToken();
            if (token != null && token.isNotEmpty) {
              options.headers['Authorization'] = 'Bearer $token';
            }
          }
          final authorization = options.headers['Authorization'];
          if (authorization is String && authorization.startsWith('Bearer ')) {
            options.extra['_authToken'] = authorization.substring(7);
          }
          return handler.next(options);
        },
        onError: (error, handler) async {
          final status = error.response?.statusCode;
          // A 401 from /login means "wrong password", not "session expired".
          if (status == 401 &&
              onUnauthorized != null &&
              !isPublicPath(error.requestOptions.uri.path)) {
            await onUnauthorized(
              status,
              error.requestOptions.extra['_authToken'] as String?,
            );
          }
          return handler.next(error);
        },
      ),
    );

    return dio;
  }
}
