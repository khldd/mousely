import 'package:flutter/animation.dart';
import 'package:flutter/painting.dart';

/// Colour roles: graphite and electric lime.
///
/// The look is an instrument panel — hard edges, flat fills, one loud accent.
/// Claude's own clay is reserved for the Claude tab, so it reads as its own
/// space.
abstract final class MColors {
  /// The canvas behind everything.
  static const background = Color(0xFF0E0E11);

  /// Panels, buttons, the trackpad.
  static const surface = Color(0xFF16161B);

  /// A step up: pressed states, inputs, nested panels.
  static const surfaceHigh = Color(0xFF1E1E24);

  /// Menus and popovers.
  static const surfaceTop = Color(0xFF26262D);

  /// The hairline every panel is drawn with.
  static const border = Color(0xFF2A2A31);
  static const borderStrong = Color(0xFF3A3A43);

  /// Faint grid lines on the trackpad.
  static const grid = Color(0xFF1C1C22);

  static const accent = Color(0xFFC6F432);
  static const accentDeep = Color(0xFF9DC21F);
  static const accentSoft = Color(0x24C6F432);

  /// Text and icons drawn on top of [accent].
  static const onAccent = Color(0xFF0E0E11);

  /// Claude's colour, for the Claude remote only.
  static const claude = Color(0xFFE8825A);

  static const good = Color(0xFF4ADE80);
  static const warn = Color(0xFFF5C542);
  static const bad = Color(0xFFFF5D5D);
  static const laser = Color(0xFFFF2D46);

  /// Gamepad face buttons, in their familiar colours.
  static const padA = Color(0xFF7BD94A);
  static const padB = Color(0xFFFF6B6B);
  static const padX = Color(0xFF6FA8FF);
  static const padY = Color(0xFFF5D547);

  static const textPrimary = Color(0xFFF2F2EE);
  static const textSecondary = Color(0xFFB4B4AE);
  static const textMuted = Color(0xFF7C7C86);

  /// Kept for older call sites; the identity is flat now, so this is a single
  /// colour.
  static const brandGradient = LinearGradient(colors: [accent, accent]);
}

/// Spacing on a 4-point grid.
abstract final class MSpace {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;
  static const double huge = 48;
}

/// Corners: barely there. Panels are square; controls get a 2px softening so
/// they do not look like they were cut with scissors.
abstract final class MRadius {
  static const double sm = 2;
  static const double md = 2;
  static const double lg = 2;
  static const double xl = 3;

  static const small = BorderRadius.all(Radius.circular(sm));
  static const medium = BorderRadius.all(Radius.circular(md));
  static const large = BorderRadius.all(Radius.circular(lg));
  static const extraLarge = BorderRadius.all(Radius.circular(xl));

  /// Even "pills" are squared off in this look.
  static const pill = BorderRadius.all(Radius.circular(sm));
}

/// Durations and curves. Quick, decisive, mechanical.
abstract final class MMotion {
  static const fast = Duration(milliseconds: 110);
  static const medium = Duration(milliseconds: 200);
  static const slow = Duration(milliseconds: 320);

  static const Curve standard = Curves.easeOutCubic;
  static const Curve emphasized = Curves.easeOutQuart;
  static const Curve bounce = Curves.easeOutBack;
}

/// The type scale. Sans for reading, monospaced capitals for labels and
/// readouts, like the legends on hardware.
abstract final class MType {
  /// Null uses the platform UI font.
  static const String? fontFamily = null;

  static const String mono = 'monospace';
  static const List<String> monoFallback = [
    'Roboto Mono',
    'Consolas',
    'Cascadia Mono',
    'Courier New',
  ];

  static const _tabular = [FontFeature.tabularFigures()];

  static const display = TextStyle(
    fontFamily: fontFamily,
    fontSize: 30,
    height: 1.1,
    fontWeight: FontWeight.w800,
    letterSpacing: -0.8,
    color: MColors.textPrimary,
  );

  static const headline = TextStyle(
    fontFamily: fontFamily,
    fontSize: 21,
    height: 1.2,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.3,
    color: MColors.textPrimary,
  );

  static const title = TextStyle(
    fontFamily: fontFamily,
    fontSize: 16,
    height: 1.25,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.2,
    color: MColors.textPrimary,
  );

  static const body = TextStyle(
    fontFamily: fontFamily,
    fontSize: 14,
    height: 1.45,
    fontWeight: FontWeight.w400,
    color: MColors.textSecondary,
  );

  static const bodyStrong = TextStyle(
    fontFamily: fontFamily,
    fontSize: 14,
    height: 1.45,
    fontWeight: FontWeight.w600,
    color: MColors.textPrimary,
  );

  static const caption = TextStyle(
    fontFamily: fontFamily,
    fontSize: 12.5,
    height: 1.4,
    fontWeight: FontWeight.w400,
    color: MColors.textMuted,
  );

  /// Section labels and small legends: monospaced capitals.
  static const label = TextStyle(
    fontFamily: mono,
    fontFamilyFallback: monoFallback,
    fontSize: 11,
    height: 1.2,
    fontWeight: FontWeight.w600,
    letterSpacing: 1.4,
    color: MColors.textMuted,
  );

  /// Status readouts: latency, connection, gesture names.
  static const readout = TextStyle(
    fontFamily: mono,
    fontFamilyFallback: monoFallback,
    fontSize: 11.5,
    height: 1.3,
    fontWeight: FontWeight.w500,
    letterSpacing: 1.0,
    color: MColors.textMuted,
    fontFeatures: _tabular,
  );

  /// Button legends.
  static const button = TextStyle(
    fontFamily: mono,
    fontFamilyFallback: monoFallback,
    fontSize: 13,
    height: 1.2,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.2,
  );

  /// Numbers that change in place.
  static const numeric = TextStyle(
    fontFamily: mono,
    fontFamilyFallback: monoFallback,
    fontSize: 14,
    fontWeight: FontWeight.w600,
    color: MColors.textSecondary,
    fontFeatures: _tabular,
  );

  static const code = TextStyle(
    fontFamily: mono,
    fontFamilyFallback: monoFallback,
    fontSize: 26,
    fontWeight: FontWeight.w700,
    letterSpacing: 3,
    color: MColors.textPrimary,
    fontFeatures: _tabular,
  );
}

/// Elevation. The look is flat; only floating things get a shadow, and glows
/// are a hard accent outline rather than a blur.
abstract final class MElevation {
  static const floating = [
    BoxShadow(color: Color(0x80000000), blurRadius: 16, offset: Offset(0, 6)),
  ];

  static List<BoxShadow> glow(Color color, {double strength = 0.35}) => [
    BoxShadow(color: color.withValues(alpha: strength * 0.6), spreadRadius: 0),
  ];
}
