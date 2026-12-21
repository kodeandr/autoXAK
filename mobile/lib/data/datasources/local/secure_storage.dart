import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Secure storage for the complete session and any pending local migration.
class SecureStorage {
  static const String _keyBundle = 'autoxak_session_bundle_v1';
  static const String _keyToken = 'autoxak_jwt_token';
  static const String _keyUserId = 'autoxak_user_id';
  static const String _keyIsGuest = 'autoxak_is_guest';
  static const String _keyName = 'autoxak_user_name';
  static const String _keyCarId = 'autoxak_car_id';
  static const List<String> _legacyKeys = [
    _keyToken,
    _keyUserId,
    _keyIsGuest,
    _keyName,
    _keyCarId,
  ];

  final FlutterSecureStorage _storage;

  SecureStorage({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.first_unlock_this_device,
            ),
          );

  Future<Map<String, dynamic>?> readBundle() async {
    final value = await _storage.read(key: _keyBundle);
    if (value != null) {
      try {
        final decoded = jsonDecode(value);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } on FormatException {
        return null;
      }
      return null;
    }

    final token = await _storage.read(key: _keyToken);
    final userId = await _storage.read(key: _keyUserId);
    if (token == null || userId == null) return null;
    final guest =
        (await _storage.read(key: _keyIsGuest))?.toLowerCase() == 'true';
    final session = <String, dynamic>{
      'token': token,
      'user_id': userId,
      'is_guest': guest,
      'name': await _storage.read(key: _keyName) ?? (guest ? 'Гость' : userId),
      'car_id': await _storage.read(key: _keyCarId) ?? 'haval_jolion_15t_4wd',
    };
    if (!jwtSubjectMatches(token, userId)) {
      return null;
    }
    await writeBundle(session: session);
    await _deleteLegacyKeys();
    return {'session': session, 'pending_migration': null};
  }

  Future<void> writeBundle({
    required Map<String, dynamic> session,
    Map<String, dynamic>? pendingMigration,
  }) async {
    await _storage.write(
      key: _keyBundle,
      value: jsonEncode({
        'session': session,
        'pending_migration': pendingMigration,
      }),
    );
  }

  Future<String?> getToken() async {
    final bundle = await readBundle();
    if (bundle == null || bundle['pending_migration'] != null) return null;
    final session = bundle['session'];
    if (session is! Map) return null;
    final token = session['token'];
    final userId = session['user_id'];
    if (token is! String ||
        userId is! String ||
        !jwtSubjectMatches(token, userId)) {
      return null;
    }
    return token;
  }

  Future<void> clear() => _storage.deleteAll();

  Future<void> _deleteLegacyKeys() async {
    for (final key in _legacyKeys) {
      await _storage.delete(key: key);
    }
  }

  /// Check the owner claim only; server-side signature validation is separate.
  static bool jwtSubjectMatches(String token, String userId) {
    final parts = token.split('.');
    if (parts.length != 3 ||
        userId.isEmpty ||
        parts.any((part) => part.isEmpty)) {
      return false;
    }
    try {
      final header = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[0]))),
      );
      if (header is! Map ||
          base64Url.decode(base64Url.normalize(parts[2])).isEmpty) {
        return false;
      }
      final payload = utf8.decode(
        base64Url.decode(base64Url.normalize(parts[1])),
      );
      final decoded = jsonDecode(payload);
      return decoded is Map &&
          decoded['sub'] is String &&
          decoded['sub'] == userId;
    } on FormatException {
      return false;
    }
  }
}
