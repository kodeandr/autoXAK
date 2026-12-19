import 'package:dio/dio.dart';

/// A auth failure carrying what the UI needs to render an honest message:
/// the HTTP status, a Russian user-facing message and — for `429` — the exact
/// number of seconds the backend asked us to wait.
class AuthException implements Exception {
  /// HTTP status, or `null` for transport failures (no connection, timeout).
  final int? statusCode;

  /// Russian, user-facing.
  final String message;

  /// Exact value of the `Retry-After` header in seconds. Only set for `429`.
  final int? retryAfterSeconds;

  const AuthException({
    required this.message,
    this.statusCode,
    this.retryAfterSeconds,
  });

  /// `true` when the request never reached the backend (offline, timeout).
  bool get isNetworkError => statusCode == null;

  bool get isRateLimited => statusCode == 429;

  bool get isUnauthorized => statusCode == 401;

  /// Map a Dio failure to a typed auth error.
  factory AuthException.fromDio(DioException error) {
    final status = error.response?.statusCode;
    final detail = _extractDetail(error.response?.data);
    final retryAfter = status == 429 ? _parseRetryAfter(error.response) : null;

    return AuthException(
      statusCode: status,
      retryAfterSeconds: retryAfter,
      message: detail ?? _defaultMessage(status),
    );
  }

  static String? _extractDetail(dynamic data) {
    if (data is Map) {
      final detail = data['detail'] ?? data['message'];
      if (detail is String && detail.trim().isNotEmpty) return detail.trim();
    }
    return null;
  }

  /// `Retry-After` is either delta-seconds (`"17"`) or an HTTP date.
  /// Returns `null` for anything unparsable rather than inventing a value.
  static int? _parseRetryAfter(Response<dynamic>? response) {
    final raw = response?.headers.value('Retry-After')?.trim();
    if (raw == null || raw.isEmpty) return null;

    final seconds = int.tryParse(raw);
    if (seconds != null) return seconds < 0 ? 0 : seconds;

    final date = DateTime.tryParse(raw);
    if (date != null) {
      final delta = date.difference(DateTime.now().toUtc()).inSeconds;
      return delta < 0 ? 0 : delta;
    }
    return null;
  }

  static String _defaultMessage(int? status) {
    switch (status) {
      case 401:
        return 'Неверный логин или пароль';
      case 403:
        return 'Сессия гостя недействительна. Войдите ещё раз';
      case 409:
        return 'Этот логин уже занят';
      case 422:
        return 'Проверьте формат логина и пароля';
      case 429:
        return 'Слишком много попыток. Попробуйте позже';
      case 503:
        return 'Сервис входа временно недоступен';
      default:
        if (status != null && status >= 500) {
          return 'Сервер временно недоступен. Повторите позже';
        }
        return 'Не удалось выполнить вход';
    }
  }

  @override
  String toString() => 'AuthException($statusCode): $message';
}
