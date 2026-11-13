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
    if (!value.isFinite) return 0;
    final target = value + _remainder;
    final whole = target.truncate();
    _remainder = target - whole;
    return whole;
  }

  void reset() => _remainder = 0;
}

/// The pointer's response to finger speed.
///
/// Speed is measured, not guessed: each motion frame says how long the finger
/// took, so the same flick produces the same cursor travel whether the phone
/// happened to batch it into two frames or five. Two shaping terms sit on top
/// of the plain [sensitivity] multiplier:
///
/// * **precision** — very slow movement is damped slightly, so landing on a
///   small target is easy;
/// * **boost** — fast movement is amplified, up to `1 + 4 × acceleration`, so a
///   flick crosses the screen without the finger leaving the glass.
///
/// Both ramps are smoothsteps, so the gain never jumps as speed changes.
class PointerCurve {
  PointerCurve({this.sensitivity = 1.7, this.acceleration = 0.35});

  double sensitivity;
  double acceleration;

  /// Assumed when a frame carries no timing: one 120 Hz frame.
  static const double fallbackIntervalMs = 1000 / 120;

  /// Speeds in phone logical pixels per millisecond.
  static const double _precisionUntil = 0.25;
  static const double _boostFrom = 0.3;
  static const double _boostFull = 3.0;

  static double _smoothstep(double edge0, double edge1, double x) {
    final t = ((x - edge0) / (edge1 - edge0)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// Multiplier for a frame of [distance] covered in [intervalMs].
  double gain(double distance, double? intervalMs) {
    final ms = math.max(1.0, intervalMs ?? fallbackIntervalMs);
    final speed = distance / ms;
    final precision = 0.7 + 0.3 * _smoothstep(0, _precisionUntil, speed);
    final boost =
        1 + acceleration * 4 * _smoothstep(_boostFrom, _boostFull, speed);
    return sensitivity * precision * boost;
  }
}

/// Synthesises real mouse and keyboard input on Windows via `SendInput`.
///
/// Everything the phone can do to the PC funnels through here. `SendInput`
/// injects at the same level as a physical device, so applications — including
/// PowerPoint in presentation mode — react exactly as they would to real
/// hardware.
///
/// It runs for every motion frame, so it does no allocation per event: a
/// single native buffer is reserved up front, and related events (a click's
/// down and up, a shortcut's modifiers, a run of typed text) are submitted
/// together in one `SendInput` call, which also stops anything else being
/// injected in between.
class InputEngine {
  InputEngine({
    double sensitivity = 1.7,
    double acceleration = 0.35,
    this.scrollSpeed = 1.0,
    this.naturalScrolling = true,
  }) : curve = PointerCurve(
         sensitivity: sensitivity,
         acceleration: acceleration,
       );

  final PointerCurve curve;

  double get sensitivity => curve.sensitivity;
  set sensitivity(double value) => curve.sensitivity = value;

  double get acceleration => curve.acceleration;
  set acceleration(double value) => curve.acceleration = value;

  double scrollSpeed;

  /// When true, dragging two fingers down moves the content down, matching
  /// phone scrolling rather than a traditional wheel. Applies to both axes.
  bool naturalScrolling;

  final _moveX = PixelAccumulator();
  final _moveY = PixelAccumulator();

  /// Buttons we have pressed and not yet released, so a dropped connection
  /// can't leave the desktop stuck mid-drag.
  final Set<proto.MouseButton> _heldButtons = {};

  Set<proto.MouseButton> get heldButtons => Set.unmodifiable(_heldButtons);

  /// Modifier keys currently held for a gesture (the app switcher holds Alt
  /// while three fingers stay down).
  final Set<VIRTUAL_KEY> _heldKeys = {};

  /// Microseconds spent inside `SendInput`, for the live stats readout.
  int injectMicros = 0;
  int injectCalls = 0;

  // -------------------------------------------------------------------------
  // The one native buffer
  // -------------------------------------------------------------------------

  static const _capacity = 128;
  static final Pointer<INPUT> _buffer = calloc<INPUT>(_capacity);
  static final Pointer<POINT> _point = calloc<POINT>();
  static final _watch = Stopwatch()..start();
  int _count = 0;

  Pointer<INPUT> _next() {
    if (_count == _capacity) _flush();
    final slot = _buffer + _count++;
    // Reused memory: clear whatever the previous event left behind.
    slot.ref.Anonymous.ki
      ..wVk = const VIRTUAL_KEY(0)
      ..wScan = 0
      ..dwFlags = const KEYBD_EVENT_FLAGS(0)
      ..time = 0
      ..dwExtraInfo = 0;
    slot.ref.Anonymous.mi
      ..dx = 0
      ..dy = 0
      ..mouseData = 0
      ..dwFlags = const MOUSE_EVENT_FLAGS(0)
      ..time = 0
      ..dwExtraInfo = 0;
    return slot;
  }

  void _flush() {
    if (_count == 0) return;
    final started = _watch.elapsedMicroseconds;
    SendInput(_count, _buffer, sizeOf<INPUT>());
    injectMicros += _watch.elapsedMicroseconds - started;
    injectCalls++;
    _count = 0;
  }

  void _mouse({
    int dx = 0,
    int dy = 0,
    int mouseData = 0,
    required MOUSE_EVENT_FLAGS flags,
  }) {
    final slot = _next();
    slot.ref.type = INPUT_MOUSE;
    slot.ref.Anonymous.mi
      ..dx = dx
      ..dy = dy
      // mouseData is unsigned, but wheel deltas are signed; mask into two's
      // complement so scrolling up and down both work.
      ..mouseData = mouseData & 0xFFFFFFFF
      ..dwFlags = flags;
  }

  /// Keys whose scan code needs the E0 prefix. Without the extended flag,
  /// some applications read the arrow cluster as the numeric keypad.
  static final Set<int> _extended = {
    VK_UP, VK_DOWN, VK_LEFT, VK_RIGHT, //
    VK_HOME, VK_END, VK_PRIOR, VK_NEXT,
    VK_INSERT, VK_DELETE, VK_LWIN, VK_RWIN,
    VK_RMENU, VK_RCONTROL, VK_DIVIDE, VK_APPS,
    VK_VOLUME_UP, VK_VOLUME_DOWN, VK_VOLUME_MUTE,
    VK_MEDIA_PLAY_PAUSE, VK_MEDIA_NEXT_TRACK,
    VK_MEDIA_PREV_TRACK, VK_MEDIA_STOP,
    VK_BROWSER_BACK, VK_BROWSER_FORWARD,
  };

  static final Map<int, int> _scanCodes = {};

  void _key(VIRTUAL_KEY key, {required bool up}) {
    final scan = _scanCodes.putIfAbsent(
      key,
      () => MapVirtualKey(key, MAPVK_VK_TO_VSC),
    );
    var flags = up ? KEYEVENTF_KEYUP : 0;
    if (_extended.contains(key)) flags |= KEYEVENTF_EXTENDEDKEY;
    final slot = _next();
    slot.ref.type = INPUT_KEYBOARD;
    slot.ref.Anonymous.ki
      ..wVk = key
      ..wScan = scan
      ..dwFlags = KEYBD_EVENT_FLAGS(flags);
  }

  void _unicode(int codeUnit, {required bool up}) {
    final slot = _next();
    slot.ref.type = INPUT_KEYBOARD;
    slot.ref.Anonymous.ki
      ..wVk = const VIRTUAL_KEY(0)
      ..wScan = codeUnit
      ..dwFlags = up ? KEYEVENTF_UNICODE | KEYEVENTF_KEYUP : KEYEVENTF_UNICODE;
  }

  // -------------------------------------------------------------------------
  // Pointer motion
  // -------------------------------------------------------------------------

  /// Moves the cursor by a relative amount covered in [interval], applying
  /// sensitivity and the acceleration curve.
  void moveRelative(double dx, double dy, {Duration? interval}) {
    final distance = math.sqrt(dx * dx + dy * dy);
    final gain = curve.gain(
      distance,
      interval == null ? null : interval.inMicroseconds / 1000,
    );

    final stepX = _moveX.step(dx * gain);
    final stepY = _moveY.step(dy * gain);

    if (stepX == 0 && stepY == 0) return;

    _mouse(dx: stepX, dy: stepY, flags: MOUSEEVENTF_MOVE);
    _flush();
  }

  /// Current cursor position in physical screen pixels.
  ({int x, int y}) get cursorPosition {
    GetCursorPos(_point);
    return (x: _point.ref.x, y: _point.ref.y);
  }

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

    _mouse(flags: _buttonFlag(button, pressed: pressed));
    _flush();
  }

  /// A complete click, or a double or triple click. All presses go in one
  /// `SendInput` call, so they land inside the system's double-click time no
  /// matter how busy the PC is.
  void click(proto.MouseButton button, {int count = 1}) {
    // A click while the same button is held for a drag ends the drag first.
    if (_heldButtons.remove(button)) {
      _mouse(flags: _buttonFlag(button, pressed: false));
    }
    for (var i = 0; i < count.clamp(1, 3); i++) {
      _mouse(flags: _buttonFlag(button, pressed: true));
      _mouse(flags: _buttonFlag(button, pressed: false));
    }
    _flush();
  }

  /// Releases anything still held. Called when a phone disconnects so a lost
  /// Wi-Fi signal mid-drag doesn't leave the mouse button stuck down — or Alt
  /// stuck down mid app-switch.
  void releaseAll() {
    for (final button in _heldButtons) {
      _mouse(flags: _buttonFlag(button, pressed: false));
    }
    _heldButtons.clear();
    for (final key in _heldKeys) {
      _key(key, up: true);
    }
    _heldKeys.clear();
    _flush();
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

  /// Wheel units per phone logical pixel at scroll speed 1. A wheel notch is
  /// 120 units, so roughly 20 px of finger travel per notch.
  static const double _wheelPerPixel = 2.5;

  void scroll(double dx, double dy) {
    // Natural scrolling follows the finger on both axes, so dragging right
    // reveals what was on the left, exactly as on the phone itself.
    final direction = naturalScrolling ? 1 : -1;

    final stepY = _scrollY.step(dy * scrollSpeed * direction * _wheelPerPixel);
    // Windows' horizontal wheel runs the opposite way to its vertical one.
    final stepX = _scrollX.step(-dx * scrollSpeed * direction * _wheelPerPixel);

    if (stepY != 0) _mouse(mouseData: stepY, flags: MOUSEEVENTF_WHEEL);
    if (stepX != 0) _mouse(mouseData: stepX, flags: MOUSEEVENTF_HWHEEL);
    _flush();
  }

  /// Zooms by holding Ctrl around a wheel turn, which is what browsers,
  /// Office, image viewers and most editors understand as zoom. Positive
  /// [amount] zooms in.
  final _zoom = PixelAccumulator();

  void zoom(double amount) {
    final step = _zoom.step(amount * 120);
    if (step == 0) return;
    _key(VK_CONTROL, up: false);
    _mouse(mouseData: step, flags: MOUSEEVENTF_WHEEL);
    _key(VK_CONTROL, up: true);
    _flush();
  }

  // -------------------------------------------------------------------------
  // Keyboard
  // -------------------------------------------------------------------------

  /// Presses and releases [key], optionally with modifiers held around it, as
  /// one indivisible burst.
  void pressKey(VIRTUAL_KEY key, {List<VIRTUAL_KEY> modifiers = const []}) {
    for (final m in modifiers) {
      _key(m, up: false);
    }
    _key(key, up: false);
    _key(key, up: true);
    for (final m in modifiers.reversed) {
      _key(m, up: true);
    }
    _flush();
  }

  /// Holds [key] down until [releaseKey] or [releaseAll].
  void holdKey(VIRTUAL_KEY key) {
    if (!_heldKeys.add(key)) return;
    _key(key, up: false);
    _flush();
  }

  void releaseKey(VIRTUAL_KEY key) {
    if (!_heldKeys.remove(key)) return;
    _key(key, up: true);
    _flush();
  }

  /// Types [text] literally. Uses Unicode scan codes rather than virtual keys
  /// so it is independent of the host's keyboard layout and handles emoji and
  /// accented characters correctly.
  void typeText(String text) {
    for (final unit in text.codeUnits) {
      _unicode(unit, up: false);
      _unicode(unit, up: true);
    }
    _flush();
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

  /// Multi-finger gestures, each mapped to the shortcut Windows itself uses
  /// for the same gesture on a precision touchpad.
  void gesture(proto.GestureAction action) {
    switch (action) {
      case proto.GestureAction.taskView:
        pressKey(VK_TAB, modifiers: [VK_LWIN]);
      case proto.GestureAction.showDesktop:
        pressKey(VK_D, modifiers: [VK_LWIN]);
      case proto.GestureAction.previousDesktop:
        pressKey(VK_LEFT, modifiers: [VK_CONTROL, VK_LWIN]);
      case proto.GestureAction.nextDesktop:
        pressKey(VK_RIGHT, modifiers: [VK_CONTROL, VK_LWIN]);
      case proto.GestureAction.notifications:
        pressKey(VK_N, modifiers: [VK_LWIN]);
      case proto.GestureAction.quickSettings:
        pressKey(VK_A, modifiers: [VK_LWIN]);
      case proto.GestureAction.back:
        pressKey(VK_BROWSER_BACK);
      case proto.GestureAction.forward:
        pressKey(VK_BROWSER_FORWARD);
      case proto.GestureAction.snapLeft:
        pressKey(VK_LEFT, modifiers: [VK_LWIN]);
      case proto.GestureAction.snapRight:
        pressKey(VK_RIGHT, modifiers: [VK_LWIN]);
      case proto.GestureAction.maximize:
        pressKey(VK_UP, modifiers: [VK_LWIN]);
      case proto.GestureAction.minimize:
        pressKey(VK_DOWN, modifiers: [VK_LWIN]);
      case proto.GestureAction.playPause:
        pressKey(VK_MEDIA_PLAY_PAUSE);
      case proto.GestureAction.switcherOpen:
        // Holding Alt keeps the switcher open while the fingers move.
        holdKey(VK_MENU);
        pressKey(VK_TAB);
      case proto.GestureAction.switcherNext:
        if (_heldKeys.contains(VK_MENU)) pressKey(VK_TAB);
      case proto.GestureAction.switcherPrevious:
        if (_heldKeys.contains(VK_MENU)) {
          pressKey(VK_TAB, modifiers: [VK_SHIFT]);
        }
      case proto.GestureAction.switcherClose:
        releaseKey(VK_MENU);
      case proto.GestureAction.switcherCancel:
        if (_heldKeys.contains(VK_MENU)) pressKey(VK_ESCAPE);
        releaseKey(VK_MENU);
    }
  }

  /// Media remote buttons, mapped to the keys YouTube, Netflix, VLC and most
  /// players share.
  void remote(proto.RemoteAction action) {
    switch (action) {
      case proto.RemoteAction.playPause:
        pressKey(VK_MEDIA_PLAY_PAUSE);
      case proto.RemoteAction.previous:
        pressKey(VK_MEDIA_PREV_TRACK);
      case proto.RemoteAction.next:
        pressKey(VK_MEDIA_NEXT_TRACK);
      case proto.RemoteAction.stop:
        pressKey(VK_MEDIA_STOP);
      case proto.RemoteAction.seekBack:
        pressKey(VK_LEFT);
      case proto.RemoteAction.seekForward:
        pressKey(VK_RIGHT);
      case proto.RemoteAction.jumpBack:
        pressKey(const VIRTUAL_KEY(0x4A)); // J
      case proto.RemoteAction.jumpForward:
        pressKey(const VIRTUAL_KEY(0x4C)); // L
      case proto.RemoteAction.fullscreen:
        pressKey(const VIRTUAL_KEY(0x46)); // F
      case proto.RemoteAction.exitFullscreen:
        pressKey(VK_ESCAPE);
      case proto.RemoteAction.captions:
        pressKey(const VIRTUAL_KEY(0x43)); // C
      case proto.RemoteAction.mute:
        pressKey(VK_VOLUME_MUTE);
      case proto.RemoteAction.slower:
        pressKey(VK_OEM_COMMA, modifiers: [VK_SHIFT]);
      case proto.RemoteAction.faster:
        pressKey(VK_OEM_PERIOD, modifiers: [VK_SHIFT]);
    }
  }

  /// Keys for the Claude remote, pressed in whichever Claude window was just
  /// brought to the front.
  void claudeKey(proto.ClaudeAction action) {
    switch (action) {
      case proto.ClaudeAction.approve:
        pressKey(const VIRTUAL_KEY(0x31)); // 1
      case proto.ClaudeAction.approveAlways:
        pressKey(const VIRTUAL_KEY(0x32)); // 2
      case proto.ClaudeAction.reject:
      case proto.ClaudeAction.interrupt:
        pressKey(VK_ESCAPE);
      case proto.ClaudeAction.cycleMode:
        pressKey(VK_TAB, modifiers: [VK_SHIFT]);
      case proto.ClaudeAction.up:
        pressKey(VK_UP);
      case proto.ClaudeAction.down:
        pressKey(VK_DOWN);
      case proto.ClaudeAction.enter:
        pressKey(VK_RETURN);
      case proto.ClaudeAction.scrollUp:
        pressKey(VK_PRIOR);
      case proto.ClaudeAction.scrollDown:
        pressKey(VK_NEXT);
      case proto.ClaudeAction.list:
      case proto.ClaudeAction.focus:
      case proto.ClaudeAction.prompt:
      case proto.ClaudeAction.type:
        break;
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
}
