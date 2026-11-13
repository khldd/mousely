import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;
import 'package:win32/win32.dart';

import 'input_engine.dart';

/// What the keyboard fallback presses for a gamepad state.
class PadTargets {
  const PadTargets(
    this.keys,
    this.leftMouse,
    this.rightMouse,
    this.lookX,
    this.lookY,
  );

  /// Virtual-key codes to hold.
  final Set<int> keys;
  final bool leftMouse;
  final bool rightMouse;

  /// Mouse movement for this frame, from the right stick.
  final double lookX;
  final double lookY;
}

/// The keyboard layout most PC games default to, so the pad works in them
/// without a virtual controller:
///
/// left stick = WASD, right stick = mouse look, right trigger = shoot (left
/// click), left trigger = aim (right click), A = jump (Space), B = crouch
/// (Left Ctrl), X = reload (R), Y = use (F), bumpers = Q / E, sticks
/// clicked = sprint (Left Shift) / melee (V), Start = Esc, Back = Tab,
/// D-pad = arrows.
abstract final class KeyboardPadMap {
  static const _stickThreshold = 0.35;
  static const _triggerThreshold = 64;
  static const _deadZone = 0.12;

  /// Pixels per frame at full right-stick deflection.
  static const lookSpeed = 22.0;

  static const _buttons = {
    proto.GamepadState.a: 0x20, // Space
    proto.GamepadState.b: 0xA2, // Left Ctrl
    proto.GamepadState.x: 0x52, // R
    proto.GamepadState.y: 0x46, // F
    proto.GamepadState.leftShoulder: 0x51, // Q
    proto.GamepadState.rightShoulder: 0x45, // E
    proto.GamepadState.leftThumb: 0xA0, // Left Shift
    proto.GamepadState.rightThumb: 0x56, // V
    proto.GamepadState.start: 0x1B, // Esc
    proto.GamepadState.back: 0x09, // Tab
    proto.GamepadState.dpadUp: 0x26,
    proto.GamepadState.dpadDown: 0x28,
    proto.GamepadState.dpadLeft: 0x25,
    proto.GamepadState.dpadRight: 0x27,
  };

  static PadTargets targets(proto.GamepadState s) {
    final keys = <int>{
      for (final entry in _buttons.entries)
        if (s.pressed(entry.key)) entry.value,
    };

    final lx = s.leftX / 32767;
    final ly = s.leftY / 32767;
    if (ly > _stickThreshold) keys.add(0x57); // W
    if (ly < -_stickThreshold) keys.add(0x53); // S
    if (lx < -_stickThreshold) keys.add(0x41); // A
    if (lx > _stickThreshold) keys.add(0x44); // D

    double curve(int raw) {
      final v = raw / 32767;
      if (v.abs() < _deadZone) return 0;
      final t = (v.abs() - _deadZone) / (1 - _deadZone);
      // Squared, so small deflections aim finely and full deflection turns.
      return v.sign * t * t * lookSpeed;
    }

    return PadTargets(
      keys,
      s.rightTrigger >= _triggerThreshold,
      s.leftTrigger >= _triggerThreshold,
      curve(s.rightX),
      // Screen Y grows downwards; stick up is positive.
      -curve(s.rightY),
    );
  }
}

/// Turns gamepad states from the phone into a real Xbox controller when the
/// ViGEm driver is available, or into keyboard and mouse input when not.
class GamepadOutput {
  GamepadOutput(this.input) : _vigem = _ViGEm.tryLoad();

  final InputEngine input;
  final _ViGEm? _vigem;

  final Set<int> _heldKeys = {};
  bool _leftMouse = false;
  bool _rightMouse = false;

  /// True when Windows sees the phone as an Xbox controller.
  bool get virtualController => _vigem != null && _vigem.ready;

  /// Whether a virtual controller is possible at all on this PC.
  bool get virtualAvailable => _vigem != null;

  void apply(proto.GamepadState state) {
    final vigem = _vigem;
    if (vigem != null && vigem.update(state)) return;
    _applyKeys(state);
  }

  void _applyKeys(proto.GamepadState state) {
    final t = KeyboardPadMap.targets(state);
    for (final key in _heldKeys.difference(t.keys).toList()) {
      input.releaseKey(VIRTUAL_KEY(key));
      _heldKeys.remove(key);
    }
    for (final key in t.keys.difference(_heldKeys).toList()) {
      input.holdKey(VIRTUAL_KEY(key));
      _heldKeys.add(key);
    }
    if (t.leftMouse != _leftMouse) {
      _leftMouse = t.leftMouse;
      input.setButton(proto.MouseButton.left, pressed: _leftMouse);
    }
    if (t.rightMouse != _rightMouse) {
      _rightMouse = t.rightMouse;
      input.setButton(proto.MouseButton.right, pressed: _rightMouse);
    }
    if (t.lookX != 0 || t.lookY != 0) {
      input.moveRelative(
        t.lookX,
        t.lookY,
        interval: const Duration(milliseconds: 16),
      );
    }
  }

  /// Lets go of everything; the virtual controller goes back to centre and
  /// is unplugged.
  void release() {
    _vigem?.unplug();
    _applyKeys(const proto.GamepadState());
  }
}

// ---------------------------------------------------------------------------
// ViGEm: a virtual Xbox 360 controller
// ---------------------------------------------------------------------------

/// XUSB_REPORT, passed by value to vigem_target_x360_update.
final class _XusbReport extends Struct {
  @Uint16()
  external int buttons;
  @Uint8()
  external int leftTrigger;
  @Uint8()
  external int rightTrigger;
  @Int16()
  external int leftX;
  @Int16()
  external int leftY;
  @Int16()
  external int rightX;
  @Int16()
  external int rightY;
}

/// Binding to ViGEmClient.dll, the user-mode library for the ViGEmBus driver.
///
/// Both are optional: without the DLL next to the host (or on the PATH), or
/// without the driver installed, the gamepad falls back to keyboard keys.
class _ViGEm {
  _ViGEm._(DynamicLibrary lib)
    : _alloc = lib.lookupFunction<Pointer Function(), Pointer Function()>(
        'vigem_alloc',
      ),
      _connect = lib
          .lookupFunction<Uint32 Function(Pointer), int Function(Pointer)>(
            'vigem_connect',
          ),
      _targetAlloc = lib.lookupFunction<Pointer Function(), Pointer Function()>(
        'vigem_target_x360_alloc',
      ),
      _targetAdd = lib
          .lookupFunction<
            Uint32 Function(Pointer, Pointer),
            int Function(Pointer, Pointer)
          >('vigem_target_add'),
      _targetRemove = lib
          .lookupFunction<
            Uint32 Function(Pointer, Pointer),
            int Function(Pointer, Pointer)
          >('vigem_target_remove'),
      _targetFree = lib
          .lookupFunction<Void Function(Pointer), void Function(Pointer)>(
            'vigem_target_free',
          ),
      _update = lib
          .lookupFunction<
            Uint32 Function(Pointer, Pointer, _XusbReport),
            int Function(Pointer, Pointer, _XusbReport)
          >('vigem_target_x360_update');

  static const _ok = 0x20000000;

  final Pointer Function() _alloc;
  final int Function(Pointer) _connect;
  final Pointer Function() _targetAlloc;
  final int Function(Pointer, Pointer) _targetAdd;
  final int Function(Pointer, Pointer) _targetRemove;
  final void Function(Pointer) _targetFree;
  final int Function(Pointer, Pointer, _XusbReport) _update;

  Pointer? _client;
  Pointer? _target;
  bool _failed = false;
  final Pointer<_XusbReport> _report = calloc<_XusbReport>();

  bool get ready => _target != null;

  static _ViGEm? tryLoad() {
    final besideExe =
        '${File(Platform.resolvedExecutable).parent.path}'
        '${Platform.pathSeparator}ViGEmClient.dll';
    for (final path in [besideExe, 'ViGEmClient.dll']) {
      try {
        return _ViGEm._(DynamicLibrary.open(path));
      } on Object {
        continue;
      }
    }
    return null;
  }

  /// Plugs in the controller on first use. False if the driver is missing.
  bool _plug() {
    if (_target != null) return true;
    if (_failed) return false;
    final client = _client ??= _alloc();
    if (client == nullptr || _connect(client) != _ok) {
      _failed = true;
      return false;
    }
    final target = _targetAlloc();
    if (target == nullptr || _targetAdd(client, target) != _ok) {
      if (target != nullptr) _targetFree(target);
      _failed = true;
      return false;
    }
    _target = target;
    return true;
  }

  bool update(proto.GamepadState s) {
    if (!_plug()) return false;
    _report.ref
      ..buttons = s.buttons
      ..leftTrigger = s.leftTrigger
      ..rightTrigger = s.rightTrigger
      ..leftX = s.leftX
      ..leftY = s.leftY
      ..rightX = s.rightX
      ..rightY = s.rightY;
    return _update(_client!, _target!, _report.ref) == _ok;
  }

  void unplug() {
    final target = _target;
    final client = _client;
    if (target == null || client == null) return;
    _targetRemove(client, target);
    _targetFree(target);
    _target = null;
  }
}

/// Keeps stick look speed sensible regardless of frame rate. Exposed for the
/// tests.
double lookPixels(int raw) => KeyboardPadMap.targets(
  proto.GamepadState(rightX: raw),
).lookX.abs().clamp(0, math.max(1, KeyboardPadMap.lookSpeed)).toDouble();
