import 'package:flutter/material.dart';
import 'package:mousely_ui/mousely_ui.dart';

export 'package:mousely_ui/mousely_ui.dart';

/// The host's names for the shared design tokens, so the panel and the phone
/// app are one visual system. New code should use [MColors] and friends
/// directly.
abstract final class MouselyTheme {
  static const background = MColors.background;
  static const surface = MColors.surface;
  static const surfaceHigh = MColors.surfaceHigh;
  static const border = MColors.border;

  static const accent = MColors.accent;
  static const accentDim = MColors.accentDeep;
  static const good = MColors.good;
  static const warn = MColors.warn;
  static const bad = MColors.bad;

  static const textPrimary = MColors.textPrimary;
  static const textSecondary = MColors.textSecondary;
  static const textMuted = MColors.textMuted;

  static ThemeData get dark => buildMouselyTheme();
}

/// A titled panel.
class MouselyCard extends StatelessWidget {
  const MouselyCard({required this.child, this.label, this.padding, super.key});

  final Widget child;
  final String? label;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) =>
      MCard(label: label, padding: padding, child: child);
}

/// A small coloured status dot with a label.
class StatusPill extends StatelessWidget {
  const StatusPill({
    required this.color,
    required this.label,
    this.pulse = false,
    super.key,
  });

  final Color color;
  final String label;
  final bool pulse;

  @override
  Widget build(BuildContext context) => MStatusDot(
        color: color,
        label: label,
        pulse: pulse,
        labelStyle: MType.body,
      );
}
