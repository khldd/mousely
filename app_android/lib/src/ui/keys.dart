import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mousely_ui/mousely_ui.dart';

/// A square hardware-style key: a legend or icon on a flat panel. Responds
/// on touch-down, like a real button, rather than on release.
class MKey extends StatefulWidget {
  const MKey({
    this.label,
    this.icon,
    this.onTap,
    this.onDown,
    this.onUp,
    this.tint,
    this.filled = false,
    this.semanticLabel,
    this.fontSize = 12,
    this.iconSize = 22,
    this.haptics = true,
    super.key,
  });

  final String? label;
  final IconData? icon;

  /// Fired once per press, on touch-down.
  final VoidCallback? onTap;

  /// For keys held down (gamepad buttons): press and release.
  final VoidCallback? onDown;
  final VoidCallback? onUp;

  /// Legend colour; with [filled], the panel colour.
  final Color? tint;
  final bool filled;
  final String? semanticLabel;
  final double fontSize;
  final double iconSize;
  final bool haptics;

  @override
  State<MKey> createState() => _MKeyState();
}

class _MKeyState extends State<MKey> {
  int? _pointer;

  bool get _pressed => _pointer != null;

  void _down(PointerDownEvent e) {
    if (_pointer != null) return;
    setState(() => _pointer = e.pointer);
    if (widget.haptics) HapticFeedback.lightImpact();
    widget.onDown?.call();
    widget.onTap?.call();
  }

  void _up(PointerEvent e) {
    if (e.pointer != _pointer) return;
    setState(() => _pointer = null);
    widget.onUp?.call();
  }

  @override
  void dispose() {
    if (_pointer != null) widget.onUp?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tint = widget.tint ?? MColors.textSecondary;
    final filled = widget.filled;
    final bg = filled
        ? (_pressed ? Color.lerp(tint, Colors.black, 0.2)! : tint)
        : (_pressed ? MColors.surfaceTop : MColors.surface);
    final fg = filled
        ? MColors.onAccent
        : (_pressed ? MColors.textPrimary : tint);

    return Semantics(
      button: true,
      label: widget.semanticLabel ?? widget.label,
      excludeSemantics: true,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerUp: _up,
        onPointerCancel: _up,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 70),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: MRadius.small,
            border: Border.all(
              color: filled
                  ? bg
                  : _pressed
                  ? tint
                  : MColors.border,
              width: _pressed && !filled ? 1.5 : 1,
            ),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Padding(
              padding: const EdgeInsets.all(MSpace.xs),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.icon != null)
                    Icon(widget.icon, size: widget.iconSize, color: fg),
                  if (widget.icon != null && widget.label != null)
                    const SizedBox(height: MSpace.xs),
                  if (widget.label != null)
                    Text(
                      widget.label!.toUpperCase(),
                      style: MType.button.copyWith(
                        color: fg,
                        fontSize: widget.fontSize,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A screen heading in the instrument style: a coloured square, a title and a
/// monospaced status line.
class PanelHeader extends StatelessWidget {
  const PanelHeader({
    required this.title,
    required this.status,
    this.tint = MColors.accent,
    this.trailing,
    super.key,
  });

  final String title;
  final String status;
  final Color tint;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.only(bottom: MSpace.md),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: MColors.border)),
    ),
    child: Row(
      children: [
        Container(width: 10, height: 10, color: tint),
        const SizedBox(width: MSpace.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title.toUpperCase(), style: MType.title),
              const SizedBox(height: 2),
              Text(status.toUpperCase(), style: MType.readout),
            ],
          ),
        ),
        ?trailing,
      ],
    ),
  );
}
