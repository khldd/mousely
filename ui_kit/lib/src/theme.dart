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
    onPrimary: Colors.white,
    primaryContainer: MColors.accentSoft,
    onPrimaryContainer: MColors.textPrimary,
    secondary: MColors.accent,
    onSecondary: Colors.white,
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
      thumbColor: Colors.white,
      overlayColor: MColors.accentSoft,
      trackHeight: 4,
      thumbShape: RoundSliderThumbShape(enabledThumbRadius: 9, elevation: 2),
      showValueIndicator: ShowValueIndicator.never,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? Colors.white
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
        foregroundColor: Colors.white,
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
