import 'package:flutter/services.dart';

import 'net_interfaces.dart';

/// Dart side of the native runner's "mousely/shell" channel: the tray icon,
/// the panic hotkey, close-to-tray, and network categories.
///
/// Every call tolerates the native half being absent, so the same code runs
/// under `flutter test`, where there is no runner.
class NativeShell {
  NativeShell() {
    _channel.setMethodCallHandler(_onCall);
  }

  static const _channel = MethodChannel('mousely/shell');

  /// Tray "Open", or a click on the icon or on a notification.
  void Function()? onOpen;

  /// Tray "Pause" / "Resume".
  void Function(bool paused)? onPauseChanged;

  /// Tray "Disconnect phones".
  void Function()? onDisconnect;

  /// Tray "Quit".
  void Function()? onQuit;

  /// Ctrl+Alt+Shift+M, from anywhere.
  void Function()? onPanic;

  Future<void> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'trayOpen':
        onOpen?.call();
      case 'trayPause':
        onPauseChanged?.call(true);
      case 'trayResume':
        onPauseChanged?.call(false);
      case 'trayDisconnect':
        onDisconnect?.call();
      case 'trayQuit':
        onQuit?.call();
      case 'panic':
        onPanic?.call();
    }
  }

  Future<T?> _call<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<void> setTray({required String tooltip, required bool paused}) =>
      _call<void>('setTray', {'tooltip': tooltip, 'paused': paused});

  Future<void> notify(String title, String body) =>
      _call<void>('notify', {'title': title, 'body': body});

  Future<void> setCloseToTray(bool enabled) =>
      _call<void>('setCloseToTray', {'enabled': enabled});

  Future<void> show() => _call<void>('show');

  Future<void> hide() => _call<void>('hide');

  Future<void> quit() => _call<void>('quit');

  /// False if another program already owns Ctrl+Alt+Shift+M.
  Future<bool> hotkeyAvailable() async =>
      await _call<bool>('hotkeyAvailable') ?? false;

  /// How Windows classifies the network behind each local IPv4 address.
  Future<Map<String, ({NetworkCategory category, String? networkName})>>
      networkCategories() async {
    final raw = await _call<List<Object?>>('networkCategories') ?? const [];
    return {
      for (final entry in raw)
        if (entry is Map && entry['address'] is String)
          entry['address'] as String: (
            category: switch (entry['category']) {
              'private' => NetworkCategory.private,
              'domain' => NetworkCategory.domain,
              'public' => NetworkCategory.public,
              _ => NetworkCategory.unknown,
            },
            networkName: (entry['network'] as String?)?.isEmpty ?? true
                ? null
                : entry['network'] as String,
          ),
    };
  }
}
