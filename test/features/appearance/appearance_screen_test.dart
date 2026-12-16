import 'dart:ui' show CheckedState;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/tied_app.dart';
import 'package:tied/features/appearance/appearance_screen.dart';
import 'package:tied/features/appearance/appearance_strings.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/appearance_mode_provider.dart';
import 'package:tied/theme/appearance_store.dart';
import 'package:tied/theme/tied_focus_ring.dart';
import 'package:tied/theme/tied_theme.dart';
import 'package:tied/theme/tied_tokens.dart';

import '../../support/fonts.dart';
import '../../support/l10n.dart';

/// Hosts the selector the way the shell will: the theme follows the provider.
class _Host extends ConsumerWidget {
  const _Host({required this.language});

  final AppLanguage language;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp(
      locale: language.locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: TiedApp.localizationsDelegates,
      theme: tiedTheme(ref.watch(appearanceModeProvider)),
      themeAnimationDuration: Duration.zero,
      home: Scaffold(
        body: Column(
          children: [
            TextButton(onPressed: () {}, child: const Text('before')),
            const Expanded(child: AppearanceScreen()),
            TextButton(onPressed: () {}, child: const Text('after')),
          ],
        ),
      ),
    );
  }
}

Future<MemoryAppearanceStore> _pump(
  WidgetTester tester, {
  AppLanguage language = AppLanguage.fr,
  AppearanceMode? stored,
  Size size = const Size(390, 1400),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final store = MemoryAppearanceStore(stored);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appearanceStoreProvider.overrideWithValue(store)],
      child: _Host(language: language),
    ),
  );
  return store;
}

Finder _row(AppearanceMode mode) =>
    find.byKey(ValueKey('appearance-row-${mode.id}'));

ThemeData _theme(WidgetTester tester) =>
    Theme.of(tester.element(find.byType(AppearanceScreen)));

BorderSide _outline(WidgetTester tester, AppearanceMode mode) =>
    (tester.widget<Material>(_row(mode)).shape! as RoundedRectangleBorder).side;

SemanticsNode _semantics(WidgetTester tester, AppearanceMode mode) =>
    tester.getSemantics(
      find.ancestor(of: _row(mode), matching: find.byType(Semantics)).first,
    );

void main() {
  setUpAll(loadTiedFonts);

  testWidgets('first launch shows the seven modes with Noir et blanc active', (
    tester,
  ) async {
    await _pump(tester);
    final labels = l10nOf(AppLanguage.fr);

    for (final mode in AppearanceMode.values) {
      expect(find.text(labels.modeName(mode)), findsOneWidget);
      expect(find.text(labels.modeDescription(mode)), findsOneWidget);
    }
    expect(find.text('Mode par défaut'), findsOneWidget);
    expect(find.text('Actif'), findsOneWidget);
    expect(
      find.descendant(
        of: _row(AppearanceMode.noirEtBlanc),
        matching: find.text('Actif'),
      ),
      findsOneWidget,
    );
    expect(
      _theme(tester).extension<TiedTheme>()!.mode,
      AppearanceMode.noirEtBlanc,
    );
  });

  testWidgets('choosing a row applies the mode at once and saves it', (
    tester,
  ) async {
    final store = await _pump(tester);

    await tester.tap(_row(AppearanceMode.cacao));
    await tester.pump();

    final theme = _theme(tester);
    final cacao = TiedPalette.of(AppearanceMode.cacao);
    expect(theme.extension<TiedTheme>()!.mode, AppearanceMode.cacao);
    expect(theme.scaffoldBackgroundColor, cacao.background);
    expect(store.read(), AppearanceMode.cacao);

    // The preview block is drawn in the new mode.
    final filled = tester.widget<Material>(
      find
          .descendant(
            of: find.byType(FilledButton),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(filled.color, cacao.accent);

    // No Apply step, and the way back is another row.
    expect(find.byType(FilledButton), findsOneWidget);
    await tester.tap(_row(AppearanceMode.noirEtBlanc));
    await tester.pump();
    expect(
      _theme(tester).extension<TiedTheme>()!.mode,
      AppearanceMode.noirEtBlanc,
    );
    expect(store.read(), AppearanceMode.noirEtBlanc);
  });

  testWidgets(
    'the active row is told by radio, outline and tag, not by colour alone',
    (tester) async {
      await _pump(tester, stored: AppearanceMode.foret);
      final scheme = _theme(tester).colorScheme;

      // Outline: a state outline, in the colour that reaches 3:1.
      expect(_outline(tester, AppearanceMode.foret).color, scheme.outline);
      expect(
        _outline(tester, AppearanceMode.foret).width,
        TiedSizes.stateOutline,
      );
      expect(
        _outline(tester, AppearanceMode.minuit).color,
        scheme.surfaceContainer,
      );

      // Tag.
      expect(
        find.descendant(
          of: _row(AppearanceMode.foret),
          matching: find.text('Actif'),
        ),
        findsOneWidget,
      );
      expect(find.text('Actif'), findsOneWidget);

      // Radio: checked for the active row only.
      for (final mode in AppearanceMode.values) {
        final data = _semantics(tester, mode).getSemanticsData();
        expect(
          data.flagsCollection.isChecked,
          mode == AppearanceMode.foret
              ? CheckedState.isTrue
              : CheckedState.isFalse,
          reason: mode.id,
        );
        expect(
          data.flagsCollection.isInMutuallyExclusiveGroup,
          isTrue,
          reason: mode.id,
        );
      }

      // Rows do not move when the selection changes.
      final before = tester.getRect(_row(AppearanceMode.or));
      await tester.tap(_row(AppearanceMode.encre));
      await tester.pump();
      expect(tester.getRect(_row(AppearanceMode.or)), before);
    },
  );

  testWidgets(
    'each row shows the swatch of its own mode, whatever mode is active',
    (tester) async {
      await _pump(tester, stored: AppearanceMode.or);
      for (final mode in AppearanceMode.values) {
        final own = TiedPalette.of(mode);
        final colors = tester
            .widgetList<Container>(
              find.descendant(of: _row(mode), matching: find.byType(Container)),
            )
            .map((c) => (c.decoration as BoxDecoration?)?.color)
            .toSet();
        expect(
          colors,
          containsAll([own.background, own.surface, own.accent]),
          reason: mode.id,
        );
      }
    },
  );

  testWidgets(
    'screen reader: name, description, state and position, in French and English',
    (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, stored: AppearanceMode.cacao);
      var data = _semantics(tester, AppearanceMode.cacao).getSemanticsData();
      expect(data.label, 'Cacao, Marron et rose');
      expect(data.value, '6 sur 7');
      expect(data.flagsCollection.isChecked, CheckedState.isTrue);
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      expect(find.bySemanticsLabel('Aperçu du mode'), findsOneWidget);

      await _pump(
        tester,
        language: AppLanguage.en,
        stored: AppearanceMode.cacao,
      );
      data = _semantics(tester, AppearanceMode.cacao).getSemanticsData();
      expect(data.label, 'Cocoa, Brown and pink');
      expect(data.value, '6 of 7');
      expect(find.text('Active'), findsOneWidget);
      expect(find.text('APPEARANCE'), findsOneWidget);
      handle.dispose();
    },
  );

  testWidgets('a screen reader can choose a mode', (tester) async {
    final handle = tester.ensureSemantics();
    final store = await _pump(tester);
    tester.semantics.tap(find.semantics.byLabel('Minuit, Bleu nuit'));
    await tester.pump();
    expect(store.read(), AppearanceMode.minuit);
    handle.dispose();
  });

  testWidgets(
    'keyboard: one tab stop, arrows move and select, Tab leaves the group',
    (tester) async {
      final store = await _pump(tester);
      bool ringOn(AppearanceMode mode) => tester
          .widget<TiedFocusRingBox>(
            find.ancestor(
              of: _row(mode),
              matching: find.byType(TiedFocusRingBox),
            ),
          )
          .visible;
      String? focusedButton() {
        final context = FocusManager.instance.primaryFocus?.context;
        if (context == null) return null;
        final texts = find.descendant(
          of: find.byElementPredicate((e) => e == context),
          matching: find.byType(Text),
        );
        return texts.evaluate().isEmpty
            ? null
            : tester.widget<Text>(texts.first).data;
      }

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focusedButton(), 'before');

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(
        ringOn(AppearanceMode.noirEtBlanc),
        isTrue,
        reason: 'the group is focused, the ring is on the active row',
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(store.read(), AppearanceMode.minuit);
      expect(ringOn(AppearanceMode.minuit), isTrue);
      expect(ringOn(AppearanceMode.noirEtBlanc), isFalse);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(store.read(), AppearanceMode.amethyste);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(store.read(), AppearanceMode.noirEtBlanc);

      // Wraps around at both ends.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(store.read(), AppearanceMode.or);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(store.read(), AppearanceMode.noirEtBlanc);

      // One Tab leaves the group: the seven rows are a single stop.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focusedButton(), 'after');
      expect(AppearanceMode.values.any(ringOn), isFalse);
    },
  );

  testWidgets('the focus ring takes the accent of the mode being shown', (
    tester,
  ) async {
    await _pump(tester, stored: AppearanceMode.encre);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    final ring = find.ancestor(
      of: _row(AppearanceMode.cacao),
      matching: find.byType(TiedFocusRingBox),
    );
    expect(tester.widget<TiedFocusRingBox>(ring).visible, isTrue);
    expect(
      TiedTheme.of(tester.element(ring)).palette.accent,
      TiedPalette.of(AppearanceMode.cacao).accent,
    );
  });

  testWidgets('rows are at least 60 high and as wide as the page', (
    tester,
  ) async {
    await _pump(tester);
    for (final mode in AppearanceMode.values) {
      final size = tester.getSize(_row(mode));
      expect(
        size.height,
        greaterThanOrEqualTo(TiedSizes.selectorRow),
        reason: mode.id,
      );
      expect(size.width, 390 - 2 * TiedSpacing.lg, reason: mode.id);
    }
  });

  for (final language in AppLanguage.values) {
    testWidgets(
      'no overflow at 320 wide with text twice as large (${language.name})',
      (tester) async {
        await _pump(
          tester,
          language: language,
          size: const Size(320, 640),
          textScale: 2,
          stored: AppearanceMode.amethyste,
        );
        expect(tester.takeException(), isNull);
        // Every row can be scrolled to and stays inside the page.
        for (final mode in AppearanceMode.values) {
          await tester.scrollUntilVisible(
            _row(mode),
            200,
            scrollable: find.byType(Scrollable).first,
          );
          expect(tester.takeException(), isNull, reason: mode.id);
          final rect = tester.getRect(_row(mode));
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(320));
        }
      },
    );
  }
  testWidgets('the keyboard brings the selected row into view', (tester) async {
    await _pump(tester, size: const Size(390, 520));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final viewport = tester.getRect(find.byType(AppearanceScreen));

    for (final mode in AppearanceMode.values.skip(1)) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final row = tester.getRect(_row(mode));
      expect(row.top, greaterThanOrEqualTo(viewport.top), reason: mode.id);
      expect(row.bottom, lessThanOrEqualTo(viewport.bottom), reason: mode.id);
    }

    // Wrapping round to the first row scrolls back up to it.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final first = tester.getRect(_row(AppearanceMode.noirEtBlanc));
    expect(first.top, greaterThanOrEqualTo(viewport.top));
    expect(first.bottom, lessThanOrEqualTo(viewport.bottom));
  });

  testWidgets('keyboard focus is announced on the selected radio', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, stored: AppearanceMode.cacao);
    bool focused(AppearanceMode mode) =>
        _semantics(
          tester,
          mode,
        ).getSemanticsData().flagsCollection.isFocused.toBoolOrNull() ??
        false;

    expect(focused(AppearanceMode.cacao), isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(focused(AppearanceMode.cacao), isTrue);
    expect(focused(AppearanceMode.encre), isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(focused(AppearanceMode.encre), isTrue);
    expect(focused(AppearanceMode.cacao), isFalse);
    handle.dispose();
  });

  testWidgets('with large text the Actif tag goes under the description', (
    tester,
  ) async {
    await _pump(tester, stored: AppearanceMode.amethyste);
    final labels = l10nOf(AppLanguage.fr);
    Rect tag() => tester.getRect(find.text(labels.appearanceActive));
    Rect description() =>
        tester.getRect(find.text(labels.appearanceDescriptionAmethyste));
    expect(tag().left, greaterThan(description().right));

    await _pump(
      tester,
      stored: AppearanceMode.amethyste,
      size: const Size(320, 640),
      textScale: 2,
    );
    await tester.scrollUntilVisible(
      find.text(labels.appearanceActive),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tag().top, greaterThanOrEqualTo(description().bottom));
    // The name keeps one line: it is not broken inside the word.
    final name = tester.renderObject<RenderParagraph>(
      find.text(labels.appearanceModeAmethyste),
    );
    expect(
      name.getBoxesForSelection(
        TextSelection(
          baseOffset: 0,
          extentOffset: labels.appearanceModeAmethyste.length,
        ),
      ),
      hasLength(1),
    );
  });
}
