/// Build-time configuration. Override with --dart-define, e.g.
/// flutter run --dart-define=API_URL=http://192.168.1.20:3000
class AppConfig {
  /// 10.0.2.2 is the host machine from the Android emulator.
  static const apiUrl = String.fromEnvironment('API_URL', defaultValue: 'http://10.0.2.2:3000');
}
