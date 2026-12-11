import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the app gets its data from.
enum AppMode {
  /// The real BlockBet backend (`AppConfig.apiBaseUrl`).
  live('Live server'),

  /// Everything runs on this phone: mock accounts, wallets and bets kept in local storage.
  sandbox('Sandbox');

  const AppMode(this.label);
  final String label;
}

/// Holds the current [AppMode] and remembers it across app restarts.
///
/// Switching is only offered on the login screen (hidden: long-press the logo for 3 s), so no session
/// of the other mode is ever open when the mode changes.
class AppModeController extends ValueNotifier<AppMode> {
  AppModeController(this._storage) : super(AppMode.live);

  final FlutterSecureStorage _storage;

  static const _key = 'app_mode';

  bool get isSandbox => value == AppMode.sandbox;

  /// Reads the saved mode; any storage problem falls back to the live server.
  Future<void> load() async {
    try {
      final saved = await _storage.read(key: _key);
      value = saved == AppMode.sandbox.name ? AppMode.sandbox : AppMode.live;
    } catch (_) {
      value = AppMode.live;
    }
  }

  Future<void> switchTo(AppMode mode) async {
    try {
      await _storage.write(key: _key, value: mode.name);
    } catch (_) {
      // Not saved: the choice still applies until the app is closed.
    }
    value = mode;
  }
}
