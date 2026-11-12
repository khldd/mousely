import 'package:flutter/animation.dart';
import 'package:flutter/painting.dart';

/// Colour roles. Dark throughout: Mousely is used in dim rooms, in front of
/// an audience, and a bright phone in your hand is a distraction.
abstract final class MColors {
  /// The canvas behind everything.
  static const background = Color(0xFF0A0D12);

  /// Raised surfaces: cards, sheets, tiles.
  static const surface = Color(0xFF131820);

  /// A step above [surface]: pressed states, inputs, nested panels.
  static const surfaceHigh = Color(0xFF1B212C);

  /// The highest surface, for popovers and menus.
  static const surfaceTop = Color(0xFF232A37);

  static const border = Color(0xFF252C39);
  static const borderStrong = Color(0xFF333C4D);

  static const accent = Color(0xFF6C8CFF);
  static const accentDeep = Color(0xFF4C68D8);
  static const accentSoft = Color(0x296C8CFF);

  static const good = Color(0xFF3ECF8E);
  static const warn = Color(0xFFFFB020);
  static const bad = Color(0xFFFF5A5F);
  static const laser = Color(0xFFFF2D46);

  static const textPrimary = Color(0xFFEEF2F8);
  static const textSecondary = Color(0xFFA0AABB);
  static const textMuted = Color(0xFF6E7A8C);

  /// The brand gradient, used sparingly: the logo, the primary action.
  static const brandGradient = LinearGradient(
    colors: [accent, accentDeep],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
}

/// Spacing on a 4-point grid. Nothing in the UI uses a gap that is not one
/// of these.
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

/// Corner radii.
abstract final class MRadius {
  static const double sm = 10;
  static const double md = 14;
  static const double lg = 20;
  static const double xl = 28;

  static const small = BorderRadius.all(Radius.circular(sm));
  static const medium = BorderRadius.all(Radius.circular(md));
  static const large = BorderRadius.all(Radius.circular(lg));
  static const extraLarge = BorderRadius.all(Radius.circular(xl));
  static const pill = BorderRadius.all(Radius.circular(999));
}

/// Durations and curves. Movement is quick and decelerating: things arrive,
/// they do not drift.
abstract final class MMotion {
  static const fast = Duration(milliseconds: 120);
  static const medium = Duration(milliseconds: 220);
  static const slow = Duration(milliseconds: 360);

  static const Curve standard = Curves.easeOutCubic;
  static const Curve emphasized = Curves.easeOutQuart;
  static const Curve bounce = Curves.easeOutBack;
}

/// The type scale.
///
/// [fontFamily] is the one switch for the whole app: null uses the platform's
/// UI font (Roboto on most Android phones, Segoe UI on Windows). A bundled
/// family can be named here once it is added to the apps' assets.
abstract final class MType {
  static const String? fontFamily = null;

  static const _tabular = [FontFeature.tabularFigures()];

  static const display = TextStyle(
    fontFamily: fontFamily,
    fontSize: 28,
    height: 1.15,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.6,
    color: MColors.textPrimary,
  );

  static const headline = TextStyle(
    fontFamily: fontFamily,
    fontSize: 21,
    height: 1.2,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.3,
    color: MColors.textPrimary,
  );

  static const title = TextStyle(
    fontFamily: fontFamily,
    fontSize: 16,
    height: 1.3,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.1,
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
    fontWeight: FontWeight.w500,
    color: MColors.textPrimary,
  );

  static const caption = TextStyle(
    fontFamily: fontFamily,
    fontSize: 12.5,
    height: 1.4,
    fontWeight: FontWeight.w400,
    color: MColors.textMuted,
  );

  /// Section labels: small caps-like, tracked out.
  static const label = TextStyle(
    fontFamily: fontFamily,
    fontSize: 11.5,
    height: 1.2,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.0,
    color: MColors.textMuted,
  );

  static const button = TextStyle(
    fontFamily: fontFamily,
    fontSize: 15,
    height: 1.2,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.1,
  );

  /// Numbers that change in place (latency, timers, codes) use tabular
  /// figures so they do not jiggle.
  static const numeric = TextStyle(
    fontFamily: fontFamily,
    fontSize: 14,
    fontWeight: FontWeight.w500,
    color: MColors.textSecondary,
    fontFeatures: _tabular,
  );

  static const code = TextStyle(
    fontFamily: fontFamily,
    fontSize: 26,
    fontWeight: FontWeight.w600,
    letterSpacing: 2,
    color: MColors.textPrimary,
    fontFeatures: _tabular,
  );
}

/// Shadows, used only for floating things.
abstract final class MElevation {
  static const floating = [
    BoxShadow(
      color: Color(0x66000000),
      blurRadius: 24,
      offset: Offset(0, 10),
    ),
  ];

  static List<BoxShadow> glow(Color color, {double strength = 0.35}) => [
        BoxShadow(
          color: color.withValues(alpha: strength),
          blurRadius: 24,
          offset: const Offset(0, 8),
        ),
      ];
}
