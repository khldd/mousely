import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

/// Direct Win32 control of this app's own window.
///
/// Flutter has plugins that do this, but every Flutter plugin makes the build
/// require symlink support, which on Windows means the user must first turn on
/// Developer Mode. Everything needed here is a handful of `user32` calls, and
/// `package:win32` is a plain FFI package rather than a plugin — so doing it
/// directly keeps the host buildable, testable and runnable on a stock Windows
/// install with nothing switched on first.
class WindowControl {
  WindowControl._(this._handle);

  final int _handle;

  /// The window class the Flutter Windows runner registers for its main window.
  static const _flutterWindowClass = 'FLUTTER_RUNNER_WIN32_WINDOW';

  /// Colour treated as fully transparent while the overlay is layered. Pure
  /// black is the least conspicuous choice against a dark overlay: anti-aliased
  /// edges blend towards it, so any fringe is a dark pixel rather than a bright
  /// one.
  static const int transparentKey = 0x000000;

  /// Locates this process's Flutter window. Returns null before the window
  /// exists, so callers should resolve it lazily rather than at startup.
  static WindowControl? find() => using((arena) {
        final result = FindWindow(
          PCWSTR(_flutterWindowClass.toNativeUtf16(allocator: arena)),
          null,
        );
        final address = result.value.address;
        return address == 0 ? null : WindowControl._(address);
      });

  HWND get _hwnd => HWND(Pointer.fromAddress(_handle));

  // -------------------------------------------------------------------------
  // Geometry
  // -------------------------------------------------------------------------

  /// Window bounds in physical screen pixels.
  ({int left, int top, int width, int height}) get bounds => using((arena) {
        final rect = arena<RECT>();
        GetWindowRect(_hwnd, rect);
        return (
          left: rect.ref.left,
          top: rect.ref.top,
          width: rect.ref.right - rect.ref.left,
          height: rect.ref.bottom - rect.ref.top,
        );
      });

  /// Moves and resizes in physical pixels, bypassing any DPI scaling — the
  /// caller already knows the exact device pixels it wants to cover.
  void setBounds({
    required int left,
    required int top,
    required int width,
    required int height,
    bool topMost = false,
  }) {
    SetWindowPos(
      _hwnd,
      HWND(Pointer.fromAddress(topMost ? -1 : -2)), // HWND_TOPMOST / NOTOPMOST
      left,
      top,
      width,
      height,
      SWP_NOACTIVATE | SWP_FRAMECHANGED,
    );
  }

  void setTopMost(bool value) {
    SetWindowPos(
      _hwnd,
      HWND(Pointer.fromAddress(value ? -1 : -2)),
      0,
      0,
      0,
      0,
      SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE,
    );
  }

  // -------------------------------------------------------------------------
  // Styles
  // -------------------------------------------------------------------------

  int get _exStyle => GetWindowLongPtr(_hwnd, GWL_EXSTYLE).value;
  int get _style => GetWindowLongPtr(_hwnd, GWL_STYLE).value;

  void _setExStyle(int value) =>
      SetWindowLongPtr(_hwnd, GWL_EXSTYLE, value);

  void _setStyle(int value) => SetWindowLongPtr(_hwnd, GWL_STYLE, value);

  /// Removes the title bar and border, so the overlay covers the screen edge
  /// to edge with nothing drawn over the slides.
  void setFrameless(bool value) {
    final style = _style;
    _setStyle(value
        ? (style & ~WS_OVERLAPPEDWINDOW) | WS_POPUP
        : (style & ~WS_POPUP) | WS_OVERLAPPEDWINDOW);
    _applyFrameChange();
  }

  /// Makes every click pass straight through to whatever is underneath. This is
  /// what lets the digital pointer float over a slideshow without stealing the
  /// clicks meant for it.
  void setClickThrough(bool value) {
    final style = _exStyle;
    _setExStyle(value
        ? style | WS_EX_LAYERED | WS_EX_TRANSPARENT
        : style & ~WS_EX_TRANSPARENT);
  }

  /// Hides the window from the taskbar and Alt-Tab while it is acting as an
  /// overlay rather than a window the user would switch to.
  void setSkipTaskbar(bool value) {
    final style = _exStyle;
    _setExStyle(value
        ? (style | WS_EX_TOOLWINDOW) & ~WS_EX_APPWINDOW
        : (style & ~WS_EX_TOOLWINDOW) | WS_EX_APPWINDOW);
  }

  /// Turns on colour-key transparency.
  ///
  /// Pixels painted exactly [transparentKey] disappear completely; everything
  /// else is drawn at [alpha]. A fully opaque [alpha] gives a crisp pointer over
  /// an invisible background, while a partial one dims the whole desktop and is
  /// what makes the spotlight style work.
  void enableTransparency({int alpha = 255}) {
    _setExStyle(_exStyle | WS_EX_LAYERED);
    SetLayeredWindowAttributes(
      _hwnd,
      const COLORREF(transparentKey),
      alpha,
      LWA_COLORKEY | LWA_ALPHA,
    );
  }

  void disableTransparency() =>
      _setExStyle(_exStyle & ~WS_EX_LAYERED & ~WS_EX_TRANSPARENT);

  // -------------------------------------------------------------------------
  // Visibility
  // -------------------------------------------------------------------------

  /// Shows without stealing focus, so raising the overlay does not pull
  /// keyboard focus away from PowerPoint mid-slide.
  void showInactive() => ShowWindow(_hwnd, SW_SHOWNOACTIVATE);

  void show() => ShowWindow(_hwnd, SW_SHOW);

  void restore() => ShowWindow(_hwnd, SW_RESTORE);

  /// Forces Windows to recalculate the frame after a style change; without it
  /// the old border is left painted until the next resize.
  void _applyFrameChange() {
    SetWindowPos(
      _hwnd,
      HWND(nullptr),
      0,
      0,
      0,
      0,
      SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED,
    );
  }
}
