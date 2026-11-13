import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

/// "Start with Windows", as the per-user Run key that Task Manager's Startup
/// tab shows and lets the user switch off.
///
/// The entry launches the host with `--minimized`, so it starts quietly in the
/// tray rather than opening a window at every login.
abstract final class Autostart {
  static const _runKey = r'Software\Microsoft\Windows\CurrentVersion\Run';
  static const _valueName = 'Mousely Host';

  static String get _command => '"${Platform.resolvedExecutable}" --minimized';

  /// Whether the Run entry exists and points at this copy of the host.
  static bool get enabled {
    final current = _read();
    return current != null &&
        current.toLowerCase().contains(
          Platform.resolvedExecutable.toLowerCase(),
        );
  }

  /// Adds or removes the Run entry. Returns false if Windows refused.
  static bool set(bool value) => value ? _write(_command) : _delete();

  static String? _read() => using((arena) {
    final key = arena<Pointer>();
    if (RegOpenKeyEx(
          HKEY_CURRENT_USER,
          PCWSTR(_runKey.toNativeUtf16(allocator: arena)),
          0,
          KEY_QUERY_VALUE,
          key,
        ) !=
        ERROR_SUCCESS) {
      return null;
    }
    try {
      final size = arena<Uint32>()..value = 2048;
      final data = arena<Uint8>(2048);
      final result = RegQueryValueEx(
        HKEY(key.value),
        PCWSTR(_valueName.toNativeUtf16(allocator: arena)),
        nullptr,
        data,
        size,
      );
      if (result != ERROR_SUCCESS) return null;
      return data.cast<Utf16>().toDartString();
    } finally {
      RegCloseKey(HKEY(key.value));
    }
  });

  static bool _write(String command) => using((arena) {
    final key = arena<Pointer>();
    if (RegCreateKeyEx(
          HKEY_CURRENT_USER,
          PCWSTR(_runKey.toNativeUtf16(allocator: arena)),
          null,
          REG_OPTION_NON_VOLATILE,
          KEY_SET_VALUE,
          nullptr,
          key,
          nullptr,
        ) !=
        ERROR_SUCCESS) {
      return false;
    }
    try {
      final data = command.toNativeUtf16(allocator: arena);
      return RegSetValueEx(
            HKEY(key.value),
            PCWSTR(_valueName.toNativeUtf16(allocator: arena)),
            REG_SZ,
            data.cast<Uint8>(),
            (command.length + 1) * 2,
          ) ==
          ERROR_SUCCESS;
    } finally {
      RegCloseKey(HKEY(key.value));
    }
  });

  static bool _delete() => using((arena) {
    final key = arena<Pointer>();
    if (RegOpenKeyEx(
          HKEY_CURRENT_USER,
          PCWSTR(_runKey.toNativeUtf16(allocator: arena)),
          0,
          KEY_SET_VALUE,
          key,
        ) !=
        ERROR_SUCCESS) {
      return true;
    }
    try {
      final result = RegDeleteValue(
        HKEY(key.value),
        PCWSTR(_valueName.toNativeUtf16(allocator: arena)),
      );
      return result == ERROR_SUCCESS || result == ERROR_FILE_NOT_FOUND;
    } finally {
      RegCloseKey(HKEY(key.value));
    }
  });
}
