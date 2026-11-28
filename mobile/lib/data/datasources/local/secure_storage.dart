import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Secure storage for JWT token
class SecureStorage {
  static const String _keyToken = 'autoxak_jwt_token';
  static const String _keyUserId = 'autoxak_user_id';
  static const String _keyIsGuest = 'autoxak_is_guest';

  final FlutterSecureStorage _storage;

  SecureStorage({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  Future<void> saveToken(String token) async {
    await _storage.write(key: _keyToken, value: token);
  }

  Future<String?> getToken() async {
    return _storage.read(key: _keyToken);
  }

  Future<void> saveUserId(String userId) async {
    await _storage.write(key: _keyUserId, value: userId);
  }

  Future<String?> getUserId() async {
    return _storage.read(key: _keyUserId);
  }

  Future<void> saveIsGuest(bool isGuest) async {
    await _storage.write(key: _keyIsGuest, value: isGuest.toString());
  }

  Future<bool> getIsGuest() async {
    final value = await _storage.read(key: _keyIsGuest);
    return value?.toLowerCase() == 'true';
  }

  /// Clear all stored credentials
  Future<void> clear() async {
    await _storage.deleteAll();
  }
}
