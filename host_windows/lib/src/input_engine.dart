import 'dart:ffi';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;
import 'package:win32/win32.dart';

/// Carries fractional movement across frames.
///
/// `SendInput` only accepts whole pixels. Truncating each frame independently
/// throws away everything below one pixel, which is exactly what makes a remote
/// cursor feel sticky during slow, precise movement — a steady 0.4px per frame
/// would never move at all. Keeping the remainder turns those frames into
/// movement that arrives slightly later instead of movement that is lost.
class PixelAccumulator {
  double _remainder = 0;

  /// Returns the whole-pixel part of [value] plus anything carried over, and
  /// retains the new fraction.
  int step(double value) {
    final target = value + _remainder;
    final whole = target.truncate();
    _remainder = target - whole;
    return whole;
  }

  void reset() => _remainder = 0;
}

/// Synthesises real mouse and keyboard input on Windows via `SendInput`.
///
/// Everything the phone can do to the PC funnels through here. `SendInput`
/// injects at the same level as a physical device, so applications — including
/// PowerPoint in presentation mode and elevated-privilege windows the shell
/// lets us touch — react exactly as they would to real hardware.
class InputEngine {
  InputEngine({
    this.sensitivity = 1.7,
    this.acceleration = 0.35,
    this.scrollSpeed = 1.0,
    this.naturalScrolling = true,
  });

  /// Linear multiplier on raw finger movement.
  double sensitivity;

  /// How much faster a quick swipe travels than a slow drag. 0 disables the
  /// curve entirely and makes movement strictly proportional.
  double acceleration;

  double scrollSpeed;

  /// When true, dragging two fingers down moves the content down, matching
  /// phone scrolling rather than a traditional wheel.
  bool naturalScrolling;

  final _moveX = PixelAccumulator();
  final _moveY = PixelAccumulator();

  /// Buttons we have pressed and not yet released, so a dropped connection
  /// can't leave the desktop stuck mid-drag.
  final Set<proto.MouseButton> _heldButtons = {};

  Set<proto.MouseButton> get heldButtons => Set.unmodifiable(_heldButtons);

  // -------------------------------------------------------------------------
  // Pointer motion
  // -------------------------------------------------------------------------

  /// Moves the cursor by a relative amount, applying sensitivity and the
  /// acceleration curve.
  void moveRelative(double dx, double dy) {
    final speed = math.sqrt(dx * dx + dy * dy);
    final gain = sensitivity * (1 + acceleration * math.min(speed, 40) / 10);

    final stepX = _moveX.step(dx * gain);
    final stepY = _moveY.step(dy * gain);

    if (stepX == 0 && stepY == 0) return;

    _sendMouse(dx: stepX, dy: stepY, flags: MOUSEEVENTF_MOVE);
  }

  /// Moves the cursor to a point expressed as a fraction of the whole virtual
  /// desktop, so it addresses multi-monitor setups correctly.
  void moveToNormalized(double nx, double ny) {
    // The absolute flag maps the virtual desktop onto a fixed 0..65535 grid
    // regardless of resolution or how the monitors are arranged.
    final x = (nx.clamp(0.0, 1.0) * 65535).round();
    final y = (ny.clamp(0.0, 1.0) * 65535).round();
    _sendMouse(
      dx: x,
      dy: y,
      flags: MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK,
    );
    // An absolute jump invalidates any partial relative movement still queued.
    _moveX.reset();
    _moveY.reset();
  }

  /// Current cursor position in physical screen pixels.
  ({int x, int y}) get cursorPosition => using((arena) {
        final pt = arena<POINT>();
        GetCursorPos(pt);
        return (x: pt.ref.x, y: pt.ref.y);
      });

  /// Bounds of the whole virtual desktop, in physical pixels.
  ({int left, int top, int width, int height}) get virtualScreen => (
        left: GetSystemMetrics(SM_XVIRTUALSCREEN),
        top: GetSystemMetrics(SM_YVIRTUALSCREEN),
        width: GetSystemMetrics(SM_CXVIRTUALSCREEN),
        height: GetSystemMetrics(SM_CYVIRTUALSCREEN),
      );

  // -------------------------------------------------------------------------
  // Buttons
  // -------------------------------------------------------------------------

  void setButton(proto.MouseButton button, {required bool pressed}) {
    // Re-sending a press for an already-held button would confuse drag
    // tracking in the target application.
    if (pressed && !_heldButtons.add(button)) return;
    if (!pressed && !_heldButtons.remove(button)) return;

    _sendMouse(flags: _buttonFlag(button, pressed: pressed));
  }

  void click(proto.MouseButton button, {int count = 1}) {
    for (var i = 0; i < count; i++) {
      _sendMouse(flags: _buttonFlag(button, pressed: true));
      _sendMouse(flags: _buttonFlag(button, pressed: false));
    }
    _heldButtons.remove(button);
  }

  /// Releases anything still held. Called when a phone disconnects so a lost
  /// Wi-Fi signal mid-drag doesn't leave the mouse button stuck down.
  void releaseAll() {
    for (final button in _heldButtons.toList()) {
      _sendMouse(flags: _buttonFlag(button, pressed: false));
    }
    _heldButtons.clear();
  }

  MOUSE_EVENT_FLAGS _buttonFlag(proto.MouseButton b, {required bool pressed}) =>
      switch (b) {
        proto.MouseButton.left =>
          pressed ? MOUSEEVENTF_LEFTDOWN : MOUSEEVENTF_LEFTUP,
        proto.MouseButton.right =>
          pressed ? MOUSEEVENTF_RIGHTDOWN : MOUSEEVENTF_RIGHTUP,
        proto.MouseButton.middle =>
          pressed ? MOUSEEVENTF_MIDDLEDOWN : MOUSEEVENTF_MIDDLEUP,
      };

  // -------------------------------------------------------------------------
  // Scrolling
  // -------------------------------------------------------------------------

  final _scrollX = PixelAccumulator();
  final _scrollY = PixelAccumulator();

  void scroll(double dx, double dy) {
    final direction = naturalScrolling ? 1 : -1;

    final stepY = _scrollY.step(dy * scrollSpeed * direction * 6);
    final stepX = _scrollX.step(dx * scrollSpeed * 6);

    if (stepY != 0) {
      _sendMouse(mouseData: stepY, flags: MOUSEEVENTF_WHEEL);
    }
    if (stepX != 0) {
      _sendMouse(mouseData: stepX, flags: MOUSEEVENTF_HWHEEL);
    }
  }

  // -------------------------------------------------------------------------
  // Keyboard
  // -------------------------------------------------------------------------

  /// Presses and releases [key], optionally with modifiers held around it.
  void pressKey(VIRTUAL_KEY key, {List<VIRTUAL_KEY> modifiers = const []}) {
    for (final m in modifiers) {
      _sendKey(m, up: false);
    }
    _sendKey(key, up: false);
    _sendKey(key, up: true);
    for (final m in modifiers.reversed) {
      _sendKey(m, up: true);
    }
  }

  /// Types [text] literally. Uses Unicode scan codes rather than virtual keys
  /// so it is independent of the host's keyboard layout and handles emoji and
  /// accented characters correctly.
  void typeText(String text) {
    for (final unit in text.codeUnits) {
      _sendUnicode(unit, up: false);
      _sendUnicode(unit, up: true);
    }
  }

  // -------------------------------------------------------------------------
  // Presentation, media and volume
  // -------------------------------------------------------------------------

  /// Maps a slide action onto the keystrokes PowerPoint, Google Slides, Keynote
  /// for Windows and most PDF viewers agree on.
  void slide(proto.SlideAction action) {
    switch (action) {
      case proto.SlideAction.next:
        pressKey(VK_RIGHT);
      case proto.SlideAction.previous:
        pressKey(VK_LEFT);
      case proto.SlideAction.first:
        pressKey(VK_HOME);
      case proto.SlideAction.last:
        pressKey(VK_END);
      case proto.SlideAction.start:
        pressKey(VK_F5);
      case proto.SlideAction.end:
        pressKey(VK_ESCAPE);
      case proto.SlideAction.blackScreen:
        pressKey(VK_B);
      case proto.SlideAction.whiteScreen:
        pressKey(VK_W);
    }
  }

  void media(proto.MediaAction action) {
    pressKey(switch (action) {
      proto.MediaAction.playPause => VK_MEDIA_PLAY_PAUSE,
      proto.MediaAction.next => VK_MEDIA_NEXT_TRACK,
      proto.MediaAction.previous => VK_MEDIA_PREV_TRACK,
      proto.MediaAction.stop => VK_MEDIA_STOP,
    });
  }

  /// Nudges the volume using media keys. Precise level control lives in
  /// [VolumeController], which talks to the audio endpoint directly.
  void volumeStep(proto.VolumeAction action) {
    switch (action) {
      case proto.VolumeAction.up:
        pressKey(VK_VOLUME_UP);
      case proto.VolumeAction.down:
        pressKey(VK_VOLUME_DOWN);
      case proto.VolumeAction.toggleMute:
        pressKey(VK_VOLUME_MUTE);
      case proto.VolumeAction.set:
        break; // handled by VolumeController
    }
  }

  void special(proto.SpecialKey key) {
    switch (key) {
      case proto.SpecialKey.escape:
        pressKey(VK_ESCAPE);
      case proto.SpecialKey.enter:
        pressKey(VK_RETURN);
      case proto.SpecialKey.tab:
        pressKey(VK_TAB);
      case proto.SpecialKey.backspace:
        pressKey(VK_BACK);
      case proto.SpecialKey.delete:
        pressKey(VK_DELETE);
      case proto.SpecialKey.arrowUp:
        pressKey(VK_UP);
      case proto.SpecialKey.arrowDown:
        pressKey(VK_DOWN);
      case proto.SpecialKey.arrowLeft:
        pressKey(VK_LEFT);
      case proto.SpecialKey.arrowRight:
        pressKey(VK_RIGHT);
      case proto.SpecialKey.pageUp:
        pressKey(VK_PRIOR);
      case proto.SpecialKey.pageDown:
        pressKey(VK_NEXT);
      case proto.SpecialKey.home:
        pressKey(VK_HOME);
      case proto.SpecialKey.end:
        pressKey(VK_END);
      case proto.SpecialKey.space:
        pressKey(VK_SPACE);
      case proto.SpecialKey.f5:
        pressKey(VK_F5);
      case proto.SpecialKey.altTab:
        pressKey(VK_TAB, modifiers: [VK_MENU]);
      case proto.SpecialKey.winD:
        pressKey(VK_D, modifiers: [VK_LWIN]);
      case proto.SpecialKey.winTab:
        pressKey(VK_TAB, modifiers: [VK_LWIN]);
    }
  }

  // -------------------------------------------------------------------------
  // SendInput plumbing
  // -------------------------------------------------------------------------

  void _sendMouse({
    int dx = 0,
    int dy = 0,
    int mouseData = 0,
    required MOUSE_EVENT_FLAGS flags,
  }) {
    using((arena) {
      final input = arena<INPUT>();
      input.ref.type = INPUT_MOUSE;
      input.ref.Anonymous.mi
        ..dx = dx
        ..dy = dy
        // mouseData is unsigned, but wheel deltas are signed; mask into two's
        // complement so scrolling up and down both work.
        ..mouseData = mouseData & 0xFFFFFFFF
        ..dwFlags = flags
        ..time = 0
        ..dwExtraInfo = 0;
      SendInput(1, input, sizeOf<INPUT>());
    });
  }

  void _sendKey(VIRTUAL_KEY key, {required bool up}) {
    using((arena) {
      final input = arena<INPUT>();
      input.ref.type = INPUT_KEYBOARD;
      input.ref.Anonymous.ki
        ..wVk = key
        ..wScan = 0
        ..dwFlags = up ? KEYEVENTF_KEYUP : const KEYBD_EVENT_FLAGS(0)
        ..time = 0
        ..dwExtraInfo = 0;
      SendInput(1, input, sizeOf<INPUT>());
    });
  }

  void _sendUnicode(int codeUnit, {required bool up}) {
    using((arena) {
      final input = arena<INPUT>();
      input.ref.type = INPUT_KEYBOARD;
      input.ref.Anonymous.ki
        ..wVk = const VIRTUAL_KEY(0)
        ..wScan = codeUnit
        ..dwFlags = up
            ? KEYEVENTF_UNICODE | KEYEVENTF_KEYUP
            : KEYEVENTF_UNICODE
        ..time = 0
        ..dwExtraInfo = 0;
      SendInput(1, input, sizeOf<INPUT>());
    });
  }
}
