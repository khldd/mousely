import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

import '../connection.dart';
import '../storage.dart';
import 'theme.dart';

/// The multi-touch trackpad.
///
/// Gestures follow the conventions people already have in their fingers from a
/// laptop trackpad, so nothing has to be learned:
///
/// * one finger drag — move the cursor
/// * one finger tap — left click
/// * two finger tap — right click
/// * three finger tap — middle click
/// * two finger drag — scroll
/// * long press, then drag — hold the left button down and drag
/// * double tap, then drag — the same, for people who learned it that way
class TrackpadSurface extends StatefulWidget {
  const TrackpadSurface({
    required this.link,
    required this.settings,
    super.key,
  });

  final MouselyLink link;
  final AppSettings settings;

  @override
  State<TrackpadSurface> createState() => _TrackpadSurfaceState();
}

class _TrackpadSurfaceState extends State<TrackpadSurface> {
  /// Live touches, keyed by pointer id.
  final Map<int, Offset> _touches = {};

  /// The first finger down in the current gesture. Only its movement drives
  /// the cursor or the scroll, so two fingers do not double the distance.
  int? _primaryPointer;

  /// Where the primary finger landed, used to tell a tap from a drag.
  Offset _primaryStart = Offset.zero;

  /// Highest number of fingers seen during this gesture, which is what decides
  /// which button a tap maps to.
  int _maxFingers = 0;

  /// True once the gesture has travelled far enough to stop being a tap.
  bool _moved = false;

  DateTime? _gestureStart;
  Timer? _longPressTimer;

  /// When the left button is being held down for a drag.
  bool _dragging = false;

  /// Set briefly after a tap so a following press becomes a drag.
  DateTime? _lastTapAt;

  /// Ripple feedback.
  Offset? _ripple;
  Timer? _rippleTimer;

  static const _tapSlop = 12.0;
  static const _tapTimeout = Duration(milliseconds: 320);
  static const _longPressDelay = Duration(milliseconds: 420);
  static const _doubleTapWindow = Duration(milliseconds: 320);

  @override
  void dispose() {
    _longPressTimer?.cancel();
    _rippleTimer?.cancel();
    super.dispose();
  }

  void _haptic([HapticKind kind = HapticKind.light]) {
    if (!widget.settings.haptics) return;
    switch (kind) {
      case HapticKind.light:
        HapticFeedback.lightImpact();
      case HapticKind.medium:
        HapticFeedback.mediumImpact();
      case HapticKind.selection:
        HapticFeedback.selectionClick();
    }
  }

  // -------------------------------------------------------------------------

  void _onDown(PointerDownEvent event) {
    _touches[event.pointer] = event.localPosition;
    if (_primaryPointer == null) {
      _primaryPointer = event.pointer;
      _primaryStart = event.localPosition;
    }
    _maxFingers = _touches.length > _maxFingers ? _touches.length : _maxFingers;

    if (_touches.length == 1) {
      _gestureStart = DateTime.now();
      _moved = false;

      // A press that lands soon after a tap is the "double tap and hold"
      // drag people expect from a laptop trackpad.
      final since = _lastTapAt == null
          ? null
          : DateTime.now().difference(_lastTapAt!);
      if (since != null && since < _doubleTapWindow) {
        _beginDrag();
      } else {
        _longPressTimer = Timer(_longPressDelay, () {
          if (!_moved && _touches.length == 1) _beginDrag();
        });
      }
    } else {
      // A second finger cancels a pending long press.
      _longPressTimer?.cancel();
    }
  }

  void _onMove(PointerMoveEvent event) {
    _touches[event.pointer] = event.localPosition;

    // Only the first finger steers, so multi-finger gestures do not accumulate
    // one delta per finger.
    if (event.pointer != _primaryPointer) return;

    final delta = event.delta;

    // Once the finger has wandered past the slop radius the gesture is a drag,
    // never a tap, and any pending long press is off.
    if (!_moved &&
        (event.localPosition - _primaryStart).distance > _tapSlop) {
      _moved = true;
      _longPressTimer?.cancel();
    }

    if (_touches.length >= 2) {
      // Two fingers scroll. Divided down because a screen-height swipe should
      // be a comfortable page, not a flight through the document.
      final direction = widget.settings.invertScroll ? -1.0 : 1.0;
      widget.link.scroll(
        delta.dx / 14 * direction,
        delta.dy / 14 * direction,
      );
    } else {
      widget.link.move(
        delta.dx * widget.settings.trackpadSensitivity,
        delta.dy * widget.settings.trackpadSensitivity,
      );
    }
  }

  void _onUp(PointerUpEvent event) {
    _touches.remove(event.pointer);
    if (event.pointer == _primaryPointer) _primaryPointer = null;

    // Wait until every finger has left the glass before deciding what happened.
    if (_touches.isNotEmpty) return;

    _longPressTimer?.cancel();

    if (_dragging) {
      _endDrag();
      _resetGesture();
      return;
    }

    final held = _gestureStart == null
        ? Duration.zero
        : DateTime.now().difference(_gestureStart!);

    if (!_moved && held < _tapTimeout && widget.settings.tapToClick) {
      _showRipple(event.localPosition);
      switch (_maxFingers) {
        case 1:
          widget.link.click(proto.MouseButton.left);
          _haptic();
          _lastTapAt = DateTime.now();
        case 2:
          widget.link.click(proto.MouseButton.right);
          _haptic(HapticKind.medium);
        case 3:
          widget.link.click(proto.MouseButton.middle);
          _haptic(HapticKind.medium);
      }
    }

    _resetGesture();
  }

  void _onCancel(PointerCancelEvent event) {
    _touches.remove(event.pointer);
    if (_touches.isEmpty) {
      _longPressTimer?.cancel();
      if (_dragging) _endDrag();
      _resetGesture();
    }
  }

  void _resetGesture() {
    _maxFingers = 0;
    _moved = false;
    _gestureStart = null;
    _primaryPointer = null;
  }

  void _beginDrag() {
    if (_dragging) return;
    _dragging = true;
    widget.link.setButton(proto.MouseButton.left, pressed: true);
    _haptic(HapticKind.medium);
    setState(() {});
  }

  void _endDrag() {
    if (!_dragging) return;
    _dragging = false;
    widget.link.setButton(proto.MouseButton.left, pressed: false);
    _haptic();
    setState(() {});
  }

  void _showRipple(Offset at) {
    setState(() => _ripple = at);
    _rippleTimer?.cancel();
    _rippleTimer = Timer(const Duration(milliseconds: 260), () {
      if (mounted) setState(() => _ripple = null);
    });
  }

  // -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) => Column(
        children: [
          Expanded(
            child: Listener(
              onPointerDown: _onDown,
              onPointerMove: _onMove,
              onPointerUp: _onUp,
              onPointerCancel: _onCancel,
              behavior: HitTestBehavior.opaque,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                decoration: BoxDecoration(
                  color: _dragging
                      ? MouselyTheme.accent.withValues(alpha: 0.10)
                      : MouselyTheme.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: _dragging
                        ? MouselyTheme.accent.withValues(alpha: 0.55)
                        : MouselyTheme.border,
                    width: _dragging ? 1.6 : 1,
                  ),
                ),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: CustomPaint(painter: _TrackpadTexture()),
                    ),
                    if (_ripple != null)
                      Positioned(
                        left: _ripple!.dx - 26,
                        top: _ripple!.dy - 26,
                        child: const _TapRipple(),
                      ),
                    Center(
                      child: AnimatedOpacity(
                        opacity: _dragging ? 1 : 0,
                        duration: const Duration(milliseconds: 140),
                        child: const _DragBadge(),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 14,
                      child: Center(
                        child: Text(
                          _dragging
                              ? 'Drag locked — lift to drop'
                              : 'Tap · two-finger tap · two-finger scroll',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          _buttonBar(context),
        ],
      );

  /// Explicit buttons below the pad, for when a physical click is easier than
  /// a gesture — for example while the other hand is holding a laptop.
  Widget _buttonBar(BuildContext context) => SizedBox(
        height: 62,
        child: Row(
          children: [
            Expanded(
              flex: 3,
              child: _MouseButton(
                label: 'Left',
                onTap: () {
                  widget.link.click(proto.MouseButton.left);
                  _haptic();
                },
                onLongPress: _dragging ? _endDrag : _beginDrag,
                active: _dragging,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: _MouseButton(
                label: 'Middle',
                onTap: () {
                  widget.link.click(proto.MouseButton.middle);
                  _haptic(HapticKind.medium);
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 3,
              child: _MouseButton(
                label: 'Right',
                onTap: () {
                  widget.link.click(proto.MouseButton.right);
                  _haptic(HapticKind.medium);
                },
              ),
            ),
          ],
        ),
      );
}

enum HapticKind { light, medium, selection }

class _MouseButton extends StatefulWidget {
  const _MouseButton({
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.active = false,
  });

  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool active;

  @override
  State<_MouseButton> createState() => _MouseButtonState();
}

class _MouseButtonState extends State<_MouseButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 90),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: widget.active
                ? MouselyTheme.accent.withValues(alpha: 0.18)
                : _pressed
                    ? MouselyTheme.surfaceHigh
                    : MouselyTheme.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: widget.active
                  ? MouselyTheme.accent.withValues(alpha: 0.6)
                  : MouselyTheme.border,
            ),
          ),
          child: Text(
            widget.label,
            style: TextStyle(
              color: widget.active
                  ? MouselyTheme.accent
                  : MouselyTheme.textSecondary,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
}

class _DragBadge extends StatelessWidget {
  const _DragBadge();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: MouselyTheme.accent.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(999),
          border:
              Border.all(color: MouselyTheme.accent.withValues(alpha: 0.5)),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.pan_tool_alt_outlined,
                size: 15, color: MouselyTheme.accent),
            SizedBox(width: 7),
            Text('Dragging',
                style: TextStyle(
                  color: MouselyTheme.accent,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                )),
          ],
        ),
      );
}

class _TapRipple extends StatefulWidget {
  const _TapRipple();

  @override
  State<_TapRipple> createState() => _TapRippleState();
}

class _TapRippleState extends State<_TapRipple>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  )..forward();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final t = Curves.easeOut.transform(_controller.value);
          return Opacity(
            opacity: 1 - t,
            child: Transform.scale(
              scale: 0.4 + t * 0.9,
              child: Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: MouselyTheme.accent.withValues(alpha: 0.8),
                    width: 2,
                  ),
                ),
              ),
            ),
          );
        },
      );
}

/// A very faint dot grid, so the pad reads as a distinct physical surface
/// rather than empty space.
class _TrackpadTexture extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.white.withValues(alpha: 0.028);
    const spacing = 26.0;
    for (var y = spacing; y < size.height; y += spacing) {
      for (var x = spacing; x < size.width; x += spacing) {
        canvas.drawCircle(Offset(x, y), 1.2, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_TrackpadTexture oldDelegate) => false;
}
