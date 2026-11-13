import 'package:flutter/material.dart';

import 'tokens.dart';

/// The one ThemeData both apps use. Every stock Material component that can
/// appear is themed here, so nothing ever shows up in default styling.
ThemeData buildMouselyTheme() {
  const scheme = ColorScheme.dark(
    surface: MColors.background,
    surfaceContainerLowest: MColors.background,
    surfaceContainerLow: MColors.surface,
    surfaceContainer: MColors.surface,
    surfaceContainerHigh: MColors.surfaceHigh,
    surfaceContainerHighest: MColors.surfaceTop,
    primary: MColors.accent,
    onPrimary: MColors.onAccent,
    primaryContainer: MColors.accentSoft,
    onPrimaryContainer: MColors.textPrimary,
    secondary: MColors.accent,
    onSecondary: MColors.onAccent,
    error: MColors.bad,
    onError: Colors.white,
    onSurface: MColors.textPrimary,
    onSurfaceVariant: MColors.textSecondary,
    outline: MColors.borderStrong,
    outlineVariant: MColors.border,
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: MColors.background,
    fontFamily: MType.fontFamily,
    splashFactory: InkSparkle.splashFactory,
    visualDensity: VisualDensity.standard,
  );

  return base.copyWith(
    textTheme: const TextTheme(
      displaySmall: MType.display,
      headlineSmall: MType.headline,
      titleLarge: MType.headline,
      titleMedium: MType.title,
      titleSmall: MType.bodyStrong,
      bodyLarge: MType.bodyStrong,
      bodyMedium: MType.body,
      bodySmall: MType.caption,
      labelLarge: MType.button,
      labelMedium: MType.label,
      labelSmall: MType.caption,
    ),
    iconTheme: const IconThemeData(color: MColors.textSecondary, size: 22),
    dividerTheme: const DividerThemeData(
      color: MColors.border,
      thickness: 1,
      space: 1,
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: MColors.accent,
      inactiveTrackColor: MColors.surfaceTop,
      thumbColor: MColors.accent,
      overlayColor: MColors.accentSoft,
      trackHeight: 4,
      thumbShape: SquareSliderThumb(),
      trackShape: RectangularSliderTrackShape(),
      showValueIndicator: ShowValueIndicator.never,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? MColors.onAccent
            : MColors.textMuted,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? MColors.accent
            : MColors.surfaceTop,
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: MColors.surfaceHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: MRadius.extraLarge),
      titleTextStyle: MType.headline,
      contentTextStyle: MType.body,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: MColors.surface,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: MColors.surface,
      showDragHandle: true,
      dragHandleColor: MColors.borderStrong,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(MRadius.xl)),
      ),
    ),
    popupMenuTheme: const PopupMenuThemeData(
      color: MColors.surfaceTop,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: MRadius.medium),
      textStyle: MType.bodyStrong,
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: MColors.surfaceTop,
      contentTextStyle: MType.bodyStrong,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: MRadius.medium),
    ),
    tooltipTheme: const TooltipThemeData(
      decoration: BoxDecoration(
        color: MColors.surfaceTop,
        borderRadius: MRadius.small,
      ),
      textStyle: MType.caption,
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: MColors.surfaceHigh,
      hintStyle: MType.body,
      helperStyle: MType.caption,
      contentPadding: EdgeInsets.symmetric(
        horizontal: MSpace.lg,
        vertical: MSpace.md,
      ),
      border: OutlineInputBorder(
        borderRadius: MRadius.medium,
        borderSide: BorderSide(color: MColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: MRadius.medium,
        borderSide: BorderSide(color: MColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: MRadius.medium,
        borderSide: BorderSide(color: MColors.accent, width: 1.5),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: MColors.accent,
        textStyle: MType.button,
        shape: const RoundedRectangleBorder(borderRadius: MRadius.medium),
        padding: const EdgeInsets.symmetric(
          horizontal: MSpace.lg,
          vertical: MSpace.md,
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: MColors.accent,
        foregroundColor: MColors.onAccent,
        textStyle: MType.button,
        shape: const RoundedRectangleBorder(borderRadius: MRadius.medium),
        padding: const EdgeInsets.symmetric(
          horizontal: MSpace.xl,
          vertical: MSpace.md,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: MColors.textPrimary,
        side: const BorderSide(color: MColors.borderStrong),
        textStyle: MType.button,
        shape: const RoundedRectangleBorder(borderRadius: MRadius.medium),
      ),
    ),
    chipTheme: const ChipThemeData(
      backgroundColor: MColors.surfaceHigh,
      selectedColor: MColors.accentSoft,
      side: BorderSide(color: MColors.border),
      labelStyle: MType.bodyStrong,
      shape: RoundedRectangleBorder(borderRadius: MRadius.pill),
      checkmarkColor: MColors.accent,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: MColors.accent,
      linearTrackColor: MColors.surfaceTop,
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(
          backgroundColor: MColors.background,
        ),
        TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(
          backgroundColor: MColors.background,
        ),
      },
    ),
  );
}

/// A square slider handle, to match the squared look.
class SquareSliderThumb extends SliderComponentShape {
  const SquareSliderThumb({this.size = 16});

  final double size;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => Size(size, size);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final grow = 1 + 0.25 * activationAnimation.value;
    final rect = Rect.fromCenter(
      center: center,
      width: size * grow,
      height: size * grow,
    );
    context.canvas
      ..drawRect(
        rect,
        Paint()..color = sliderTheme.thumbColor ?? MColors.accent,
      )
      ..drawRect(rect.deflate(size * 0.32), Paint()..color = MColors.onAccent);
  }
}
