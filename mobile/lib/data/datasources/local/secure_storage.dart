import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Secure storage for JWT token and the owner profile needed for offline startup.
class SecureStorage {
  static const String _keyToken = 'autoxak_jwt_token';
  static const String _keyUserId = 'autoxak_user_id';
  static const String _keyIsGuest = 'autoxak_is_guest';
  static const String _keyName = 'autoxak_user_name';
  static const String _keyCarId = 'autoxak_car_id';

  final FlutterSecureStorage _storage;

  SecureStorage({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.first_unlock_this_device,
            ),
          );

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

  /// Owner display name from the last successful `/auth/me` (offline restore).
  Future<void> saveName(String name) async {
    await _storage.write(key: _keyName, value: name);
  }

  Future<String?> getName() async {
    return _storage.read(key: _keyName);
  }

  /// Vehicle id from the last successful `/auth/me` (offline restore).
  Future<void> saveCarId(String carId) async {
    await _storage.write(key: _keyCarId, value: carId);
  }

  Future<String?> getCarId() async {
    return _storage.read(key: _keyCarId);
  }

  /// Clear all stored credentials
  Future<void> clear() async {
    await _storage.deleteAll();
  }
}
