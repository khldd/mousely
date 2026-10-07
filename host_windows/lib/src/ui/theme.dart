import 'package:flutter/material.dart';

/// Visual language shared by the host panel. Dark by default: the host sits
/// behind a presentation, and a bright window is the last thing you want to
/// alt-tab into in a dim room.
abstract final class MouselyTheme {
  static const background = Color(0xFF0E1116);
  static const surface = Color(0xFF161A21);
  static const surfaceHigh = Color(0xFF1D222B);
  static const border = Color(0xFF262C37);

  static const accent = Color(0xFF6C8CFF);
  static const accentDim = Color(0xFF3D4E8F);
  static const good = Color(0xFF3ECF8E);
  static const warn = Color(0xFFFFB020);
  static const bad = Color(0xFFFF5A5F);

  static const textPrimary = Color(0xFFE9EDF5);
  static const textSecondary = Color(0xFF98A2B3);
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
          headlineSmall: TextStyle(
            color: textPrimary,
            fontSize: 20,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.3,
          ),
          titleMedium: TextStyle(
            color: textPrimary,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
          bodyMedium: TextStyle(color: textSecondary, fontSize: 13.5),
          bodySmall: TextStyle(color: textMuted, fontSize: 12),
          labelLarge: TextStyle(
            color: textSecondary,
            fontSize: 11,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.8,
          ),
        ),
        sliderTheme: const SliderThemeData(
          activeTrackColor: accent,
          inactiveTrackColor: surfaceHigh,
          thumbColor: accent,
          trackHeight: 3,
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

/// A titled panel used throughout the host UI.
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
          if (label != null) ...[
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text(
                label!.toUpperCase(),
                style: Theme.of(context).textTheme.labelLarge,
              ),
            ),
          ],
          Container(
            width: double.infinity,
            padding: padding,
            decoration: BoxDecoration(
              color: MouselyTheme.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: MouselyTheme.border),
            ),
            child: child,
          ),
        ],
      );
}

/// A small coloured status dot with a label.
class StatusPill extends StatelessWidget {
  const StatusPill({required this.color, required this.label, super.key});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(color: color.withValues(alpha: 0.5), blurRadius: 8),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(label, style: Theme.of(context).textTheme.bodyMedium),
        ],
      );
}
