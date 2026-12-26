import 'dart:ui';

import 'appearance_mode.dart';

/// Design tokens of Tied. The colour values are those of
/// `docs/design/tokens.md`; `test/theme/tokens_doc_test.dart` compares the two.
///
/// This file and `tied_theme.dart` are the only places where a colour or a
/// text style is written as a literal.

/// The colour roles that change with the appearance mode.
class TiedPalette {
  const TiedPalette({
    required this.background,
    required this.surface,
    required this.onSurface,
    required this.onSurfaceMuted,
    required this.accent,
    required this.onAccent,
    required this.outline,
    required this.avatarFill,
    required this.onAvatar,
  });

  /// Page background.
  final Color background;

  /// Cards, rows, bars.
  final Color surface;

  /// Text and icons.
  final Color onSurface;

  /// Secondary text. Also the colour of every outline that carries a state
  /// (selected row, field, episode cell): [outline] is too faint for that.
  final Color onSurfaceMuted;

  /// The only brand colour: primary action, resume pill, active destination,
  /// the viewer's own avatar, focus ring.
  final Color accent;

  /// Text and icons on [accent].
  final Color onAccent;

  /// Dividers and decorative edges only. Below 3:1 on [background] and
  /// [surface]: never the only sign of a state.
  final Color outline;

  /// Fill of the other members' avatars.
  final Color avatarFill;

  /// Initials on [avatarFill].
  final Color onAvatar;

  static const TiedPalette _noirEtBlanc = TiedPalette(
    background: Color(0xFF0B0B0C),
    surface: Color(0xFF18181B),
    onSurface: Color(0xFFF5F3F0),
    onSurfaceMuted: Color(0xFFADADB3),
    accent: Color(0xFFFFFFFF),
    onAccent: Color(0xFF0B0B0C),
    outline: Color(0xFF3A3A40),
    // The accent is white here, so the others take a dark fill and the
    // viewer stays distinct.
    avatarFill: Color(0xFF3A3A40),
    onAvatar: Color(0xFFF5F3F0),
  );

  static const Color _lightAvatarFill = Color(0xFFD9D5CC);
  static const Color _onLightAvatar = Color(0xFF14151A);

  static const TiedPalette _minuit = TiedPalette(
    background: Color(0xFF0A0F1F),
    surface: Color(0xFF141B33),
    onSurface: Color(0xFFEEF2FF),
    onSurfaceMuted: Color(0xFFA3ADC8),
    accent: Color(0xFF7FB2FF),
    onAccent: Color(0xFF0A0F1F),
    outline: Color(0xFF2C3658),
    avatarFill: _lightAvatarFill,
    onAvatar: _onLightAvatar,
  );

  static const TiedPalette _amethyste = TiedPalette(
    background: Color(0xFF100B1C),
    surface: Color(0xFF1D1530),
    onSurface: Color(0xFFF3EEFF),
    onSurfaceMuted: Color(0xFFB3A7CC),
    accent: Color(0xFFC9A2FF),
    onAccent: Color(0xFF160D26),
    outline: Color(0xFF3A2D58),
    avatarFill: _lightAvatarFill,
    onAvatar: _onLightAvatar,
  );

  static const TiedPalette _foret = TiedPalette(
    background: Color(0xFF0B1410),
    surface: Color(0xFF15221B),
    onSurface: Color(0xFFEEF5EF),
    onSurfaceMuted: Color(0xFFA4B8AB),
    accent: Color(0xFF8EE3A8),
    onAccent: Color(0xFF08130D),
    outline: Color(0xFF2A4034),
    avatarFill: _lightAvatarFill,
    onAvatar: _onLightAvatar,
  );

  static const TiedPalette _encre = TiedPalette(
    background: Color(0xFF0B0B0C),
    surface: Color(0xFF18181B),
    onSurface: Color(0xFFF5F3F0),
    onSurfaceMuted: Color(0xFFADADB3),
    accent: Color(0xFFFF7A66),
    onAccent: Color(0xFF1A0906),
    outline: Color(0xFF3A3A40),
    avatarFill: _lightAvatarFill,
    onAvatar: _onLightAvatar,
  );

  static const TiedPalette _cacao = TiedPalette(
    background: Color(0xFF17100D),
    surface: Color(0xFF2A1D17),
    onSurface: Color(0xFFFFF7F4),
    onSurfaceMuted: Color(0xFFD2B8AE),
    accent: Color(0xFFF7A8C4),
    onAccent: Color(0xFF2A1016),
    outline: Color(0xFF4A362C),
    avatarFill: _lightAvatarFill,
    onAvatar: _onLightAvatar,
  );

  static const TiedPalette _or = TiedPalette(
    background: Color(0xFF0C0B09),
    surface: Color(0xFF1A1814),
    onSurface: Color(0xFFF5F1E8),
    onSurfaceMuted: Color(0xFFB0AA9C),
    accent: Color(0xFFD9B45B),
    onAccent: Color(0xFF151005),
    outline: Color(0xFF3B362B),
    avatarFill: _lightAvatarFill,
    onAvatar: _onLightAvatar,
  );

  /// The palette of [mode].
  static TiedPalette of(AppearanceMode mode) => switch (mode) {
    AppearanceMode.noirEtBlanc => _noirEtBlanc,
    AppearanceMode.minuit => _minuit,
    AppearanceMode.amethyste => _amethyste,
    AppearanceMode.foret => _foret,
    AppearanceMode.encre => _encre,
    AppearanceMode.cacao => _cacao,
    AppearanceMode.or => _or,
  };
}

/// Colours that are the same in every mode.
abstract final class TiedColors {
  /// Error text and icons.
  static const Color error = Color(0xFFFF6B81);

  /// Saved confirmation.
  static const Color success = Color(0xFF7BD88F);

  static const Color shadow = Color(0xFF000000);
  static const Color none = Color(0x00000000);
}

/// Font families bundled in `assets/fonts/`.
abstract final class TiedFonts {
  /// Titles and labels: weights 600 to 800, uppercase.
  static const String display = 'Barlow Condensed';

  /// Text: weights 400 to 700.
  static const String text = 'DM Sans';

  /// Letter-spacing of [display], in em.
  static const double displayTracking = 0.02;
}

/// Font sizes of the mock-ups, in logical pixels.
abstract final class TiedTypeScale {
  static const double screenTitle = 34;
  static const double pill = 22;
  static const double sectionTitle = 20;
  static const double rowTitle = 15;
  static const double body = 14;
  static const double muted = 12;
}

/// Corner radii. Pills and chips are fully rounded.
abstract final class TiedRadii {
  static const double control = 12;
  static const double card = 14;
  static const double hero = 20;
}

/// Spacing scale. The page gutter is [lg].
abstract final class TiedSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
}

/// Sizes of what is drawn. The area to touch is at least 48 × 48 around it
/// (`docs/accessibility.md`): Material adds the room to its own buttons.
abstract final class TiedSizes {
  static const double button = 48;
  static const double smallButton = 44;
  static const double episodeCell = 48;
  static const double iconButton = 44;
  static const double selectorRow = 60;

  /// Width of an outline that carries a state.
  static const double stateOutline = 2;

  static const double focusRingWidth = 3;
  static const double focusRingOffset = 2;
}
