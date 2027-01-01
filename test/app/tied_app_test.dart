import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/app/adaptive_shell.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/tied_tokens.dart';

import '../features/my_list/my_list_support.dart';
import '../support/fonts.dart';
import 'support.dart';

ColorScheme _scheme(WidgetTester tester) =>
    Theme.of(tester.element(find.byType(AdaptiveShell))).colorScheme;

void main() {
  setUpAll(loadTiedFonts);

  group('theme', () {
    testWidgets('first launch is in Noir et blanc', (tester) async {
      await pumpApp(tester, language: AppLanguage.fr);
      final palette = TiedPalette.of(AppearanceMode.noirEtBlanc);
      expect(_scheme(tester).surface, palette.background);
      expect(
        tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
        palette.background,
      );
    });

    testWidgets('the saved mode is used from the first frame', (tester) async {
      await pumpApp(
        tester,
        language: AppLanguage.fr,
        stored: AppearanceMode.cacao,
      );
      expect(
        _scheme(tester).primary,
        TiedPalette.of(AppearanceMode.cacao).accent,
      );
    });

    testWidgets(
      'choosing a mode in /me/appearance recolours the shell at once',
      (tester) async {
        final store = await pumpApp(
          tester,
          language: AppLanguage.fr,
          location: '/me/appearance',
          size: const Size(390, 1600),
        );
        await tester.tap(find.byKey(const ValueKey('appearance-row-foret')));
        await tester.pump();

        final palette = TiedPalette.of(AppearanceMode.foret);
        expect(store.read(), AppearanceMode.foret);
        expect(_scheme(tester).primary, palette.accent);
        expect(tester.widget<Material>(bar).color, palette.surface);
        expect(location(tester), '/me/appearance', reason: 'the page stays');
      },
    );
  });

  group('language', () {
    testWidgets('a saved choice wins over the device', (tester) async {
      tester.platformDispatcher.localesTestValue = const [Locale('fr', 'CA')];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      await pumpApp(tester, language: AppLanguage.en);
      expect(heading(tester), 'Rooms');
    });

    for (final (locale, title) in [
      (const Locale('fr', 'CA'), 'Salons'),
      (const Locale('fr', 'FR'), 'Salons'),
      (const Locale('en', 'CA'), 'Rooms'),
      (const Locale('es', 'MX'), 'Rooms'),
    ]) {
      testWidgets('with nothing saved, a device in $locale shows "$title"', (
        tester,
      ) async {
        tester.platformDispatcher.localesTestValue = [locale];
        addTearDown(tester.platformDispatcher.clearLocalesTestValue);
        await pumpApp(tester, language: null);
        expect(heading(tester), title);
      });
    }

    test('only the first device language counts', () {
      expect(
        AppLanguage.fromLocales(const [Locale('en'), Locale('fr')]),
        AppLanguage.en,
      );
      expect(AppLanguage.fromLocales(const []), AppLanguage.en);
    });

    testWidgets('the language follows the device when it changes', (
      tester,
    ) async {
      tester.platformDispatcher.localesTestValue = const [Locale('en')];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      await pumpApp(tester, language: null, location: '/rooms');
      expect(heading(tester), 'Rooms');

      tester.platformDispatcher.localesTestValue = const [Locale('fr')];
      await tester.pumpAndSettle();
      expect(heading(tester), 'Salons');
      expect(location(tester), '/rooms', reason: 'the page stays');
    });
  });

  group('keyboard through a page', () {
    testWidgets(
      'Tab goes bell, avatar, page controls, then the bar; and back',
      (tester) async {
        await pumpApp(tester, language: AppLanguage.fr, location: '/me');
        Future<String?> press(
          LogicalKeyboardKey key, {
          bool shift = false,
        }) async {
          if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
          await tester.sendKeyEvent(key);
          if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
          await tester.pump();
          return focusedLabel();
        }

        expect(await press(LogicalKeyboardKey.tab), 'nav-notifications');
        expect(await press(LogicalKeyboardKey.tab), 'nav-profile');
        final inPage = await press(LogicalKeyboardKey.tab);
        expect(inPage, isNot(startsWith('nav-')), reason: 'the name (#15)');
        final second = await press(LogicalKeyboardKey.tab);
        expect(second, isNot(startsWith('nav-')), reason: 'the language');
        final third = await press(LogicalKeyboardKey.tab);
        expect(third, isNot(startsWith('nav-')), reason: 'the appearance');
        final fourth = await press(LogicalKeyboardKey.tab);
        expect(fourth, isNot(startsWith('nav-')), reason: 'the data (#175)');
        final fifth = await press(LogicalKeyboardKey.tab);
        expect(
          fifth,
          isNot(startsWith('nav-')),
          reason: 'Se déconnecter (#14)',
        );
        expect(await press(LogicalKeyboardKey.tab), 'nav-rooms');
        expect(await press(LogicalKeyboardKey.tab, shift: true), fifth);
        expect(await press(LogicalKeyboardKey.tab, shift: true), fourth);
        expect(await press(LogicalKeyboardKey.tab, shift: true), third);
        expect(await press(LogicalKeyboardKey.tab, shift: true), second);
        expect(await press(LogicalKeyboardKey.tab, shift: true), inPage);
        expect(await press(LogicalKeyboardKey.tab, shift: true), 'nav-profile');
        await press(LogicalKeyboardKey.tab, shift: true);
        expect(
          await press(LogicalKeyboardKey.tab, shift: true),
          'nav-discover',
          reason: 'wraps round',
        );

        // The page control works from the keyboard.
        await press(LogicalKeyboardKey.tab);
        await press(LogicalKeyboardKey.tab);
        await press(LogicalKeyboardKey.tab);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(location(tester), '/me/name');
      },
    );

    testWidgets(
      'the appearance selector stays one stop, then Tab reaches the bar',
      (tester) async {
        final store = await pumpApp(
          tester,
          language: AppLanguage.fr,
          location: '/me/appearance',
          size: const Size(390, 1600),
        );
        final stops = <String?>[];
        for (var i = 0; i < 5; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          stops.add(focusedLabel());
        }
        expect(stops.take(2), ['nav-notifications', 'nav-profile']);
        expect(
          stops.last,
          'nav-rooms',
          reason: 'back link, selector, then bar',
        );

        await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(store.read(), AppearanceMode.minuit);
      },
    );

    testWidgets('pages of the other branches are not tab stops', (
      tester,
    ) async {
      await pumpApp(
        tester,
        language: AppLanguage.fr,
        location: '/me',
        destinations: AppDestination.values,
        // Empty: one button.
        overrides: [
          myListRepositoryProvider.overrideWithValue(FakeList()),
          rewatchRepositoryProvider.overrideWithValue(FakePins(FakeList())),
        ],
      );
      await tester.tap(nav('myList'));
      await tester.pumpAndSettle();
      final stops = <String?>[];
      for (var i = 0; i < 7; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        stops.add(focusedLabel());
      }
      expect(stops, [
        'nav-notifications',
        'nav-profile',
        'list-main',
        'nav-home',
        'nav-rooms',
        'nav-discover',
        'nav-myList',
      ]);
    });
  });

  testWidgets('the browser tab names the page', (tester) async {
    final titles = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemChrome.setApplicationSwitcherDescription') {
          titles.add((call.arguments as Map)['label'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await pumpApp(tester, language: AppLanguage.fr);
    expect(titles.last, 'Salons · Tied');
    await tester.tap(nav('discover'));
    await tester.pumpAndSettle();
    expect(titles.last, 'Découvrir · Tied');
    await tester.tap(nav('profile'));
    await tester.pumpAndSettle();
    expect(titles.last, 'Profil · Tied');
  });
}
