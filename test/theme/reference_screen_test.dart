import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/tied_app.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/tied_theme.dart';
import 'package:tied/theme/tied_tokens.dart';

import '../support/fonts.dart';
import '../support/reference/reference_labels.dart';
import '../support/reference/reference_screen.dart';

Future<void> pumpReference(
  WidgetTester tester,
  AppearanceMode mode, {
  ReferenceLabels labels = ReferenceLabels.fr,
  Size size = const Size(390, 1140),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: tiedTheme(mode),
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: TiedApp.localizationsDelegates,
      home: Scaffold(body: ReferenceScreen(labels: labels)),
    ),
  );
}

/// Type, position and size of every box drawn, in paint order.
List<String> _geometry(WidgetTester tester) {
  final boxes = <String>[];
  void visit(RenderObject object) {
    if (object is RenderBox && object.hasSize && object.attached) {
      final origin = object.localToGlobal(Offset.zero);
      boxes.add(
        '${object.runtimeType} ${origin.dx},${origin.dy} ${object.size}',
      );
    }
    object.visitChildren(visit);
  }

  visit(tester.renderObject(find.byType(ReferenceScreen)));
  return boxes;
}

void main() {
  setUpAll(loadTiedFonts);

  testWidgets(
    'only colours differ between the seven modes: same boxes, same places',
    (tester) async {
      await pumpReference(tester, AppearanceMode.noirEtBlanc);
      final reference = _geometry(tester);
      expect(reference.length, greaterThan(100));

      for (final mode in AppearanceMode.values.skip(1)) {
        await pumpReference(tester, mode);
        expect(_geometry(tester), reference, reason: mode.id);
      }
    },
  );

  for (final mode in AppearanceMode.values) {
    testWidgets('${mode.id}: the screen is drawn with the tokens of the mode', (
      tester,
    ) async {
      await pumpReference(tester, mode);
      final p = TiedPalette.of(mode);

      Color textColor(String text) => tester
          .renderObject<RenderParagraph>(find.text(text))
          .text
          .style!
          .color!;
      Set<Color?> fills(Finder scope) => tester
          .widgetList<Container>(
            find.descendant(of: scope, matching: find.byType(Container)),
          )
          .map(
            (c) => switch (c.decoration) {
              final BoxDecoration d => d.color,
              final ShapeDecoration d => d.color,
              _ => c.color,
            },
          )
          .toSet();

      expect(
        Theme.of(tester.element(find.byType(ReferenceScreen)))
            .scaffoldBackgroundColor,
        p.background,
      );
      expect(textColor('TIED'), p.onSurface);
      expect(textColor('LES CORBEAUX'), p.accent, reason: 'room label');
      expect(
        textColor('REPRISE · ÉPISODE 10'),
        p.onAccent,
        reason: 'pill text',
      );
      expect(textColor('Confirmer une séance'), p.onAccent);
      expect(textColor('Rattraper'), p.onSurface);
      expect(textColor('Solo · ép. 12'), p.onSurfaceMuted);
      expect(textColor('ACCUEIL'), p.accent, reason: 'active destination');
      expect(textColor('SALONS'), p.onSurfaceMuted);

      final all = fills(find.byType(ReferenceScreen));
      expect(
        all,
        containsAll([p.accent, p.surface, p.background, p.avatarFill]),
      );
      // Posters keep their own colours in every mode.
      expect(
        all,
        containsAll([
          ReferencePosters.haikyu,
          ReferencePosters.frieren,
          ReferencePosters.danDaDan,
          ReferencePosters.eightySix,
        ]),
      );
    });
  }

  for (final labels in [ReferenceLabels.fr, ReferenceLabels.en]) {
    testWidgets(
      'no overflow at 320 wide with text twice as large (${labels.destinations.first})',
      (tester) async {
        await pumpReference(
          tester,
          AppearanceMode.cacao,
          labels: labels,
          size: const Size(320, 640),
          textScale: 2,
        );
        expect(tester.takeException(), isNull);
        await tester.drag(
          find.byType(Scrollable).first,
          const Offset(0, -3000),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );
  }
}
