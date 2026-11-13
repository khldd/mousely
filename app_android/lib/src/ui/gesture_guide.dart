import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mousely_ui/mousely_ui.dart';

/// One gesture, as the guide animates it.
class _Demo {
  const _Demo(this.title, this.detail, this.fingers, this.path);

  final String title;
  final String detail;
  final int fingers;

  /// Where the fingers are at time t (0..1), in a unit square, plus whether
  /// they are touching. Fingers are laid out side by side around this point.
  final ({Offset at, bool down, double spread}) Function(double t) path;
}

({Offset at, bool down, double spread}) _tap(double t) =>
    (at: const Offset(0.5, 0.5), down: t > 0.35 && t < 0.5, spread: 1);

({Offset at, bool down, double spread}) Function(double) _swipe(Offset dir) =>
    (t) {
      final p = Curves.easeInOutCubic.transform(((t - 0.2) / 0.6).clamp(0, 1));
      return (
        at: const Offset(0.5, 0.5) - dir * 0.25 + dir * 0.5 * p,
        down: t > 0.15 && t < 0.85,
        spread: 1,
      );
    };

final _demos = <_Demo>[
  _Demo('Move', 'One finger moves the pointer.', 1, (t) {
    final a = t * math.pi * 2;
    return (
      at: Offset(0.5 + math.cos(a) * 0.22, 0.5 + math.sin(a * 2) * 0.12),
      down: true,
      spread: 1,
    );
  }),
  const _Demo('Click', 'Tap with one finger.', 1, _tap),
  const _Demo('Right click', 'Tap with two fingers.', 2, _tap),
  const _Demo('Middle click', 'Tap with three fingers.', 3, _tap),
  _Demo(
    'Scroll',
    'Two fingers up or down. Flick to coast; touch to stop.',
    2,
    _swipe(const Offset(0, 1)),
  ),
  _Demo('Zoom', 'Spread or pinch two fingers.', 2, (t) {
    final s =
        0.6 +
        0.9 * Curves.easeInOut.transform((math.sin(t * math.pi * 2) + 1) / 2);
    return (at: const Offset(0.5, 0.5), down: true, spread: s);
  }),
  _Demo('Drag', 'Rest a finger until it buzzes, then move it.', 1, (t) {
    final p = Curves.easeInOutCubic.transform(((t - 0.45) / 0.4).clamp(0, 1));
    return (
      at: Offset(0.3 + 0.4 * p, 0.55),
      down: t > 0.1 && t < 0.9,
      spread: 1,
    );
  }),
  _Demo('Task view', 'Three fingers up.', 3, _swipe(const Offset(0, -1))),
  _Demo('Show desktop', 'Three fingers down.', 3, _swipe(const Offset(0, 1))),
  _Demo(
    'Switch apps',
    'Three fingers sideways, and keep sliding to pick a window.',
    3,
    _swipe(const Offset(1, 0)),
  ),
  _Demo(
    'Switch desktops',
    'Four fingers sideways.',
    4,
    _swipe(const Offset(-1, 0)),
  ),
  const _Demo('Notifications', 'Tap with four fingers.', 4, _tap),
];

/// An animated tour of every gesture. Shown once, the first time the
/// trackpad opens, and any time from Settings.
class GestureGuideScreen extends StatefulWidget {
  const GestureGuideScreen({super.key});

  @override
  State<GestureGuideScreen> createState() => _GestureGuideScreenState();
}

class _GestureGuideScreenState extends State<GestureGuideScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  )..repeat();

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final columns = width >= 900
        ? 4
        : width >= 560
        ? 3
        : 2;
    // Room for the animation plus a title and three lines of text at the
    // user's chosen text size.
    final text = MediaQuery.textScalerOf(context).scale(1);

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            toolbarHeight: 64,
            backgroundColor: MColors.background,
            surfaceTintColor: Colors.transparent,
            title: Text('GESTURES', style: MType.headline),
            bottom: const PreferredSize(
              preferredSize: Size.fromHeight(1),
              child: Divider(),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: MSpace.lg)),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              MSpace.lg,
              0,
              MSpace.lg,
              MSpace.md,
            ),
            sliver: SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisSpacing: MSpace.md,
                crossAxisSpacing: MSpace.md,
                mainAxisExtent: 110 + 96 * text,
              ),
              itemCount: _demos.length,
              itemBuilder: (context, i) =>
                  _DemoCard(demo: _demos[i], clock: _clock),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              MSpace.lg,
              MSpace.md,
              MSpace.lg,
              MSpace.huge,
            ),
            sliver: SliverToBoxAdapter(
              child: Column(
                children: [
                  const Text(
                    'Change what each gesture does in Settings.',
                    style: MType.caption,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: MSpace.lg),
                  MButton(
                    label: 'Got it',
                    kind: MButtonKind.primary,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DemoCard extends StatelessWidget {
  const _DemoCard({required this.demo, required this.clock});

  final _Demo demo;
  final Animation<double> clock;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '${demo.title}. ${demo.detail}',
    excludeSemantics: true,
    child: MCard(
      padding: const EdgeInsets.all(MSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Container(
              decoration: const BoxDecoration(
                color: MColors.surfaceHigh,
                borderRadius: MRadius.medium,
              ),
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _DemoPainter(demo, clock),
                  size: Size.infinite,
                ),
              ),
            ),
          ),
          const SizedBox(height: MSpace.md),
          Text(demo.title, style: MType.bodyStrong),
          const SizedBox(height: MSpace.xxs),
          Text(
            demo.detail,
            style: MType.caption,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    ),
  );
}

class _DemoPainter extends CustomPainter {
  _DemoPainter(this.demo, this.clock) : super(repaint: clock);

  final _Demo demo;
  final Animation<double> clock;

  @override
  void paint(Canvas canvas, Size size) {
    final frame = demo.path(clock.value);
    final center = Offset(frame.at.dx * size.width, frame.at.dy * size.height);
    final gap = 18.0 * frame.spread;
    final first = -(demo.fingers - 1) / 2;

    for (var i = 0; i < demo.fingers; i++) {
      final p = center + Offset((first + i) * gap, 0);
      if (frame.down) {
        canvas.drawRect(
          Rect.fromCenter(center: p, width: 30, height: 30),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = MColors.accent,
        );
      }
      canvas.drawRect(
        Rect.fromCenter(center: p, width: 12, height: 12),
        Paint()
          ..color = frame.down
              ? MColors.accent
              : MColors.textMuted.withValues(alpha: 0.5),
      );
    }
  }

  @override
  bool shouldRepaint(_DemoPainter old) => old.demo != demo;
}
