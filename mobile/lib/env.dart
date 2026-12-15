/// Compile-time configuration for dev/prod environments
class AppEnvironment {
  static const String flavor = String.fromEnvironment('FLAVOR', defaultValue: 'dev');

  /// Dev backend host — override with `--dart-define=API_HOST=http://192.168.0.10:8000`
  /// to test against a backend on the LAN from a physical device.
  static const String _apiHost =
      String.fromEnvironment('API_HOST', defaultValue: 'http://localhost:8000');

  static String get backendUrl {
    if (flavor == 'prod') {
      return 'https://autoxak.ru';
    }
    return _apiHost;
  }

  static const bool enableDemoSimulator = flavor == 'dev';
}
