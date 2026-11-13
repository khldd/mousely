import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;
import 'package:mousely_ui/mousely_ui.dart';

import '../connection.dart';
import 'keys.dart';

/// A full gamepad: two sticks, triggers, bumpers, A/B/X/Y, D-pad, Back,
/// Guide and Start. Shown in landscape, filling the screen.
///
/// Every control tracks its own finger, so sticks and buttons can be used at
/// the same time, exactly as on a real controller.
class GamepadPanel extends StatefulWidget {
  const GamepadPanel({required this.link, this.onExit, super.key});

  final MouselyLink link;

  /// Leaves the gamepad (it has no dock, so nothing is tapped by accident).
  final VoidCallback? onExit;

  @override
  State<GamepadPanel> createState() => _GamepadPanelState();
}

class _GamepadPanelState extends State<GamepadPanel>
    with SingleTickerProviderStateMixin {
  int _buttons = 0;
  int _lt = 0;
  int _rt = 0;
  Offset _left = Offset.zero;
  Offset _right = Offset.zero;

  /// While a stick or trigger is held, the state is re-sent every frame so
  /// the PC knows the phone is still there.
  Ticker? _stream;

  proto.GamepadState get _state => proto.GamepadState(
    buttons: _buttons,
    leftTrigger: _lt,
    rightTrigger: _rt,
    leftX: (_left.dx * 32767).round(),
    leftY: (-_left.dy * 32767).round(),
    rightX: (_right.dx * 32767).round(),
    rightY: (-_right.dy * 32767).round(),
  );

  void _send({bool force = false}) {
    final state = _state;
    widget.link.gamepad(state, force: force);
    final active = !state.isNeutral;
    if (active && mounted) {
      final ticker = _stream ??= createTicker((_) => _send(force: true));
      if (!ticker.isActive) ticker.start();
    } else if (!active && (_stream?.isActive ?? false)) {
      _stream!.stop();
    }
  }

  void _button(int bit, bool down) {
    _buttons = down ? _buttons | bit : _buttons & ~bit;
    _send();
  }

  @override
  void dispose() {
    _stream?.dispose();
    // Never leave a button held on the PC when the pad goes away.
    widget.link.gamepad(const proto.GamepadState());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final virtual = widget.link.hostState.virtualPad;

    Widget face(String label, int bit, Color tint) => SizedBox(
      width: 58,
      height: 58,
      child: MKey(
        label: label,
        tint: tint,
        fontSize: 18,
        onDown: () => _button(bit, true),
        onUp: () => _button(bit, false),
      ),
    );

    Widget pad(IconData icon, int bit, String name) => SizedBox(
      width: 46,
      height: 46,
      child: MKey(
        icon: icon,
        semanticLabel: name,
        onDown: () => _button(bit, true),
        onUp: () => _button(bit, false),
      ),
    );

    Widget shoulder(String label, {int? bit, void Function(bool)? analog}) =>
        Expanded(
          child: MKey(
            label: label,
            fontSize: 13,
            onDown: () => bit != null ? _button(bit, true) : analog!(true),
            onUp: () => bit != null ? _button(bit, false) : analog!(false),
          ),
        );

    Widget small(String label, int bit, {IconData? icon}) => SizedBox(
      width: 64,
      height: 36,
      child: MKey(
        label: icon == null ? label : null,
        icon: icon,
        semanticLabel: label,
        iconSize: 18,
        fontSize: 10,
        onDown: () => _button(bit, true),
        onUp: () => _button(bit, false),
      ),
    );

    final cross = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        pad(Icons.keyboard_arrow_up, proto.GamepadState.dpadUp, 'D-pad up'),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            pad(
              Icons.keyboard_arrow_left,
              proto.GamepadState.dpadLeft,
              'D-pad left',
            ),
            const SizedBox(width: 46, height: 46),
            pad(
              Icons.keyboard_arrow_right,
              proto.GamepadState.dpadRight,
              'D-pad right',
            ),
          ],
        ),
        pad(
          Icons.keyboard_arrow_down,
          proto.GamepadState.dpadDown,
          'D-pad down',
        ),
      ],
    );

    final abxy = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        face('Y', proto.GamepadState.y, MColors.padY),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            face('X', proto.GamepadState.x, MColors.padX),
            const SizedBox(width: 58, height: 58),
            face('B', proto.GamepadState.b, MColors.padB),
          ],
        ),
        face('A', proto.GamepadState.a, MColors.padA),
      ],
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        MSpace.lg,
        MSpace.sm,
        MSpace.lg,
        MSpace.md,
      ),
      child: Column(
        children: [
          // Shoulders, with the status and exit between them.
          SizedBox(
            height: 44,
            child: Row(
              children: [
                shoulder(
                  'LT',
                  analog: (on) {
                    _lt = on ? 255 : 0;
                    _send();
                  },
                ),
                const SizedBox(width: MSpace.sm),
                shoulder('LB', bit: proto.GamepadState.leftShoulder),
                const SizedBox(width: MSpace.lg),
                Expanded(
                  flex: 2,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        color: virtual ? MColors.accent : MColors.warn,
                      ),
                      const SizedBox(width: MSpace.sm),
                      Flexible(
                        child: Text(
                          virtual ? 'XBOX CONTROLLER' : 'KEYBOARD MODE',
                          overflow: TextOverflow.ellipsis,
                          style: MType.readout,
                        ),
                      ),
                      const SizedBox(width: MSpace.sm),
                      SizedBox(
                        width: 36,
                        height: 36,
                        child: MKey(
                          icon: Icons.close,
                          iconSize: 18,
                          semanticLabel: 'Leave gamepad',
                          onTap: widget.onExit,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: MSpace.lg),
                shoulder('RB', bit: proto.GamepadState.rightShoulder),
                const SizedBox(width: MSpace.sm),
                shoulder(
                  'RT',
                  analog: (on) {
                    _rt = on ? 255 : 0;
                    _send();
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: MSpace.sm),
          Expanded(
            child: Row(
              children: [
                // Left half: stick above, D-pad below.
                Expanded(
                  child: FittedBox(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _Stick(
                          label: 'LS',
                          onChanged: (v) {
                            _left = v;
                            _send();
                          },
                          onClick: (down) =>
                              _button(proto.GamepadState.leftThumb, down),
                        ),
                        const SizedBox(height: MSpace.lg),
                        cross,
                      ],
                    ),
                  ),
                ),
                // Middle: the menu buttons.
                FittedBox(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      small(
                        'Back',
                        proto.GamepadState.back,
                        icon: Icons.view_agenda_outlined,
                      ),
                      const SizedBox(height: MSpace.sm),
                      small(
                        'Guide',
                        proto.GamepadState.guide,
                        icon: Icons.sports_esports_outlined,
                      ),
                      const SizedBox(height: MSpace.sm),
                      small(
                        'Start',
                        proto.GamepadState.start,
                        icon: Icons.menu,
                      ),
                    ],
                  ),
                ),
                // Right half: buttons above, stick below.
                Expanded(
                  child: FittedBox(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        abxy,
                        const SizedBox(height: MSpace.lg),
                        _Stick(
                          label: 'RS',
                          small: true,
                          onChanged: (v) {
                            _right = v;
                            _send();
                          },
                          onClick: (down) =>
                              _button(proto.GamepadState.rightThumb, down),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (!virtual)
            Padding(
              padding: const EdgeInsets.only(top: MSpace.xs),
              child: Text(
                'Sticks: WASD and mouse · A space · B ctrl · X R · Y F · '
                'triggers click. Install ViGEmBus on the PC for a real '
                'Xbox controller.',
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: MType.caption.copyWith(fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }
}

/// An analogue stick: a square well with a square knob that follows the
/// finger and springs back to centre. A quick tap clicks the stick in.
class _Stick extends StatefulWidget {
  const _Stick({
    required this.label,
    required this.onChanged,
    required this.onClick,
    this.small = false,
  });

  final String label;
  final ValueChanged<Offset> onChanged;
  final ValueChanged<bool> onClick;
  final bool small;

  @override
  State<_Stick> createState() => _StickState();
}

class _StickState extends State<_Stick> {
  int? _pointer;
  Offset _value = Offset.zero;
  Duration? _downAt;
  double _travel = 0;

  double get _size => widget.small ? 112 : 132;

  void _update(Offset local) {
    final half = _size / 2;
    var v = (local - Offset(half, half)) / (half * 0.78);
    if (v.distance > 1) v = v / v.distance;
    _travel = math.max(_travel, v.distance);
    setState(() => _value = v);
    widget.onChanged(v);
  }

  void _release(PointerEvent e) {
    if (e.pointer != _pointer) return;
    final quick =
        _downAt != null &&
        e.timeStamp - _downAt! < const Duration(milliseconds: 180) &&
        _travel < 0.2;
    _pointer = null;
    setState(() => _value = Offset.zero);
    widget.onChanged(Offset.zero);
    if (quick) {
      // A tap on the stick is a click of the stick.
      widget.onClick(true);
      Future<void>.delayed(
        const Duration(milliseconds: 60),
        () => widget.onClick(false),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final half = _size / 2;
    final knob = widget.small ? 40.0 : 48.0;
    final active = _pointer != null;

    return Semantics(
      label: '${widget.label} stick',
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) {
          if (_pointer != null) return;
          _pointer = e.pointer;
          _downAt = e.timeStamp;
          _travel = 0;
          HapticFeedback.selectionClick();
          _update(e.localPosition);
        },
        onPointerMove: (e) {
          if (e.pointer == _pointer) _update(e.localPosition);
        },
        onPointerUp: _release,
        onPointerCancel: _release,
        child: Container(
          width: _size,
          height: _size,
          decoration: BoxDecoration(
            color: MColors.surface,
            border: Border.all(
              color: active ? MColors.accent : MColors.border,
              width: active ? 1.5 : 1,
            ),
          ),
          child: CustomPaint(
            painter: _StickPainter(
              value: _value,
              knob: knob,
              half: half,
              active: active,
            ),
          ),
        ),
      ),
    );
  }
}

class _StickPainter extends CustomPainter {
  _StickPainter({
    required this.value,
    required this.knob,
    required this.half,
    required this.active,
  });

  final Offset value;
  final double knob;
  final double half;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()..color = MColors.border;
    canvas
      ..drawLine(Offset(half, 0), Offset(half, size.height), line)
      ..drawLine(Offset(0, half), Offset(size.width, half), line);
    final centre = Offset(half, half) + value * (half * 0.78);
    canvas.drawRect(
      Rect.fromCenter(center: centre, width: knob, height: knob),
      Paint()..color = active ? MColors.accent : MColors.borderStrong,
    );
    canvas.drawRect(
      Rect.fromCenter(center: centre, width: knob * 0.3, height: knob * 0.3),
      Paint()..color = active ? MColors.onAccent : MColors.surface,
    );
  }

  @override
  bool shouldRepaint(_StickPainter old) =>
      old.value != value || old.active != active;
}
