import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the app gets its data from.
enum AppMode {
  /// The real BlockBet backend (`AppConfig.apiBaseUrl`).
  live('Live server'),

  /// A backend running on the developer's computer (the URL is chosen on the mode screen).
  local('Local server'),

  /// Everything runs on this phone: mock accounts, wallets and bets kept in local storage.
  sandbox('Sandbox');

  const AppMode(this.label);
  final String label;
}

/// Holds the current [AppMode] (and the local server URL) and remembers them across app restarts.
///
/// Switching is only offered on the login screen (hidden: long-press the logo for 3 s), so no session
/// of the other mode is ever open when the mode changes.
class AppModeController extends ValueNotifier<AppMode> {
  AppModeController(this._storage) : super(AppMode.live);

  final FlutterSecureStorage _storage;

  static const _modeKey = 'app_mode';
  static const _localUrlKey = 'local_api_url';

  /// The host machine as seen from the Android emulator, with the backend's default port.
  static const defaultLocalUrl = 'http://10.0.2.2:8080';

  String _localUrl = defaultLocalUrl;

  bool get isSandbox => value == AppMode.sandbox;

  /// Address used while in [AppMode.local]: no trailing slash.
  String get localUrl => _localUrl;

  /// Reads the saved mode; any storage problem falls back to the live server.
  Future<void> load() async {
    try {
      final saved = await _storage.read(key: _modeKey);
      value = AppMode.values.where((m) => m.name == saved).firstOrNull ?? AppMode.live;
      final url = await _storage.read(key: _localUrlKey);
      if (url != null && isValidLocalUrl(url)) _localUrl = normalizeUrl(url);
    } catch (_) {
      value = AppMode.live;
    }
  }

  /// Applies [mode]; [localUrl] (when given) replaces the saved local server address.
  Future<void> switchTo(AppMode mode, {String? localUrl}) async {
    if (localUrl != null && isValidLocalUrl(localUrl)) _localUrl = normalizeUrl(localUrl);
    try {
      await _storage.write(key: _modeKey, value: mode.name);
      await _storage.write(key: _localUrlKey, value: _localUrl);
    } catch (_) {
      // Not saved: the choice still applies until the app is closed.
    }
    if (value == mode) {
      notifyListeners(); // same mode, but the local address may have changed
    } else {
      value = mode;
    }
  }

  /// An http(s) address with a host, e.g. `http://192.168.1.10:8080`.
  static bool isValidLocalUrl(String input) {
    final uri = Uri.tryParse(input.trim());
    return uri != null && (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty;
  }

  static String normalizeUrl(String input) => input.trim().replaceAll(RegExp(r'/+$'), '');
}
