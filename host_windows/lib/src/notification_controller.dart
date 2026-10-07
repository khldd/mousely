import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

/// Silences Windows toast notifications for the duration of a talk.
///
/// Windows has never exposed a public API for Focus Assist, and the private
/// one it does use is undocumented and has changed shape across releases.
/// Toggling the per-user notification switches in the registry achieves the
/// same visible result — no toasts appear over your slides — using documented
/// values, and it is what the Settings app itself writes.
///
/// The original values are captured on the first change and put back by
/// [restore], which the host calls on shutdown. Turning notifications off from
/// your phone and then closing the host will never leave them off for good.
class NotificationController {
  /// `Settings > System > Notifications > Notifications from apps and other
  /// senders`.
  static const _pushPath =
      r'Software\Microsoft\Windows\CurrentVersion\PushNotifications';
  static const _pushValue = 'ToastEnabled';

  /// The global toast switch the notification centre consults.
  static const _settingsPath =
      r'Software\Microsoft\Windows\CurrentVersion\Notifications\Settings';
  static const _settingsValue = 'NOC_GLOBAL_SETTING_TOASTS_ENABLED';

  int? _originalPush;
  int? _originalSettings;
  bool _silenced = false;

  bool get silenced => _silenced;

  /// Turns toast notifications off or back on. Returns whether at least one of
  /// the two switches was written successfully.
  bool setSilenced(bool value) {
    // Capture the pre-Mousely state exactly once, so repeated toggling can
    // still be undone to whatever the user originally had.
    _originalPush ??= _readDword(_pushPath, _pushValue) ?? 1;
    _originalSettings ??= _readDword(_settingsPath, _settingsValue) ?? 1;

    final target = value ? 0 : 1;
    final a = _writeDword(_pushPath, _pushValue, target);
    final b = _writeDword(_settingsPath, _settingsValue, target);

    if (a || b) {
      _silenced = value;
      return true;
    }
    return false;
  }

  /// Puts the notification switches back exactly as they were found.
  void restore() {
    if (_originalPush != null) {
      _writeDword(_pushPath, _pushValue, _originalPush!);
    }
    if (_originalSettings != null) {
      _writeDword(_settingsPath, _settingsValue, _originalSettings!);
    }
    _silenced = false;
  }

  static int? _readDword(String path, String name) => using((arena) {
        final key = arena<Pointer>();
        final opened = RegOpenKeyEx(
          HKEY_CURRENT_USER,
          PCWSTR(path.toNativeUtf16(allocator: arena)),
          0,
          KEY_QUERY_VALUE,
          key,
        );
        if (opened != ERROR_SUCCESS) return null;

        final data = arena<Uint32>();
        final size = arena<Uint32>()..value = sizeOf<Uint32>();
        final queried = RegQueryValueEx(
          HKEY(key.value),
          PCWSTR(name.toNativeUtf16(allocator: arena)),
          nullptr,
          data.cast<Uint8>(),
          size,
        );
        RegCloseKey(HKEY(key.value));

        return queried == ERROR_SUCCESS ? data.value : null;
      });

  static bool _writeDword(String path, String name, int value) =>
      using((arena) {
        final key = arena<Pointer>();
        // The Notifications\Settings subkey does not exist on a fresh profile,
        // so create rather than open.
        final created = RegCreateKeyEx(
          HKEY_CURRENT_USER,
          PCWSTR(path.toNativeUtf16(allocator: arena)),
          null,
          REG_OPTION_NON_VOLATILE,
          KEY_SET_VALUE,
          nullptr,
          key,
          nullptr,
        );
        if (created != ERROR_SUCCESS) return false;

        final data = arena<Uint32>()..value = value;
        final written = RegSetValueEx(
          HKEY(key.value),
          PCWSTR(name.toNativeUtf16(allocator: arena)),
          REG_DWORD,
          data.cast<Uint8>(),
          sizeOf<Uint32>(),
        );
        RegCloseKey(HKEY(key.value));

        return written == ERROR_SUCCESS;
      });
}
