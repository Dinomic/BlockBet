class AppConfig {
  AppConfig._();

  /// The permanent address of the API on AWS (API Gateway, it does not change when the system is
  /// brought down and up). Override it for another backend, e.g. the local one from the Android emulator:
  ///   flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8080
  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://axt2kxvv22.execute-api.ap-southeast-1.amazonaws.com',
  );
}
