import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;
import 'package:mousely_ui/mousely_ui.dart';

import '../connection.dart';
import '../gestures/gesture_engine.dart';
import '../storage.dart';

/// Human names for gesture actions, as the trackpad announces them.
(String, IconData) describeAction(
  proto.GestureAction action,
) => switch (action) {
  proto.GestureAction.taskView => ('Task view', Icons.view_carousel_sharp),
  proto.GestureAction.showDesktop => ('Desktop', Icons.desktop_windows_sharp),
  proto.GestureAction.previousDesktop => ('Previous desktop', Icons.west_sharp),
  proto.GestureAction.nextDesktop => ('Next desktop', Icons.east_sharp),
  proto.GestureAction.notifications => (
    'Notifications',
    Icons.notifications_sharp,
  ),
  proto.GestureAction.quickSettings => ('Quick settings', Icons.tune_sharp),
  proto.GestureAction.back => ('Back', Icons.arrow_back_sharp),
  proto.GestureAction.forward => ('Forward', Icons.arrow_forward_sharp),
  proto.GestureAction.snapLeft => ('Snap left', Icons.vertical_split_sharp),
  proto.GestureAction.snapRight => ('Snap right', Icons.vertical_split_sharp),
  proto.GestureAction.maximize => ('Maximise', Icons.open_in_full_sharp),
  proto.GestureAction.minimize => ('Minimise', Icons.minimize_sharp),
  proto.GestureAction.playPause => ('Play / pause', Icons.play_arrow_sharp),
  proto.GestureAction.switcherOpen ||
  proto.GestureAction.switcherNext ||
  proto.GestureAction.switcherPrevious ||
  proto.GestureAction.switcherClose ||
  proto.GestureAction.switcherCancel => ('Switch apps', Icons.swap_horiz_sharp),
};

/// The trackpad: a touch surface feeding the [GestureEngine], drawing what
/// the fingers are doing, and the three mouse buttons.
class TrackpadSurface extends StatefulWidget {
  const TrackpadSurface({
    required this.link,
    required this.settings,
    this.buttonsBeside = false,
    super.key,
  });

  final MouselyLink link;
  final AppSettings settings;

  /// Put the mouse buttons in a column beside the pad (landscape) instead of
  /// a row beneath it.
  final bool buttonsBeside;

  @override
  State<TrackpadSurface> createState() => TrackpadSurfaceState();
}

class TrackpadSurfaceState extends State<TrackpadSurface>
    with SingleTickerProviderStateMixin
    implements GestureSink {
  late final GestureEngine engine = GestureEngine(sink: this)
    ..onChanged = _repaint.notify;

  final _repaint = _Notifier();
  final List<_Ripple> _ripples = [];

  /// Created on the first tap, so a pad that is never tapped never ticks.
  Ticker? _rippleTicker;

  /// The action a swipe just triggered, shown briefly over the pad.
  (String, IconData)? _announcement;
  Timer? _announcementTimer;

  /// Held by the Left button's long press, for one-handed dragging.
  bool _leftLatched = false;

  final _padKey = GlobalKey();

  MouselyLink get link => widget.link;
  AppSettings get settings => widget.settings;

  @override
  void initState() {
    super.initState();
    settings.applyTo(engine.config);
    link.addListener(_onLinkChanged);
  }

  @override
  void didUpdateWidget(TrackpadSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    settings.applyTo(engine.config);
  }

  /// Settings were edited while the pad is alive.
  void reloadSettings() => settings.applyTo(engine.config);

  @override
  void dispose() {
    link.removeListener(_onLinkChanged);
    engine.reset();
    _rippleTicker?.dispose();
    _announcementTimer?.cancel();
    _repaint.dispose();
    _excludeSystemGestures(null);
    super.dispose();
  }

  void _onLinkChanged() {
    // Never leave a button held or the app switcher open across a dropout.
    if (!link.connected) {
      engine.reset();
      if (_leftLatched && mounted) setState(() => _leftLatched = false);
    }
  }

  // -------------------------------------------------------------------------
  // GestureSink: recognised gestures go to the PC
  // -------------------------------------------------------------------------

  @override
  void move(double dx, double dy, Duration at) => link.move(dx, dy, at: at);

  @override
  void scroll(double dx, double dy, Duration at) => link.scroll(dx, dy, at: at);

  @override
  void click(proto.MouseButton button) => link.click(button);

  @override
  void button(proto.MouseButton button, {required bool pressed}) =>
      link.setButton(button, pressed: pressed);

  @override
  void zoom(double notches) => link.zoom(notches);

  @override
  void action(proto.GestureAction action) => link.gesture(action);

  @override
  void feedback(GestureFeedback feedback) {
    _haptic(feedback.kind);
    switch (feedback.kind) {
      case FeedbackKind.tap:
        _ripple(feedback.position, feedback.fingers);
      case FeedbackKind.swipeAction:
        final action = feedback.action;
        if (action != null) _announce(describeAction(action));
      case FeedbackKind.dragStart:
      case FeedbackKind.dragLocked:
      case FeedbackKind.dragEnd:
        if (mounted) setState(() {});
      case FeedbackKind.scrollStart:
      case FeedbackKind.pinchStart:
      case FeedbackKind.swipeStep:
      case FeedbackKind.momentumStop:
        break;
    }
  }

  void _haptic(FeedbackKind kind) {
    if (!settings.haptics) return;
    switch (kind) {
      case FeedbackKind.tap:
      case FeedbackKind.dragEnd:
        HapticFeedback.lightImpact();
      case FeedbackKind.dragStart:
      case FeedbackKind.swipeAction:
        HapticFeedback.mediumImpact();
      case FeedbackKind.dragLocked:
      case FeedbackKind.swipeStep:
      case FeedbackKind.momentumStop:
      case FeedbackKind.pinchStart:
        HapticFeedback.selectionClick();
      case FeedbackKind.scrollStart:
        break;
    }
  }

  void _ripple(Offset at, int fingers) {
    _ripples.add(_Ripple(at, fingers));
    final ticker = _rippleTicker ??= createTicker(_onRippleTick);
    if (!ticker.isActive) ticker.start();
  }

  void _onRippleTick(Duration _) {
    final now = DateTime.now();
    _ripples.removeWhere((r) => now.difference(r.born) > _Ripple.life);
    if (_ripples.isEmpty) _rippleTicker?.stop();
    _repaint.notify();
  }

  void _announce((String, IconData) what) {
    _announcementTimer?.cancel();
    setState(() => _announcement = what);
    _announcementTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _announcement = null);
    });
  }

  // -------------------------------------------------------------------------
  // Touch input
  // -------------------------------------------------------------------------

  /// Contact radius in logical pixels, for palm rejection. Despite its name,
  /// Flutter fills `radiusMajor` on Android with `MotionEvent.getToolMajor`,
  /// which is the contact's full length, not its radius; halve it. Some
  /// devices report 0, which simply means "no palm information".
  double _radius(PointerEvent e) => e.radiusMajor / 2;

  void _onDown(PointerDownEvent e) {
    if (e.kind == PointerDeviceKind.mouse) return;
    engine.down(e.pointer, e.localPosition, e.timeStamp, radius: _radius(e));
  }

  void _onMove(PointerMoveEvent e) =>
      engine.move(e.pointer, e.localPosition, e.timeStamp, radius: _radius(e));

  void _onUp(PointerUpEvent e) => engine.up(e.pointer, e.timeStamp);

  void _onCancel(PointerCancelEvent e) => engine.cancel(e.pointer);

  /// Asks Android not to treat swipes from the pad's edges as "back".
  void _excludeSystemGestures(Rect? rect) {
    unawaited(
      const MethodChannel('mousely/net')
          .invokeMethod<void>('excludeGestures', {
            if (rect != null) ...{
              'left': rect.left,
              'top': rect.top,
              'right': rect.right,
              'bottom': rect.bottom,
            },
          })
          .catchError((Object _) {}),
    );
  }

  Rect? _excludedRect;

  void _updateExclusion() {
    final box = _padKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final topLeft = box.localToGlobal(Offset.zero) * ratio;
    final rect = topLeft & (box.size * ratio);
    if (rect == _excludedRect) return;
    _excludedRect = rect;
    _excludeSystemGestures(rect);
  }

  // -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final pad = _pad(context);
    final buttons = _ButtonBar(
      vertical: widget.buttonsBeside,
      latched: _leftLatched,
      onClick: (b) {
        if (settings.haptics) HapticFeedback.lightImpact();
        if (b == proto.MouseButton.left && _leftLatched) {
          setState(() => _leftLatched = false);
          link.setButton(proto.MouseButton.left, pressed: false);
          return;
        }
        link.click(b);
      },
      onLatchLeft: () {
        if (settings.haptics) HapticFeedback.mediumImpact();
        setState(() => _leftLatched = !_leftLatched);
        link.setButton(proto.MouseButton.left, pressed: _leftLatched);
      },
    );

    return widget.buttonsBeside
        ? Row(
            children: [
              Expanded(child: pad),
              const SizedBox(width: MSpace.md),
              SizedBox(width: 92, child: buttons),
            ],
          )
        : Column(
            children: [
              Expanded(child: pad),
              const SizedBox(height: MSpace.md),
              SizedBox(height: 64, child: buttons),
            ],
          );
  }

  Widget _pad(BuildContext context) {
    final phase = engine.phase;
    final dragging =
        phase == GesturePhase.dragging ||
        phase == GesturePhase.dragLocked ||
        engine.dragArmed ||
        _leftLatched;

    return LayoutBuilder(
      builder: (context, constraints) {
        engine.padSize = constraints.biggest;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _updateExclusion();
        });

        return Semantics(
          label:
              'Trackpad. Move one finger to move the pointer, tap to click, '
              'two fingers to scroll.',
          child: AnimatedContainer(
            key: _padKey,
            duration: MMotion.medium,
            curve: MMotion.standard,
            decoration: BoxDecoration(
              color: dragging
                  ? Color.alphaBlend(
                      MColors.accent.withValues(alpha: 0.06),
                      MColors.surface,
                    )
                  : MColors.surface,
              borderRadius: MRadius.extraLarge,
              border: Border.all(
                color: dragging
                    ? MColors.accent.withValues(alpha: 0.55)
                    : MColors.border,
                width: dragging ? 1.5 : 1,
              ),
            ),
            child: ClipRRect(
              borderRadius: MRadius.extraLarge,
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: _onDown,
                onPointerMove: _onMove,
                onPointerUp: _onUp,
                onPointerCancel: _onCancel,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const RepaintBoundary(
                      child: CustomPaint(painter: _GridPainter()),
                    ),
                    RepaintBoundary(
                      child: CustomPaint(
                        painter: _TouchPainter(
                          engine: engine,
                          ripples: _ripples,
                          repaint: _repaint,
                        ),
                      ),
                    ),
                    Positioned(
                      top: MSpace.md,
                      left: 0,
                      right: 0,
                      child: Center(child: _statusChip(phase)),
                    ),
                    Positioned(
                      bottom: MSpace.md,
                      left: MSpace.lg,
                      right: MSpace.lg,
                      child: IgnorePointer(
                        child: AnimatedOpacity(
                          opacity: engine.touches.isEmpty && !dragging ? 1 : 0,
                          duration: MMotion.slow,
                          child: Text(
                            'Tap to click · two fingers to scroll or zoom · '
                            'three or four to switch',
                            textAlign: TextAlign.center,
                            style: MType.caption.copyWith(
                              color: MColors.textMuted.withValues(alpha: 0.7),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _statusChip(GesturePhase phase) {
    final announcement = _announcement;
    final (String, IconData)? chip =
        announcement ??
        switch (phase) {
          GesturePhase.dragLocked => (
            'Holding — tap to drop',
            Icons.pan_tool_sharp,
          ),
          GesturePhase.dragging => ('Dragging', Icons.pan_tool_sharp),
          _ when engine.dragArmed => ('Move to drag', Icons.pan_tool_alt_sharp),
          _ when _leftLatched => (
            'Left button held — tap Left to release',
            Icons.pan_tool_sharp,
          ),
          _ => null,
        };

    return IgnorePointer(
      child: AnimatedSwitcher(
        duration: MMotion.medium,
        switchInCurve: MMotion.bounce,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(scale: animation, child: child),
        ),
        child: chip == null
            ? const SizedBox.shrink()
            : Semantics(
                liveRegion: true,
                key: ValueKey(chip.$1),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: MSpace.md,
                    vertical: MSpace.sm - 2,
                  ),
                  decoration: BoxDecoration(
                    color: MColors.surfaceTop,
                    borderRadius: MRadius.pill,
                    border: Border.all(
                      color: MColors.accent.withValues(alpha: 0.4),
                    ),
                    boxShadow: MElevation.floating,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(chip.$2, size: 16, color: MColors.accent),
                      const SizedBox(width: MSpace.sm - 2),
                      Text(
                        chip.$1,
                        style: MType.bodyStrong.copyWith(fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Painting
// ---------------------------------------------------------------------------

class _Notifier extends ChangeNotifier {
  void notify() => notifyListeners();
}

class _Ripple {
  _Ripple(this.at, this.fingers);
  final Offset at;
  final int fingers;
  final DateTime born = DateTime.now();
  static const life = Duration(milliseconds: 380);
}

/// A measurement grid: fine lines every 22 px, stronger every fourth.
/// Painted once.
class _GridPainter extends CustomPainter {
  const _GridPainter();

  static final _minor = Paint()
    ..color = MColors.grid
    ..strokeWidth = 1;
  static final _major = Paint()
    ..color = MColors.border
    ..strokeWidth = 1;

  @override
  void paint(Canvas canvas, Size size) {
    const gap = 22.0;
    var i = 0;
    for (var x = gap; x < size.width; x += gap) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        ++i % 4 == 0 ? _major : _minor,
      );
    }
    i = 0;
    for (var y = gap; y < size.height; y += gap) {
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        ++i % 4 == 0 ? _major : _minor,
      );
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => false;
}

class _TouchPainter extends CustomPainter {
  _TouchPainter({
    required this.engine,
    required this.ripples,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final GestureEngine engine;
  final List<_Ripple> ripples;

  static final _ring = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2
    ..color = MColors.accent;
  static final _fill = Paint()..color = MColors.accent.withValues(alpha: 0.14);
  static final _cross = Paint()
    ..color = MColors.accent.withValues(alpha: 0.35)
    ..strokeWidth = 1;
  static final _ignored = Paint()
    ..color = MColors.textMuted.withValues(alpha: 0.18);
  static final _rail = Paint()
    ..color = MColors.accent.withValues(alpha: 0.5)
    ..strokeCap = StrokeCap.butt
    ..strokeWidth = 4;
  static final _pinch = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2
    ..color = MColors.accent.withValues(alpha: 0.35);

  @override
  void paint(Canvas canvas, Size size) {
    final touches = engine.touches.toList();
    final active = touches.where((t) => t.active).toList();

    // Ignored contacts (palms, resting thumbs) are shown, dimly, so it is
    // clear why they are not doing anything.
    for (final t in touches.where((t) => !t.active)) {
      canvas.drawRect(
        Rect.fromCenter(center: t.position, width: 52, height: 52),
        _ignored,
      );
    }

    for (final t in active) {
      // A crosshair through the whole pad, and a square on the finger.
      final p = t.position;
      canvas
        ..drawLine(Offset(p.dx, 0), Offset(p.dx, size.height), _cross)
        ..drawLine(Offset(0, p.dy), Offset(size.width, p.dy), _cross);
      final box = Rect.fromCenter(center: p, width: 44, height: 44);
      canvas
        ..drawRect(box, _fill)
        ..drawRect(box, _ring)
        ..drawRect(
          Rect.fromCenter(center: p, width: 6, height: 6),
          Paint()..color = MColors.accent,
        );
    }

    if (active.length >= 2) {
      var c = Offset.zero;
      for (final t in active) {
        c += t.position;
      }
      c /= active.length.toDouble();

      switch (engine.phase) {
        case GesturePhase.scrolling:
          // Rails along the edges, like a scrollbar coming alive.
          canvas.drawLine(
            Offset(size.width - 8, c.dy - 28),
            Offset(size.width - 8, c.dy + 28),
            _rail,
          );
          canvas.drawLine(
            Offset(c.dx - 28, size.height - 8),
            Offset(c.dx + 28, size.height - 8),
            _rail,
          );
        case GesturePhase.pinching:
          var spread = 0.0;
          for (final t in active) {
            spread = math.max(spread, (t.position - c).distance);
          }
          canvas.drawRect(
            Rect.fromCenter(center: c, width: spread * 2, height: spread * 2),
            _pinch,
          );
        case GesturePhase.swiping:
          _arrow(canvas, c, engine.swipeDirection);
        default:
          break;
      }
    }

    final now = DateTime.now();
    for (final r in ripples) {
      final t =
          (now.difference(r.born).inMicroseconds / _Ripple.life.inMicroseconds)
              .clamp(0.0, 1.0);
      final eased = Curves.easeOutCubic.transform(t);
      final side = 2 * (14 + 34 * eased + (r.fingers - 1) * 8 * eased);
      canvas.drawRect(
        Rect.fromCenter(center: r.at, width: side, height: side),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5 * (1 - t) + 0.5
          ..color = MColors.accent.withValues(alpha: 0.6 * (1 - t)),
      );
    }
  }

  void _arrow(Canvas canvas, Offset at, Offset direction) {
    if (direction == Offset.zero) return;
    final paint = Paint()
      ..color = MColors.accent
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.square
      ..style = PaintingStyle.stroke;
    final tip = at + direction * 70;
    canvas.drawLine(at + direction * 20, tip, paint);
    final normal = Offset(-direction.dy, direction.dx);
    canvas.drawLine(tip, tip - direction * 16 + normal * 12, paint);
    canvas.drawLine(tip, tip - direction * 16 - normal * 12, paint);
  }

  @override
  bool shouldRepaint(_TouchPainter old) => false;
}

// ---------------------------------------------------------------------------
// Buttons
// ---------------------------------------------------------------------------

class _ButtonBar extends StatelessWidget {
  const _ButtonBar({
    required this.vertical,
    required this.latched,
    required this.onClick,
    required this.onLatchLeft,
  });

  final bool vertical;
  final bool latched;
  final ValueChanged<proto.MouseButton> onClick;
  final VoidCallback onLatchLeft;

  @override
  Widget build(BuildContext context) {
    final children = [
      Expanded(
        flex: 3,
        child: _MouseButton(
          label: latched ? 'Release' : 'Left',
          active: latched,
          onTap: () => onClick(proto.MouseButton.left),
          onLongPress: onLatchLeft,
          hint: 'Long-press to hold for dragging',
        ),
      ),
      const SizedBox(width: MSpace.sm, height: MSpace.sm),
      Expanded(
        flex: 2,
        child: _MouseButton(
          label: 'Middle',
          compact: true,
          onTap: () => onClick(proto.MouseButton.middle),
        ),
      ),
      const SizedBox(width: MSpace.sm, height: MSpace.sm),
      Expanded(
        flex: 3,
        child: _MouseButton(
          label: 'Right',
          onTap: () => onClick(proto.MouseButton.right),
        ),
      ),
    ];
    return vertical ? Column(children: children) : Row(children: children);
  }
}

class _MouseButton extends StatelessWidget {
  const _MouseButton({
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.active = false,
    this.compact = false,
    this.hint,
  });

  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool active;
  final bool compact;
  final String? hint;

  @override
  Widget build(BuildContext context) => Semantics(
    hint: hint,
    child: MPressable(
      onTap: onTap,
      onLongPress: onLongPress,
      haptic: false,
      semanticLabel: '$label mouse button',
      child: AnimatedContainer(
        duration: MMotion.fast,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? MColors.accentSoft : MColors.surface,
          borderRadius: MRadius.large,
          border: Border.all(
            color: active
                ? MColors.accent.withValues(alpha: 0.6)
                : MColors.border,
          ),
        ),
        child: Text(
          label.toUpperCase(),
          style: MType.button.copyWith(
            fontSize: compact ? 13 : 14,
            color: active ? MColors.accent : MColors.textSecondary,
          ),
        ),
      ),
    ),
  );
}
