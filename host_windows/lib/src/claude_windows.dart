import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

/// Decides whether a window belongs to Claude, and which kind.
///
/// Claude Desktop is its own program. Claude Code runs inside a terminal and
/// is recognised by the title it gives that terminal: either the word
/// "Claude", or the spinner glyph it prefixes its current task with.
proto.ClaudeKind? classifyClaudeWindow(String exePath, String title) {
  final exe = exePath.split(RegExp(r'[\\/]')).last.toLowerCase();
  final name = title.trim();
  if (name.isEmpty) return null;

  if (exe == 'claude.exe') return proto.ClaudeKind.desktop;

  if (_terminals.contains(exe)) {
    final lower = name.toLowerCase();
    if (lower.contains('claude') ||
        _spinnerGlyphs.any((g) => name.startsWith(g))) {
      return proto.ClaudeKind.code;
    }
  }
  return null;
}

const _terminals = {
  'windowsterminal.exe',
  'cmd.exe',
  'powershell.exe',
  'pwsh.exe',
  'conhost.exe',
  'openconsole.exe',
  'wezterm-gui.exe',
  'alacritty.exe',
  'mintty.exe',
  'code.exe',
  'cursor.exe',
};

const _spinnerGlyphs = ['✳', '✶', '✻', '✽', '✢', '⏺', '✱', '✴'];

/// A Claude window found on screen.
class ClaudeWindow {
  ClaudeWindow(this.handle, this.kind, this.title);

  final int handle;
  final proto.ClaudeKind kind;
  final String title;

  String get id => handle.toString();
}

/// Finds Claude windows and brings one to the front.
///
/// Only ever acts on windows it found itself: a phone can name a window by
/// the id it was given, but never steer an arbitrary handle.
class ClaudeWindowFinder {
  static final _user32 = DynamicLibrary.open('user32.dll');
  static final _kernel32 = DynamicLibrary.open('kernel32.dll');

  static final _enumWindows = _user32
      .lookupFunction<
        Int32 Function(
          Pointer<NativeFunction<Int32 Function(IntPtr, IntPtr)>>,
          IntPtr,
        ),
        int Function(
          Pointer<NativeFunction<Int32 Function(IntPtr, IntPtr)>>,
          int,
        )
      >('EnumWindows');
  static final _isVisible = _user32
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
        'IsWindowVisible',
      );
  static final _getOwner = _user32
      .lookupFunction<IntPtr Function(IntPtr, Uint32), int Function(int, int)>(
        'GetWindow',
      );
  static final _getText = _user32
      .lookupFunction<
        Int32 Function(IntPtr, Pointer<Utf16>, Int32),
        int Function(int, Pointer<Utf16>, int)
      >('GetWindowTextW');
  static final _threadProcess = _user32
      .lookupFunction<
        Uint32 Function(IntPtr, Pointer<Uint32>),
        int Function(int, Pointer<Uint32>)
      >('GetWindowThreadProcessId');
  static final _foreground = _user32
      .lookupFunction<IntPtr Function(), int Function()>('GetForegroundWindow');
  static final _setForeground = _user32
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
        'SetForegroundWindow',
      );
  static final _bringToTop = _user32
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
        'BringWindowToTop',
      );
  static final _showWindow = _user32
      .lookupFunction<Int32 Function(IntPtr, Int32), int Function(int, int)>(
        'ShowWindow',
      );
  static final _isIconic = _user32
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('IsIconic');
  static final _attachInput = _user32
      .lookupFunction<
        Int32 Function(Uint32, Uint32, Int32),
        int Function(int, int, int)
      >('AttachThreadInput');
  static final _currentThread = _kernel32
      .lookupFunction<Uint32 Function(), int Function()>('GetCurrentThreadId');
  static final _openProcess = _kernel32
      .lookupFunction<
        IntPtr Function(Uint32, Int32, Uint32),
        int Function(int, int, int)
      >('OpenProcess');
  static final _imageName = _kernel32
      .lookupFunction<
        Int32 Function(IntPtr, Uint32, Pointer<Utf16>, Pointer<Uint32>),
        int Function(int, int, Pointer<Utf16>, Pointer<Uint32>)
      >('QueryFullProcessImageNameW');
  static final _closeHandle = _kernel32
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');

  static const _gwOwner = 4;
  static const _swRestore = 9;
  static const _processQueryLimited = 0x1000;

  /// The window last acted on, used when the phone does not name one.
  int? _lastUsed;

  /// Every visible top-level Claude window, the one in front first.
  List<ClaudeWindow> find() {
    final found = <ClaudeWindow>[];
    final front = _foreground();

    final callback =
        NativeCallable<Int32 Function(IntPtr, IntPtr)>.isolateLocal((
          int hwnd,
          int _,
        ) {
          if (_isVisible(hwnd) == 0 || _getOwner(hwnd, _gwOwner) != 0) return 1;
          final title = _title(hwnd);
          if (title.isEmpty) return 1;
          final kind = classifyClaudeWindow(_exePath(hwnd), title);
          if (kind != null) found.add(ClaudeWindow(hwnd, kind, title));
          return 1;
        }, exceptionalReturn: 1);
    try {
      _enumWindows(callback.nativeFunction, 0);
    } finally {
      callback.close();
    }

    found.sort((a, b) {
      if (a.handle == front) return -1;
      if (b.handle == front) return 1;
      if (a.handle == _lastUsed) return -1;
      if (b.handle == _lastUsed) return 1;
      return 0;
    });
    return found;
  }

  int get foreground => _foreground();

  /// The window [id] names, if it is still a Claude window; otherwise the
  /// one used last, the one in front, or the first found.
  ClaudeWindow? resolve(String? id) {
    final windows = find();
    if (windows.isEmpty) return null;
    if (id != null) {
      return windows.where((w) => w.id == id).firstOrNull;
    }
    return windows.where((w) => w.handle == _lastUsed).firstOrNull ??
        windows.first;
  }

  /// Brings [window] to the front so keystrokes land in it.
  ///
  /// Windows only lets the foreground process hand over focus, so this joins
  /// the foreground thread's input queue for the moment it takes.
  bool focus(ClaudeWindow window) {
    _lastUsed = window.handle;
    final hwnd = window.handle;
    if (_isIconic(hwnd) != 0) _showWindow(hwnd, _swRestore);
    final front = _foreground();
    if (front == hwnd) return true;

    final ours = _currentThread();
    final theirs = front == 0 ? 0 : _threadProcess(front, nullptr);
    final attached = theirs != 0 && theirs != ours
        ? _attachInput(ours, theirs, 1) != 0
        : false;
    try {
      _bringToTop(hwnd);
      _setForeground(hwnd);
    } finally {
      if (attached) _attachInput(ours, theirs, 0);
    }
    return _foreground() == hwnd;
  }

  static String _title(int hwnd) => using((arena) {
    final buffer = arena<Uint16>(512).cast<Utf16>();
    final length = _getText(hwnd, buffer, 512);
    return length <= 0 ? '' : buffer.toDartString(length: length);
  });

  static String _exePath(int hwnd) => using((arena) {
    final pid = arena<Uint32>();
    _threadProcess(hwnd, pid);
    final process = _openProcess(_processQueryLimited, 0, pid.value);
    if (process == 0) return '';
    try {
      final size = arena<Uint32>()..value = 1024;
      final buffer = arena<Uint16>(1024).cast<Utf16>();
      if (_imageName(process, 0, buffer, size) == 0) return '';
      return buffer.toDartString(length: size.value);
    } finally {
      _closeHandle(process);
    }
  });
}
