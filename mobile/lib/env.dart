/// Compile-time configuration for dev/prod environments
class AppEnvironment {
  static const String flavor = String.fromEnvironment('FLAVOR', defaultValue: 'dev');

  static String get backendUrl {
    if (flavor == 'prod') {
      return 'https://autoxak.ru';
    }
    return 'http://localhost:8000';
  }

  static const bool enableDemoSimulator = flavor == 'dev';
}
