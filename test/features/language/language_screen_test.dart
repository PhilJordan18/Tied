import 'dart:ui' show CheckedState;

import 'package:flutter/semantics.dart'
    show LocaleStringAttribute, SemanticsData;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/language/interface_language_provider.dart';
import 'package:tied/features/language/language_screen.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/appearance_mode_provider.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';

Finder _row(AppLanguage? language) =>
    find.byKey(ValueKey('language-row-${LanguageScreen.rowId(language)}'));

SemanticsData _rowSemantics(WidgetTester tester, AppLanguage? language) =>
    tester
        .getSemantics(
          find
              .ancestor(of: _row(language), matching: find.byType(Semantics))
              .first,
        )
        .getSemanticsData();

bool _checked(WidgetTester tester, AppLanguage? language) =>
    _rowSemantics(tester, language).flagsCollection.isChecked ==
    CheckedState.isTrue;

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(LanguageScreen)));

void _device(WidgetTester tester, Locale locale) {
  tester.platformDispatcher.localesTestValue = [locale];
  addTearDown(tester.platformDispatcher.clearLocalesTestValue);
}

void main() {
  setUpAll(loadTiedFonts);

  testWidgets('three choices; with nothing saved the device is followed', (
    tester,
  ) async {
    _device(tester, const Locale('fr', 'CA'));
    await pumpApp(tester, language: null, location: '/me/language');

    expect(find.text('LANGUE'), findsOneWidget);
    expect(find.text('Suivre l’appareil'), findsOneWidget);
    expect(find.text('Actuellement : Français'), findsOneWidget);
    expect(find.text('Français'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    expect(_checked(tester, null), isTrue);
    expect(_checked(tester, AppLanguage.fr), isFalse);
    expect(_checked(tester, AppLanguage.en), isFalse);
    expect(find.text('Active'), findsOneWidget);
  });

  testWidgets('choosing English changes every label at once, and nothing '
      'else', (tester) async {
    _device(tester, const Locale('fr', 'CA'));
    final appearance = await pumpApp(
      tester,
      language: null,
      location: '/me/language',
      stored: AppearanceMode.cacao,
    );
    expect(find.text('SALONS'), findsOneWidget);

    await tester.tap(_row(AppLanguage.en));
    await tester.pump();

    // The page, the shell and the language of the framework itself.
    expect(find.text('LANGUAGE'), findsOneWidget);
    expect(find.text('Follow the device'), findsOneWidget);
    expect(find.text('Currently: Français'), findsOneWidget);
    expect(find.text('ROOMS'), findsOneWidget);
    expect(find.text('SALONS'), findsNothing);
    final context = tester.element(find.byType(LanguageScreen));
    expect(Localizations.localeOf(context), const Locale('en'));
    expect(MaterialLocalizations.of(context).cancelButtonLabel, 'Cancel');
    expect(_checked(tester, AppLanguage.en), isTrue);

    // Languages keep their own name in either interface language.
    expect(find.text('Français'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);

    // Nothing else moved: the page, the mode, what is stored for the mode.
    expect(location(tester), '/me/language');
    expect(
      _container(tester).read(appearanceModeProvider),
      AppearanceMode.cacao,
    );
    expect(appearance.read(), AppearanceMode.cacao);
    expect(_container(tester).read(interfaceLanguageProvider), AppLanguage.en);
    expect(
      _container(tester).read(interfaceLanguageStoreProvider).read(),
      AppLanguage.en,
    );
  });

  testWidgets('Material’s own strings are in French when the interface is', (
    tester,
  ) async {
    await pumpApp(tester, language: AppLanguage.fr, location: '/me/language');
    final context = tester.element(find.byType(LanguageScreen));
    expect(Localizations.localeOf(context), const Locale('fr'));
    expect(MaterialLocalizations.of(context).cancelButtonLabel, 'Annuler');
  });

  testWidgets('a saved choice wins over the device, and "follow the device" '
      'returns to it', (tester) async {
    _device(tester, const Locale('en', 'US'));
    await pumpApp(tester, language: AppLanguage.fr, location: '/me/language');
    expect(find.text('LANGUE'), findsOneWidget);
    expect(find.text('Actuellement : English'), findsOneWidget);
    expect(_checked(tester, AppLanguage.fr), isTrue);

    await tester.tap(_row(null));
    await tester.pump();
    expect(find.text('LANGUAGE'), findsOneWidget);
    expect(_checked(tester, null), isTrue);
    expect(_container(tester).read(interfaceLanguageProvider), isNull);
    expect(
      _container(tester).read(interfaceLanguageStoreProvider).read(),
      isNull,
    );
  });

  testWidgets('the choice does not change the address, in either language', (
    tester,
  ) async {
    await pumpApp(tester, language: AppLanguage.en, location: '/me/language');
    expect(location(tester), '/me/language');
    await tester.tap(_row(AppLanguage.fr));
    await tester.pump();
    expect(location(tester), '/me/language');
  });

  testWidgets('one radio group: names, positions and arrow keys', (
    tester,
  ) async {
    _device(tester, const Locale('en'));
    await pumpApp(tester, language: AppLanguage.fr, location: '/me/language');

    final device = _rowSemantics(tester, null);
    expect(device.label, 'Suivre l’appareil, Actuellement : English');
    expect(device.value, '1 sur 3');
    final french = _rowSemantics(tester, AppLanguage.fr);
    expect(french.label, 'Français');
    // Each language name is said with the voice of that language.
    expect(
      french.attributedLabel.attributes.single,
      isA<LocaleStringAttribute>()
          .having((a) => a.locale, 'locale', const Locale('fr'))
          .having((a) => a.range, 'range', const TextRange(start: 0, end: 8)),
    );
    final spoken =
        device.attributedLabel.attributes.single as LocaleStringAttribute;
    expect(spoken.locale, const Locale('en'));
    expect(spoken.range.textInside(device.label), 'English');
    expect(french.value, '2 sur 3');
    expect(french.flagsCollection.isInMutuallyExclusiveGroup, isTrue);
    expect(find.bySemanticsLabel('Langue de l’interface'), findsOneWidget);

    // Tab: bell, avatar, back link, then the group as a single stop.
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(_checked(tester, AppLanguage.en), isTrue);
    expect(find.text('LANGUAGE'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(_checked(tester, null), isTrue, reason: 'wraps round');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(_checked(tester, AppLanguage.en), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(focusedLabel(), 'nav-rooms', reason: 'Tab leaves the group');
  });

  testWidgets('reached from the profile, and back', (tester) async {
    await pumpApp(tester, language: AppLanguage.fr, location: '/me');
    await tester.tap(find.text('Langue de l’interface'));
    await tester.pumpAndSettle();
    expect(location(tester), '/me/language');
    expect(find.byType(LanguageScreen), findsOneWidget);
    expect(isSelected(tester, 'profile'), isTrue);

    await tester.tap(find.bySemanticsLabel('Retour au profil'));
    await tester.pumpAndSettle();
    expect(location(tester), '/me');
  });

  for (final language in AppLanguage.values) {
    testWidgets('no overflow at 320 wide with text twice as large '
        '(${language.name})', (tester) async {
      await pumpApp(
        tester,
        language: language,
        location: '/me/language',
        size: const Size(320, 640),
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        _row(AppLanguage.en),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(_row(AppLanguage.en));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }
}
