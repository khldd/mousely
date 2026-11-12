import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

import '../input_engine.dart';
import '../window_control.dart';

/// Draws the digital pointer on top of everything else on screen.
///
/// The window hosting this is stretched over the whole virtual desktop, made
/// click-through and always-on-top, so this paints over slides without
/// intercepting a single click. The cursor is sampled every frame rather than
/// driven by the network, which keeps the mark glued to the pointer even when
/// Wi-Fi stutters.
///
/// Transparency comes from a layered window with a colour key rather than
/// per-pixel alpha, which constrains how this can paint: only pixels *exactly*
/// [WindowControl.transparentKey] vanish. Soft gradients fading towards the key
/// colour would show up as an opaque dark smear, so every mark here is drawn in
/// solid colour with hard edges.
class PointerOverlay extends StatefulWidget {
  const PointerOverlay({
    required this.engine,
    required this.style,
    required this.size,
    super.key,
  });

  final InputEngine engine;
  final proto.PointerStyle style;

  /// 0.0–1.0 from the phone's size slider.
  final double size;

  @override
  State<PointerOverlay> createState() => _PointerOverlayState();
}

class _PointerOverlayState extends State<PointerOverlay>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onFrame)..start();

  /// Drives the painter directly. Moving the pointer repaints one layer; it
  /// never rebuilds a widget.
  final ValueNotifier<Offset> _cursor = ValueNotifier(Offset.zero);
  late final ({int left, int top, int width, int height}) _screen =
      widget.engine.virtualScreen;

  @override
  void dispose() {
    _ticker.dispose();
    _cursor.dispose();
    super.dispose();
  }

  void _onFrame(Duration _) {
    final position = widget.engine.cursorPosition;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    // Physical screen pixels divided by the display scale gives the logical
    // coordinates Flutter paints in.
    _cursor.value = Offset(
      (position.x - _screen.left) / ratio,
      (position.y - _screen.top) / ratio,
    );
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          painter: _PointerPainter(
            cursor: _cursor,
            style: widget.style,
            radius: _radiusFor(widget.style),
          ),
          size: Size.infinite,
        ),
      );

  double _radiusFor(proto.PointerStyle style) {
    final t = widget.size.clamp(0.0, 1.0);
    return switch (style) {
      proto.PointerStyle.dot => 7 + t * 15,
      proto.PointerStyle.ring => 20 + t * 44,
      proto.PointerStyle.spotlight => 80 + t * 190,
    };
  }
}

class _PointerPainter extends CustomPainter {
  _PointerPainter({
    required this.cursor,
    required this.style,
    required this.radius,
  }) : super(repaint: cursor);

  final ValueListenable<Offset> cursor;
  final proto.PointerStyle style;
  final double radius;

  /// Exactly the colour the layered window keys out.
  static const _clear = Color(0xFF000000);

  /// One step off the key colour, so it survives as a real, dimmed pixel.
  static const _dim = Color(0xFF010101);

  static const _laser = Color(0xFFFF2D46);
  static const _laserCore = Color(0xFFFFE3E6);
  static const _laserHalo = Color(0xFF7A1622);

  // Created once, not per frame.
  static final _haloFill = Paint()..color = _laserHalo;
  static final _laserFill = Paint()..color = _laser;
  static final _coreFill = Paint()..color = _laserCore;
  static final _dimFill = Paint()..color = _dim;
  static final _holeFill = Paint()
    ..color = _clear
    ..blendMode = BlendMode.src;
  static final _ringStroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 5
    ..color = _laser;
  static final _ringHaloStroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2
    ..color = _laserHalo;
  static final _edgeStroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2
    ..color = _laser;

  @override
  void paint(Canvas canvas, Size size) {
    final at = cursor.value;
    switch (style) {
      case proto.PointerStyle.dot:
        _paintDot(canvas, at);
      case proto.PointerStyle.ring:
        _paintRing(canvas, at);
      case proto.PointerStyle.spotlight:
        _paintSpotlight(canvas, size, at);
    }
  }

  /// A laser dot: a solid dark-red halo, a saturated body, and a hot core.
  /// Three flat bands stand in for the glow a gradient would have given us.
  void _paintDot(Canvas canvas, Offset at) {
    canvas.drawCircle(at, radius * 1.7, _haloFill);
    canvas.drawCircle(at, radius, _laserFill);
    canvas.drawCircle(at, radius * 0.42, _coreFill);
  }

  /// A hollow ring for circling a region without covering it. The middle is
  /// painted in the key colour, so the content underneath stays visible.
  void _paintRing(Canvas canvas, Offset at) {
    canvas.drawCircle(at, radius, _ringStroke);
    canvas.drawCircle(at, radius + 4, _ringHaloStroke);
  }

  /// Dims the whole desktop except a circle around the cursor.
  ///
  /// The dimming is a near-black fill carried by the window's global alpha; the
  /// hole is punched in the exact key colour, which the compositor drops
  /// entirely. `BlendMode.src` replaces rather than blends, so the hole really
  /// is the key colour rather than something near it.
  void _paintSpotlight(Canvas canvas, Size size, Offset at) {
    canvas.drawRect(Offset.zero & size, _dimFill);
    canvas.drawCircle(at, radius, _holeFill);
    canvas.drawCircle(at, radius, _edgeStroke);
  }

  @override
  bool shouldRepaint(_PointerPainter old) =>
      old.cursor != cursor || old.style != style || old.radius != radius;
}
