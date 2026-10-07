import 'package:flutter/material.dart';

/// Shared visual language for the phone app.
///
/// Dark throughout and deliberately low-contrast at the edges: this is held in
/// a darkened room during a talk, and a bright screen in your hand is both
/// distracting to the audience and blinding to you.
abstract final class MouselyTheme {
  static const background = Color(0xFF0B0E13);
  static const surface = Color(0xFF151A22);
  static const surfaceHigh = Color(0xFF1E242F);
  static const border = Color(0xFF272E3B);

  static const accent = Color(0xFF6C8CFF);
  static const good = Color(0xFF3ECF8E);
  static const warn = Color(0xFFFFB020);
  static const bad = Color(0xFFFF5A5F);
  static const laser = Color(0xFFFF2D46);

  static const textPrimary = Color(0xFFEDF1F8);
  static const textSecondary = Color(0xFF9AA4B6);
  static const textMuted = Color(0xFF6B7688);

  static ThemeData get dark => ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: background,
        colorScheme: const ColorScheme.dark(
          surface: background,
          primary: accent,
          secondary: accent,
          error: bad,
        ),
        textTheme: const TextTheme(
          headlineMedium: TextStyle(
            color: textPrimary,
            fontSize: 24,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
          ),
          headlineSmall: TextStyle(
            color: textPrimary,
            fontSize: 19,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.2,
          ),
          titleMedium: TextStyle(
            color: textPrimary,
            fontSize: 15.5,
            fontWeight: FontWeight.w600,
          ),
          bodyMedium: TextStyle(color: textSecondary, fontSize: 14),
          bodySmall: TextStyle(color: textMuted, fontSize: 12.5),
          labelLarge: TextStyle(
            color: textMuted,
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.9,
          ),
        ),
        sliderTheme: const SliderThemeData(
          activeTrackColor: accent,
          inactiveTrackColor: surfaceHigh,
          thumbColor: accent,
          trackHeight: 4,
        ),
        switchTheme: SwitchThemeData(
          thumbColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? Colors.white : textMuted,
          ),
          trackColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? accent : surfaceHigh,
          ),
        ),
      );
}

/// A large, comfortable control designed to be hit without looking — the user
/// is facing an audience, not their phone.
class MouselyButton extends StatefulWidget {
  const MouselyButton({
    required this.onPressed,
    this.icon,
    this.label,
    this.active = false,
    this.accent,
    this.height = 64,
    this.compact = false,
    super.key,
  });

  final VoidCallback onPressed;
  final IconData? icon;
  final String? label;
  final bool active;
  final Color? accent;
  final double height;
  final bool compact;

  @override
  State<MouselyButton> createState() => _MouselyButtonState();
}

class _MouselyButtonState extends State<MouselyButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final tint = widget.accent ?? MouselyTheme.accent;

    return GestureDetector(
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onPressed,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        height: widget.height,
        transform: Matrix4.identity()..scaleByDouble(
            _pressed ? 0.97 : 1.0, _pressed ? 0.97 : 1.0, 1, 1),
        transformAlignment: Alignment.center,
        decoration: BoxDecoration(
          color: widget.active
              ? tint.withValues(alpha: 0.18)
              : _pressed
                  ? MouselyTheme.surfaceHigh
                  : MouselyTheme.surface,
          borderRadius: BorderRadius.circular(widget.compact ? 12 : 16),
          border: Border.all(
            color: widget.active
                ? tint.withValues(alpha: 0.65)
                : MouselyTheme.border,
            width: widget.active ? 1.5 : 1,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (widget.icon != null)
              Icon(
                widget.icon,
                size: widget.compact ? 18 : 22,
                color: widget.active ? tint : MouselyTheme.textSecondary,
              ),
            if (widget.icon != null && widget.label != null)
              const SizedBox(width: 9),
            if (widget.label != null)
              Flexible(
                child: Text(
                  widget.label!,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: widget.active ? tint : MouselyTheme.textSecondary,
                    fontSize: widget.compact ? 13 : 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Section wrapper used on the settings and connect screens.
class MouselyCard extends StatelessWidget {
  const MouselyCard({
    required this.child,
    this.label,
    this.padding = const EdgeInsets.all(16),
    super.key,
  });

  final Widget child;
  final String? label;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (label != null)
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text(
                label!.toUpperCase(),
                style: Theme.of(context).textTheme.labelLarge,
              ),
            ),
          Container(
            width: double.infinity,
            padding: padding,
            decoration: BoxDecoration(
              color: MouselyTheme.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: MouselyTheme.border),
            ),
            child: child,
          ),
        ],
      );
}
