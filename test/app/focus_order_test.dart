import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/adaptive_shell.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/tied_theme.dart';

import '../support/l10n.dart';
import '../support/touch.dart';
import 'support.dart';

/// Where the keyboard is after each change of page (#10). Only Tab,
/// Shift+Tab, Enter and Escape are used.

final _fr = l10nOf(AppLanguage.fr);

/// The name of the control that has the focus, null when none has it.
String? _focused(WidgetTester tester) {
  final node = FocusManager.instance.primaryFocus;
  if (node == null || node is FocusScopeNode) return null;
  return touchAreas(tester)
      .where((area) => area.rect.contains(node.rect.center))
      .lastOrNull
      ?.label;
}

Future<String?> _tab(WidgetTester tester, {bool back = false}) async {
  if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
  await tester.pump();
  return _focused(tester);
}

/// Goes to [label] with Tab, then presses Enter.
Future<void> _enter(WidgetTester tester, String label) async {
  for (var i = 0; !(_focused(tester)?.startsWith(label) ?? false); i++) {
    expect(i, lessThan(40), reason: '$label is out of reach');
    await _tab(tester);
  }
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
}

void main() {
  for (final width in [390.0, 1280.0]) {
    Future<void> open(WidgetTester tester, String path) => pumpApp(
      tester,
      language: AppLanguage.fr,
      location: path,
      size: Size(width, 1000),
      session: MemorySessionGate(Fx.phil),
      destinations: null,
      overrides: [playlistShownProvider.overrideWithValue(true)],
    );
    final room = AppPaths.room(Fx.lesCorbeaux);
    final navigation = [
      _fr.shellHome,
      _fr.shellRooms,
      _fr.shellDiscover,
      // That of the sample data.
      _fr.notificationsBell(2),
      _fr.shellProfileAndSettings,
    ];

    group('$width wide', () {
      testWidgets('the first Tab starts with the navigation', (tester) async {
        await open(tester, AppPaths.rooms);
        expect(navigation, contains(await _tab(tester)));
      });

      testWidgets('a page is opened: the next Tab enters it, and Shift+Tab '
          'goes to the profile button before it', (tester) async {
        await open(tester, AppPaths.rooms);
        await _enter(tester, 'Les Corbeaux');
        expect(location(tester), room);
        expect(_focused(tester), isNull, reason: 'nothing takes it by itself');
        expect(await _tab(tester), _fr.shellBackToRooms);

        await _enter(tester, _fr.historyTitle);
        expect(location(tester), AppPaths.history(Fx.lesCorbeaux));
        expect(await _tab(tester, back: true), _fr.shellProfileAndSettings);
        expect(navigation, isNot(contains(await _tab(tester))));
      });

      testWidgets('from Home, a room, back: each time the next Tab enters '
          'the page', (tester) async {
        await open(tester, AppPaths.home);
        await _enter(tester, 'salon ');
        expect(location(tester), startsWith('${AppPaths.rooms}/'));
        expect(await _tab(tester), _fr.shellBackToRooms);

        await _enter(tester, _fr.shellBackToRooms);
        expect(location(tester), AppPaths.rooms);
        expect(navigation, isNot(contains(_focused(tester))));
        expect(navigation, isNot(contains(await _tab(tester))));
      });

      testWidgets('back on the list or on the profile: "Profile and settings" '
          'does not take the focus, and the next Tab enters the page', (
        tester,
      ) async {
        await open(tester, AppPaths.rooms);
        await _enter(tester, 'Les Corbeaux');
        await _enter(tester, _fr.shellBackToRooms);
        expect(location(tester), AppPaths.rooms);
        expect(navigation, isNot(contains(_focused(tester))));
        expect(_focused(tester), startsWith('Les Corbeaux'));
        expect(navigation, isNot(contains(await _tab(tester))));

        await _enter(tester, _fr.shellProfileAndSettings);
        await _enter(tester, _fr.shellAppearance);
        await _enter(tester, 'Retour');
        expect(location(tester), AppPaths.profile);
        expect(navigation, isNot(contains(_focused(tester))));
        expect(navigation, isNot(contains(await _tab(tester))));
      });

      testWidgets('Tab never stops on the page hidden under this one', (
        tester,
      ) async {
        // Reached from the page before: opened by its address, a page does not
        // show the fault.
        for (final (from, control) in [
          (room, _fr.historyTitle),
          (AppPaths.title(Fx.haikyu), _fr.soloWatched),
          (AppPaths.profile, _fr.shellAppearance),
        ]) {
          await tester.pumpWidget(const SizedBox());
          await open(tester, from);
          await _enter(tester, control);
          final path = location(tester);
          expect(path, isNot(from));
          await _tab(tester);
          final first = FocusManager.instance.primaryFocus!;
          for (var i = 0; ; i++) {
            expect(i, lessThan(80), reason: path);
            await _tab(tester);
            final at = FocusManager.instance.primaryFocus!;
            expect(
              ModalRoute.of(at.context!)?.isCurrent ?? true,
              isTrue,
              reason: '$path, stop ${i + 2}: ${at.rect}',
            );
            if (at == first) break;
          }
        }
      });

      testWidgets('after "Done" on what was watched alone, the focus is on '
          'the button that opened it', (tester) async {
        await open(tester, AppPaths.title(Fx.haikyu));
        await _enter(tester, _fr.soloWatched);
        expect(location(tester), startsWith(AppPaths.watched(Fx.haikyu)));
        await _enter(tester, 'Confirmer');
        await _enter(tester, _fr.sessionDone);
        expect(location(tester), AppPaths.title(Fx.haikyu));
        expect(_focused(tester), _fr.soloWatched);
      });

      testWidgets('after "Start" the focus is on the title, and Tab goes on '
          'from there', (tester) async {
        await open(tester, room);
        await _enter(tester, _fr.currentStart('Haikyu!!'));
        expect(await _tab(tester), _fr.playlistOptions('Haikyu!!'));
      });

      testWidgets('a destination keeps the focus', (tester) async {
        await open(tester, AppPaths.rooms);
        await _enter(tester, _fr.shellDiscover);
        expect(location(tester), AppPaths.discover);
        expect(_focused(tester), _fr.shellDiscover);
      });

      testWidgets('a page that takes the focus by itself keeps it', (
        tester,
      ) async {
        await open(tester, AppPaths.rooms);
        await _enter(tester, _fr.roomCreate);
        expect(location(tester), AppPaths.newRoom);
        expect(
          FocusManager.instance.primaryFocus!.context!
              .findAncestorWidgetOfExactType<TextField>(),
          isNotNull,
        );
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('an open sheet keeps the focus, and gives it back', (
        tester,
      ) async {
        await open(tester, room);
        final options = _fr.orderHandleOptions('Haikyu!!');
        await _enter(tester, options);
        final sheet = {for (final area in touchAreas(tester)) area.label};
        for (var i = 0; i < sheet.length + 1; i++) {
          final at = await _tab(tester);
          expect(navigation, isNot(contains(at)));
          expect(at, isNot(_fr.shellBackToRooms));
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(_focused(tester), options);
      });

      testWidgets('a page still loading: Tab stays visible, then enters the '
          'page once it is there', (tester) async {
        setWindow(tester, Size(width, 1000));
        Future<void> show(Widget page) => tester.pumpWidget(
          MaterialApp(
            theme: tiedTheme(AppearanceMode.noirEtBlanc),
            home: AdaptiveShell(
              labels: _fr,
              current: AppDestination.rooms,
              profileCurrent: false,
              onDestination: (_) {},
              onProfile: () {},
              onNotifications: () {},
              child: page,
            ),
          ),
        );
        Widget button(String label) => Center(
          child: TextButton(onPressed: () {}, child: Text(label)),
        );
        await show(button('before'));
        while (await _tab(tester) != 'before') {}
        await show(const Text('loading'));
        await tester.pump();
        expect(_focused(tester), isNull);
        await show(button('after'));
        expect(await _tab(tester), 'after');

        await show(const Text('loading'));
        await tester.pump();
        expect(navigation, contains(await _tab(tester)));
      });
    });
  }
}
