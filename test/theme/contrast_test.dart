import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/tied_theme.dart';
import 'package:tied/theme/tied_tokens.dart';

import '../support/contrast.dart';

/// Contrast is measured on the `ThemeData` actually built for each mode,
/// not on the raw tokens.
void main() {
  const textMin = 4.5; // WCAG AA, normal text.
  const nonTextMin = 3.0; // WCAG 1.4.11, state outlines and focus.

  /// Every background / "on" pair Material components use for text.
  Map<String, (Color, Color)> textPairs(ThemeData theme) {
    final s = theme.colorScheme;
    final tied = theme.extension<TiedTheme>()!;
    final surfaces = {
      'surface': s.surface,
      'surfaceDim': s.surfaceDim,
      'surfaceBright': s.surfaceBright,
      'surfaceContainerLowest': s.surfaceContainerLowest,
      'surfaceContainerLow': s.surfaceContainerLow,
      'surfaceContainer': s.surfaceContainer,
      'surfaceContainerHigh': s.surfaceContainerHigh,
      'surfaceContainerHighest': s.surfaceContainerHighest,
      'scaffoldBackground': theme.scaffoldBackgroundColor,
    };
    return {
      for (final e in surfaces.entries) ...{
        'onSurface on ${e.key}': (s.onSurface, e.value),
        'onSurfaceVariant on ${e.key}': (s.onSurfaceVariant, e.value),
        'error on ${e.key}': (s.error, e.value),
        'success on ${e.key}': (tied.success, e.value),
        'primary (accent text) on ${e.key}': (s.primary, e.value),
      },
      'onPrimary on primary': (s.onPrimary, s.primary),
      'onPrimaryContainer on primaryContainer': (
        s.onPrimaryContainer,
        s.primaryContainer,
      ),
      'onPrimaryFixed on primaryFixed': (s.onPrimaryFixed, s.primaryFixed),
      'onSecondary on secondary': (s.onSecondary, s.secondary),
      'onSecondaryContainer on secondaryContainer': (
        s.onSecondaryContainer,
        s.secondaryContainer,
      ),
      'onTertiary on tertiary': (s.onTertiary, s.tertiary),
      'onTertiaryContainer on tertiaryContainer': (
        s.onTertiaryContainer,
        s.tertiaryContainer,
      ),
      'onError on error': (s.onError, s.error),
      'onErrorContainer on errorContainer': (
        s.onErrorContainer,
        s.errorContainer,
      ),
      'onInverseSurface on inverseSurface': (
        s.onInverseSurface,
        s.inverseSurface,
      ),
      'inversePrimary on inverseSurface': (s.inversePrimary, s.inverseSurface),
      'avatar initials on avatar fill': (
        tied.palette.onAvatar,
        tied.palette.avatarFill,
      ),
      'tag text on accent': (tied.tag.color!, s.primary),
      'pill text on accent': (tied.pill.color!, s.primary),
    };
  }

  /// Outlines that carry a state, and the focus ring, on each surface.
  Map<String, (Color, Color)> nonTextPairs(ThemeData theme) {
    final s = theme.colorScheme;
    final tied = theme.extension<TiedTheme>()!;
    final field = theme.inputDecorationTheme;
    final surfaces = {
      'surface': s.surface,
      'surfaceContainer': s.surfaceContainer,
    };
    return {
      for (final e in surfaces.entries) ...{
        'state outline (scheme.outline) on ${e.key}': (s.outline, e.value),
        'focus ring (accent) on ${e.key}': (tied.palette.accent, e.value),
        'field border on ${e.key}': (
          (field.enabledBorder! as OutlineInputBorder).borderSide.color,
          e.value,
        ),
        'chip outline on ${e.key}': (theme.chipTheme.side!.color, e.value),
        'outlined button border on ${e.key}': (
          theme.outlinedButtonTheme.style!.side!.resolve({})!.color,
          e.value,
        ),
        'unselected radio on ${e.key}': (
          theme.radioTheme.fillColor!.resolve({})!,
          e.value,
        ),
      },
    };
  }

  final report = StringBuffer();

  for (final mode in AppearanceMode.values) {
    final theme = tiedTheme(mode);

    test('${mode.id}: text pairs reach $textMin:1', () {
      final pairs = textPairs(theme);
      final ratios = pairs.map((k, v) => MapEntry(k, contrast(v.$1, v.$2)));
      final low = ratios.entries.reduce((a, b) => a.value < b.value ? a : b);
      report.writeln(
        '${mode.id.padRight(12)} text min ${low.value.toStringAsFixed(2)} '
        '(${low.key})',
      );
      for (final e in ratios.entries) {
        expect(e.value, greaterThanOrEqualTo(textMin), reason: e.key);
      }
    });

    test('${mode.id}: state outlines and focus reach $nonTextMin:1', () {
      final pairs = nonTextPairs(theme);
      final ratios = pairs.map((k, v) => MapEntry(k, contrast(v.$1, v.$2)));
      final low = ratios.entries.reduce((a, b) => a.value < b.value ? a : b);
      report.writeln(
        '${mode.id.padRight(12)} non-text min ${low.value.toStringAsFixed(2)} '
        '(${low.key})',
      );
      for (final e in ratios.entries) {
        expect(e.value, greaterThanOrEqualTo(nonTextMin), reason: e.key);
      }
    });

    test('${mode.id}: the token outline is kept for dividers only', () {
      final s = theme.colorScheme;
      final p = TiedPalette.of(mode);
      expect(s.outlineVariant, p.outline);
      expect(theme.dividerTheme.color, p.outline);
      // Documented, not hidden: it is below 3:1, so it never carries a state.
      expect(contrast(p.outline, p.background), lessThan(nonTextMin));
      expect(s.outline, p.onSurfaceMuted);
    });
  }

  tearDownAll(() {
    // Reported in the pull request.
    // ignore: avoid_print
    print('Measured contrast, lowest pair per mode:\n$report');
  });
}
