import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/tied_theme.dart';
import 'package:tied/theme/tied_tokens.dart';

void main() {
  for (final mode in AppearanceMode.values) {
    final p = TiedPalette.of(mode);
    final theme = tiedTheme(mode);
    final s = theme.colorScheme;

    /// Every colour a component may take in this mode.
    final allowed = {
      p.background,
      p.surface,
      p.onSurface,
      p.onSurfaceMuted,
      p.accent,
      p.onAccent,
      p.outline,
      TiedColors.error,
      TiedColors.shadow,
      TiedColors.none,
    };

    group(mode.id, () {
      test('is a dark Material 3 theme built from the tokens', () {
        expect(theme.useMaterial3, isTrue);
        expect(theme.brightness, Brightness.dark);
        expect(s.brightness, Brightness.dark);
        expect(theme.scaffoldBackgroundColor, p.background);
        expect(s.primary, p.accent);
        expect(s.onPrimary, p.onAccent);
        expect(s.surface, p.background);
        expect(s.surfaceContainer, p.surface);
        expect(s.onSurface, p.onSurface);
        expect(s.onSurfaceVariant, p.onSurfaceMuted);
        expect(s.surfaceTint, TiedColors.none);
        expect(theme.extension<TiedTheme>()!.mode, mode);
      });

      test('no role of the colour scheme is left to a generated colour', () {
        final roles = <String, Color>{
          'primary': s.primary,
          'onPrimary': s.onPrimary,
          'primaryContainer': s.primaryContainer,
          'onPrimaryContainer': s.onPrimaryContainer,
          'primaryFixed': s.primaryFixed,
          'primaryFixedDim': s.primaryFixedDim,
          'onPrimaryFixed': s.onPrimaryFixed,
          'onPrimaryFixedVariant': s.onPrimaryFixedVariant,
          'secondary': s.secondary,
          'onSecondary': s.onSecondary,
          'secondaryContainer': s.secondaryContainer,
          'onSecondaryContainer': s.onSecondaryContainer,
          'secondaryFixed': s.secondaryFixed,
          'secondaryFixedDim': s.secondaryFixedDim,
          'onSecondaryFixed': s.onSecondaryFixed,
          'onSecondaryFixedVariant': s.onSecondaryFixedVariant,
          'tertiary': s.tertiary,
          'onTertiary': s.onTertiary,
          'tertiaryContainer': s.tertiaryContainer,
          'onTertiaryContainer': s.onTertiaryContainer,
          'tertiaryFixed': s.tertiaryFixed,
          'tertiaryFixedDim': s.tertiaryFixedDim,
          'onTertiaryFixed': s.onTertiaryFixed,
          'onTertiaryFixedVariant': s.onTertiaryFixedVariant,
          'error': s.error,
          'onError': s.onError,
          'errorContainer': s.errorContainer,
          'onErrorContainer': s.onErrorContainer,
          'surface': s.surface,
          'onSurface': s.onSurface,
          'surfaceDim': s.surfaceDim,
          'surfaceBright': s.surfaceBright,
          'surfaceContainerLowest': s.surfaceContainerLowest,
          'surfaceContainerLow': s.surfaceContainerLow,
          'surfaceContainer': s.surfaceContainer,
          'surfaceContainerHigh': s.surfaceContainerHigh,
          'surfaceContainerHighest': s.surfaceContainerHighest,
          'onSurfaceVariant': s.onSurfaceVariant,
          'outline': s.outline,
          'outlineVariant': s.outlineVariant,
          'shadow': s.shadow,
          'scrim': s.scrim,
          'inverseSurface': s.inverseSurface,
          'onInverseSurface': s.onInverseSurface,
          'inversePrimary': s.inversePrimary,
          'surfaceTint': s.surfaceTint,
        };
        for (final e in roles.entries) {
          expect(allowed, contains(e.value), reason: e.key);
        }
      });

      test('text styles use the two bundled families', () {
        final t = theme.textTheme;
        for (final style in [t.headlineLarge, t.titleLarge]) {
          expect(style!.fontFamily, TiedFonts.display);
        }
        for (final style in [
          t.titleMedium,
          t.bodyMedium,
          t.bodySmall,
          t.labelLarge,
        ]) {
          expect(style!.fontFamily, TiedFonts.text);
        }
        expect(t.headlineLarge!.fontSize, TiedTypeScale.screenTitle);
        expect(t.titleLarge!.fontSize, TiedTypeScale.sectionTitle);
        expect(t.titleMedium!.fontSize, TiedTypeScale.rowTitle);
        expect(t.bodyMedium!.fontSize, TiedTypeScale.body);
        expect(t.bodySmall!.fontSize, TiedTypeScale.muted);
        expect(t.bodySmall!.color, p.onSurfaceMuted);
      });

      testWidgets('Material components resolve to token colours', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Column(
                children: [
                  FilledButton(onPressed: () {}, child: const Text('filled')),
                  OutlinedButton(
                    onPressed: () {},
                    child: const Text('outlined'),
                  ),
                  const Card(child: Text('card')),
                  const Divider(),
                  const TextField(),
                ],
              ),
            ),
          ),
        );

        Material materialOf(Type button) => tester.widget<Material>(
          find
              .descendant(
                of: find.byType(button),
                matching: find.byType(Material),
              )
              .first,
        );
        Color textColor(String text) => tester
            .renderObject<RenderParagraph>(find.text(text))
            .text
            .style!
            .color!;

        final filled = materialOf(FilledButton);
        expect(filled.color, p.accent);
        expect(textColor('filled'), p.onAccent);
        expect(
          tester.getSize(find.byType(FilledButton)).height,
          TiedSizes.button,
        );
        expect(
          (filled.shape! as RoundedRectangleBorder).borderRadius,
          const BorderRadius.all(Radius.circular(TiedRadii.control)),
        );

        final outlined = materialOf(OutlinedButton);
        expect((outlined.shape! as OutlinedBorder).side.color, p.onSurface);
        expect(textColor('outlined'), p.onSurface);

        final card = materialOf(Card);
        expect(card.color, p.surface);
        expect(card.elevation, 0);

        final decoration = tester.widget<InputDecorator>(
          find.byType(InputDecorator),
        );
        expect(
          decoration.decoration.fillColor ??
              theme.inputDecorationTheme.fillColor,
          p.surface,
        );
      });
    });
  }

  test(
    'Noir et blanc: the others take a dark avatar so the viewer stays distinct',
    () {
      final nb = TiedPalette.of(AppearanceMode.noirEtBlanc);
      expect(nb.accent, isNot(nb.avatarFill));
      expect(nb.avatarFill, nb.outline);
      for (final mode in AppearanceMode.values.skip(1)) {
        expect(
          TiedPalette.of(mode).avatarFill,
          isNot(nb.avatarFill),
          reason: mode.id,
        );
      }
    },
  );

  test('the theme of a mode is built once', () {
    expect(
      identical(
        tiedTheme(AppearanceMode.cacao),
        tiedTheme(AppearanceMode.cacao),
      ),
      isTrue,
    );
  });
}
