import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../../../env.dart';

/// Create a Dio HTTP client with auth interceptor
class DioClientFactory {
  static Dio create({
    required String baseUrl,
    String? Function()? getAuthToken,
    VoidCallback? onUnauthorized,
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

    // Auth interceptor
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          final token = getAuthToken?.call();
          if (token != null) {
            options.headers['Authorization'] = 'Bearer $token';
          }
          return handler.next(options);
        },
        onError: (error, handler) {
          if (error.response?.statusCode == 401) {
            onUnauthorized?.call();
          }
          return handler.next(error);
        },
      ),
    );

    return dio;
  }
}

/// Create a configured Dio client for autoXAK backend
Dio createAuthenticatedDioClient(String? authToken) {
  return DioClientFactory.create(
    baseUrl: AppEnvironment.backendUrl,
    getAuthToken: () => authToken,
  );
}
