import 'package:material_ui/material_ui.dart';

import 'appearance_mode.dart';
import 'tied_tokens.dart';

/// What Material has no role for. Read it with `TiedTheme.of(context)`.
@immutable
class TiedTheme extends ThemeExtension<TiedTheme> {
  const TiedTheme({
    required this.mode,
    required this.palette,
    required this.poster,
    required this.pill,
    required this.overline,
    required this.tag,
  });

  final AppearanceMode mode;
  final TiedPalette palette;

  /// Poster-style title, uppercase. Give it a size where it is used.
  final TextStyle poster;

  /// Text of the resume pill, uppercase.
  final TextStyle pill;

  /// Small uppercase label above a title, and navigation labels.
  final TextStyle overline;

  /// Text of a small tag such as "Actif".
  final TextStyle tag;

  /// Saved confirmation.
  Color get success => TiedColors.success;

  static TiedTheme of(BuildContext context) =>
      Theme.of(context).extension<TiedTheme>()!;

  @override
  TiedTheme copyWith() => this;

  /// Modes do not blend: a mode is applied at once.
  @override
  TiedTheme lerp(ThemeExtension<TiedTheme>? other, double t) =>
      other is TiedTheme && t >= 0.5 ? other : this;
}

TextStyle _display(double size, FontWeight weight, Color color) => TextStyle(
  fontFamily: TiedFonts.display,
  fontSize: size,
  fontWeight: weight,
  letterSpacing: size * TiedFonts.displayTracking,
  height: 1.05,
  color: color,
);

// DM Sans is bundled as one variable font: the weight axis is set explicitly.
TextStyle _text(double size, FontWeight weight, Color color) => TextStyle(
  fontFamily: TiedFonts.text,
  fontSize: size,
  fontWeight: weight,
  fontVariations: [FontVariation.weight(weight.value.toDouble())],
  height: 1.3,
  color: color,
);

/// The Material colour scheme of [mode]. Every role is set from a token:
/// nothing is generated from a seed and no surface is tinted.
ColorScheme tiedColorScheme(AppearanceMode mode) {
  final p = TiedPalette.of(mode);
  return ColorScheme(
    brightness: Brightness.dark,
    primary: p.accent,
    onPrimary: p.onAccent,
    primaryContainer: p.surface,
    onPrimaryContainer: p.onSurface,
    primaryFixed: p.accent,
    primaryFixedDim: p.accent,
    onPrimaryFixed: p.onAccent,
    onPrimaryFixedVariant: p.onAccent,
    // The accent is the only brand colour: secondary and tertiary are neutral.
    secondary: p.onSurfaceMuted,
    onSecondary: p.background,
    secondaryContainer: p.surface,
    onSecondaryContainer: p.onSurface,
    secondaryFixed: p.onSurfaceMuted,
    secondaryFixedDim: p.onSurfaceMuted,
    onSecondaryFixed: p.background,
    onSecondaryFixedVariant: p.background,
    tertiary: p.onSurfaceMuted,
    onTertiary: p.background,
    tertiaryContainer: p.surface,
    onTertiaryContainer: p.onSurface,
    tertiaryFixed: p.onSurfaceMuted,
    tertiaryFixedDim: p.onSurfaceMuted,
    onTertiaryFixed: p.background,
    onTertiaryFixedVariant: p.background,
    error: TiedColors.error,
    onError: p.background,
    errorContainer: p.surface,
    onErrorContainer: TiedColors.error,
    surface: p.background,
    onSurface: p.onSurface,
    surfaceDim: p.background,
    surfaceBright: p.surface,
    surfaceContainerLowest: p.background,
    surfaceContainerLow: p.surface,
    surfaceContainer: p.surface,
    surfaceContainerHigh: p.surface,
    surfaceContainerHighest: p.surface,
    onSurfaceVariant: p.onSurfaceMuted,
    // Material draws state-carrying borders with `outline` and dividers with
    // `outlineVariant`. The token `outline` is too faint for the former.
    outline: p.onSurfaceMuted,
    outlineVariant: p.outline,
    shadow: TiedColors.shadow,
    scrim: TiedColors.shadow,
    inverseSurface: p.onSurface,
    onInverseSurface: p.background,
    inversePrimary: p.onAccent,
    surfaceTint: TiedColors.none,
  );
}

final Map<AppearanceMode, ThemeData> _themes = {};

/// The theme of [mode]. Built once per mode.
ThemeData tiedTheme(AppearanceMode mode) =>
    _themes.putIfAbsent(mode, () => _build(mode));

ThemeData _build(AppearanceMode mode) {
  final p = TiedPalette.of(mode);
  final scheme = tiedColorScheme(mode);

  final textTheme = TextTheme(
    displayLarge: _display(57, FontWeight.w800, p.onSurface),
    displayMedium: _display(45, FontWeight.w800, p.onSurface),
    displaySmall: _display(36, FontWeight.w800, p.onSurface),
    headlineLarge: _display(
      TiedTypeScale.screenTitle,
      FontWeight.w800,
      p.onSurface,
    ),
    headlineMedium: _display(28, FontWeight.w800, p.onSurface),
    headlineSmall: _display(24, FontWeight.w700, p.onSurface),
    titleLarge: _display(
      TiedTypeScale.sectionTitle,
      FontWeight.w700,
      p.onSurface,
    ),
    titleMedium: _text(TiedTypeScale.rowTitle, FontWeight.w700, p.onSurface),
    titleSmall: _text(TiedTypeScale.body, FontWeight.w700, p.onSurface),
    bodyLarge: _text(16, FontWeight.w400, p.onSurface),
    bodyMedium: _text(TiedTypeScale.body, FontWeight.w400, p.onSurface),
    bodySmall: _text(TiedTypeScale.muted, FontWeight.w400, p.onSurfaceMuted),
    labelLarge: _text(TiedTypeScale.rowTitle, FontWeight.w500, p.onSurface),
    labelMedium: _text(TiedTypeScale.muted, FontWeight.w500, p.onSurface),
    labelSmall: _text(11, FontWeight.w500, p.onSurfaceMuted),
  );

  const controlShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(TiedRadii.control)),
  );
  const cardShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(TiedRadii.card)),
  );
  const buttonPadding = EdgeInsets.symmetric(
    horizontal: TiedSpacing.lg,
    vertical: TiedSpacing.md,
  );
  final stateSide = BorderSide(
    color: p.onSurfaceMuted,
    width: TiedSizes.stateOutline,
  );
  final navLabel = _display(16, FontWeight.w700, p.onSurfaceMuted);

  OutlineInputBorder fieldBorder(Color color) => OutlineInputBorder(
    borderRadius: const BorderRadius.all(Radius.circular(TiedRadii.control)),
    borderSide: BorderSide(color: color, width: TiedSizes.stateOutline),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: p.background,
    canvasColor: p.background,
    fontFamily: TiedFonts.text,
    textTheme: textTheme,
    extensions: [
      TiedTheme(
        mode: mode,
        palette: p,
        poster: _display(
          TiedTypeScale.screenTitle,
          FontWeight.w800,
          p.onSurface,
        ).copyWith(height: 0.92),
        pill: _display(TiedTypeScale.pill, FontWeight.w700, p.onAccent),
        overline: _display(TiedTypeScale.body, FontWeight.w700, p.accent),
        tag: _text(TiedTypeScale.muted, FontWeight.w700, p.onAccent),
      ),
    ],
    appBarTheme: AppBarThemeData(
      backgroundColor: p.background,
      foregroundColor: p.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: textTheme.titleLarge,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.accent,
        foregroundColor: p.onAccent,
        minimumSize: const Size(64, TiedSizes.button),
        padding: buttonPadding,
        shape: controlShape,
        textStyle: textTheme.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: p.onSurface,
        minimumSize: const Size(64, TiedSizes.button),
        padding: buttonPadding,
        shape: controlShape,
        side: BorderSide(color: p.onSurface, width: TiedSizes.stateOutline),
        textStyle: textTheme.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: p.onSurface,
        minimumSize: const Size(TiedSizes.iconButton, TiedSizes.smallButton),
        shape: controlShape,
        textStyle: textTheme.labelLarge,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: p.onSurface,
        minimumSize: const Size(TiedSizes.iconButton, TiedSizes.iconButton),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: p.surface,
      hintStyle: textTheme.bodyMedium?.copyWith(color: p.onSurfaceMuted),
      labelStyle: textTheme.bodyMedium?.copyWith(color: p.onSurfaceMuted),
      border: fieldBorder(p.onSurfaceMuted),
      enabledBorder: fieldBorder(p.onSurfaceMuted),
      focusedBorder: fieldBorder(p.accent),
      errorBorder: fieldBorder(TiedColors.error),
      focusedErrorBorder: fieldBorder(TiedColors.error),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: p.surface,
      selectedColor: p.accent,
      checkmarkColor: p.onAccent,
      labelStyle: textTheme.labelMedium,
      secondaryLabelStyle: textTheme.labelMedium?.copyWith(color: p.onAccent),
      side: stateSide,
      shape: const StadiumBorder(),
    ),
    cardTheme: CardThemeData(
      color: p.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: cardShape,
    ),
    listTileTheme: ListTileThemeData(
      tileColor: p.surface,
      shape: cardShape,
      titleTextStyle: textTheme.titleMedium,
      subtitleTextStyle: textTheme.bodySmall,
      iconColor: p.onSurface,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: p.surface,
      elevation: 0,
      indicatorColor: TiedColors.none,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? navLabel.copyWith(color: p.accent)
            : navLabel,
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? p.accent
              : p.onSurfaceMuted,
        ),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: p.surface,
      elevation: 0,
      indicatorColor: TiedColors.none,
      selectedLabelTextStyle: navLabel.copyWith(color: p.accent),
      unselectedLabelTextStyle: navLabel,
      selectedIconTheme: IconThemeData(color: p.accent),
      unselectedIconTheme: IconThemeData(color: p.onSurfaceMuted),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? p.accent : p.onSurfaceMuted,
      ),
    ),
    dividerTheme: DividerThemeData(color: p.outline, thickness: 1, space: 1),
    focusColor: p.accent.withValues(alpha: 0.16),
  );
}
