import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/tied_tokens.dart';

import '../support/contrast.dart';

/// The Dart tokens must equal `docs/design/tokens.md`, the single reference.
void main() {
  final doc = File('docs/design/tokens.md').readAsStringSync();

  List<String> hexes(String line) =>
      RegExp(r'`(#[0-9A-Fa-f]{6})`')
          .allMatches(line)
          .map((m) => m[1]!)
          .toList();

  String rowStartingWith(String start) => doc
      .split('\n')
      .firstWhere((l) => l.startsWith('| $start'), orElse: () => '');

  const docNames = {
    AppearanceMode.noirEtBlanc: 'Noir et blanc ·',
    AppearanceMode.minuit: 'Minuit',
    AppearanceMode.amethyste: 'Améthyste',
    AppearanceMode.foret: 'Forêt',
    AppearanceMode.encre: 'Encre',
    AppearanceMode.cacao: 'Cacao',
    AppearanceMode.or: 'Or ·',
  };

  test('there are seven modes and Noir et blanc is the fallback', () {
    expect(AppearanceMode.values, hasLength(7));
    expect(AppearanceMode.fallback, AppearanceMode.noirEtBlanc);
    expect(AppearanceMode.values.map((m) => m.id).toSet(), hasLength(7));
  });

  for (final mode in AppearanceMode.values) {
    test('${mode.id}: the seven roles equal tokens.md', () {
      final row = hexes(rowStartingWith(docNames[mode]!));
      final p = TiedPalette.of(mode);
      expect(row, hasLength(7), reason: 'row of ${mode.id} in tokens.md');
      expect(
        [
          p.background,
          p.surface,
          p.onSurface,
          p.onSurfaceMuted,
          p.accent,
          p.onAccent,
          p.outline,
        ].map(hex).toList(),
        row,
      );
    });
  }

  test('avatar colours equal tokens.md', () {
    final noir = hexes(rowStartingWith('Noir et blanc | '));
    final others = hexes(rowStartingWith('The six other modes'));
    final nb = TiedPalette.of(AppearanceMode.noirEtBlanc);
    expect([hex(nb.avatarFill), hex(nb.onAvatar)], noir);
    for (final mode in AppearanceMode.values.skip(1)) {
      final p = TiedPalette.of(mode);
      expect([hex(p.avatarFill), hex(p.onAvatar)], others, reason: mode.id);
    }
  });

  test('error and success equal tokens.md', () {
    expect([hex(TiedColors.error)], hexes(rowStartingWith('`error`')));
    expect([hex(TiedColors.success)], hexes(rowStartingWith('`success`')));
  });

  test('type, shape and sizes equal tokens.md', () {
    expect(
      doc,
      contains(
        'screen title 34, section title 20, row title 15, '
        'body 14, muted text 12, resume pill 22',
      ),
    );
    expect(
      [
        TiedTypeScale.screenTitle,
        TiedTypeScale.sectionTitle,
        TiedTypeScale.rowTitle,
        TiedTypeScale.body,
        TiedTypeScale.muted,
        TiedTypeScale.pill,
      ],
      [34, 20, 15, 14, 12, 22],
    );
    expect(doc, contains('buttons and fields 12, cards and rows 14, hero 20'));
    expect([TiedRadii.control, TiedRadii.card, TiedRadii.hero], [12, 14, 20]);
    expect(
      doc,
      contains(
        'buttons 48 high (44 for the small size), '
        'episode cells 48, icon buttons 44',
      ),
    );
    expect(
      [
        TiedSizes.button,
        TiedSizes.smallButton,
        TiedSizes.episodeCell,
        TiedSizes.iconButton,
      ],
      [48, 44, 48, 44],
    );
    expect(doc, contains('3 px ring in the accent, 2 px offset'));
    expect([TiedSizes.focusRingWidth, TiedSizes.focusRingOffset], [3, 2]);
    expect(doc, contains('letter-spacing 0.02 em'));
    expect(TiedFonts.displayTracking, 0.02);
    expect(doc, contains('Spacing: 4, 8, 12, 16, 24'));
    expect(
      [
        TiedSpacing.xs,
        TiedSpacing.sm,
        TiedSpacing.md,
        TiedSpacing.lg,
        TiedSpacing.xl,
      ],
      [4, 8, 12, 16, 24],
    );
  });
}
