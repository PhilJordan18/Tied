import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/adaptive_shell.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/app/tied_app.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/fixtures/fixture_providers.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/rooms/room_provider.dart';
import 'package:tied/session/session_gate.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/tied_focus_ring.dart';
import 'package:tied/theme/tied_theme.dart';

import '../support/l10n.dart';
import '../support/touch.dart';
import 'support.dart';

/// Going back finds the control that opened the page (#226).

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

bool _ring(WidgetTester tester) => tester
    .widgetList<TiedFocusRingBox>(find.byType(TiedFocusRingBox))
    .any((ring) => ring.visible);

Future<void> _key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

Future<void> _tabTo(WidgetTester tester, String label) async {
  for (var i = 0; !(_focused(tester)?.startsWith(label) ?? false); i++) {
    expect(i, lessThan(40), reason: '$label is out of reach');
    await _key(tester, LogicalKeyboardKey.tab);
  }
}

Future<void> _enter(WidgetTester tester, String label) async {
  await _tabTo(tester, label);
  await _key(tester, LogicalKeyboardKey.enter);
}

Future<void> _press(
  WidgetTester tester,
  String label,
  PointerDeviceKind kind,
) async {
  final area = touchAreas(tester).firstWhere((a) => a.label.startsWith(label));
  await tester.tapAt(area.rect.center, kind: kind);
  await tester.pumpAndSettle();
}

/// What a screen reader does: neither a touch nor a key.
Future<void> _readerTap(WidgetTester tester, String label) async {
  final node = find.semantics
      .byPredicate(
        (node) =>
            node.label.startsWith(label) &&
            node.getSemanticsData().hasAction(SemanticsAction.tap),
      )
      .evaluate()
      .first;
  tester.binding.platformDispatcher.onSemanticsActionEvent!(
    SemanticsActionEvent(
      type: SemanticsAction.tap,
      nodeId: node.id,
      viewId: tester.view.viewId,
    ),
  );
  await tester.pumpAndSettle();
}

/// The back button of the browser: it only gives an address.
Future<void> _browser(WidgetTester tester, String to) async {
  await tester.binding.handlePushRoute(to);
  await tester.pumpAndSettle();
}

Future<void> _open(WidgetTester tester, String path, {double width = 390}) =>
    pumpApp(
      tester,
      language: AppLanguage.fr,
      location: path,
      size: Size(width, 1200),
      session: MemorySessionGate(Fx.phil),
      overrides: [playlistShownProvider.overrideWithValue(true)],
    );

final _room = AppPaths.room(Fx.lesCorbeaux);
const _computer = TargetPlatformVariant({TargetPlatform.macOS});

void main() {
  for (final width in [390.0, 1280.0]) {
    for (final (from, control, back) in [
      (AppPaths.rooms, 'Les Corbeaux', _fr.shellBackToRooms),
      (_room, _fr.historyTitle, 'Retour'),
      (_room, _fr.roomSeeMembers, 'Retour'),
      (_room, _fr.sessionConfirm, 'Retour'),
      (AppPaths.profile, _fr.nameLabel, 'Retour'),
      (AppPaths.profile, _fr.shellAppearance, 'Retour'),
      (AppPaths.profile, _fr.shellLanguage, 'Retour'),
      (AppPaths.profile, _fr.privacyTitle, 'Retour'),
      (AppPaths.title(Fx.haikyu), _fr.soloWatched, 'Retour'),
      // From a session to its correction, and back (#51).
      (AppPaths.history(Fx.lesCorbeaux), 'Corriger la séance', 'Annuler'),
    ]) {
      testWidgets('$width wide, back to $from: the focus is on "$control"', (
        tester,
      ) async {
        await _open(tester, from, width: width);
        if (control == _fr.sessionConfirm) {
          await _enter(tester, _fr.currentStart('Haikyu!!'));
        }
        void found(String way) {
          expect(location(tester), from, reason: way);
          expect(_focused(tester), startsWith(control), reason: way);
          expect(_ring(tester), isTrue, reason: way);
        }

        await _enter(tester, control);
        final page = location(tester);
        expect(page, isNot(from));
        await _enter(tester, back);
        found('its link');

        await _key(tester, LogicalKeyboardKey.enter);
        expect(location(tester), page);
        await _browser(tester, from);
        found('the browser');

        // Through the profile button, before the page.
        await _key(tester, LogicalKeyboardKey.enter);
        if (from != AppPaths.profile) {
          await _tabTo(tester, _fr.shellProfileAndSettings);
          await _key(tester, LogicalKeyboardKey.tab);
        }
        await _enter(tester, back);
        found('after the navigation');
      }, variant: _computer);
    }
  }

  testWidgets('back from another tab', (tester) async {
    await _open(tester, _room);
    await _enter(tester, _fr.playlistPropose);
    expect(location(tester), AppPaths.discover);
    await _key(tester, LogicalKeyboardKey.tab);
    await _browser(tester, _room);
    expect(_focused(tester), _fr.playlistPropose);
    expect(_ring(tester), isTrue);
  }, variant: _computer);

  testWidgets('back with the button of Android', (tester) async {
    await _open(tester, _room);
    await _enter(tester, _fr.historyTitle);
    await _key(tester, LogicalKeyboardKey.tab);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(location(tester), _room);
    expect(_focused(tester), _fr.historyTitle);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Enter held on the way back does not open the page again', (
    tester,
  ) async {
    await _open(tester, _room);
    await _enter(tester, _fr.historyTitle);
    await _tabTo(tester, 'Retour');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    expect(location(tester), _room);
    expect(_focused(tester), _fr.historyTitle);
  }, variant: _computer);

  for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.mouse]) {
    testWidgets('left with the keyboard, back with ${kind.name}: no ring', (
      tester,
    ) async {
      await _open(tester, _room);
      await _enter(tester, _fr.historyTitle);
      await _key(tester, LogicalKeyboardKey.tab);
      await _press(tester, 'Retour', kind);
      expect(location(tester), _room);
      expect(_ring(tester), isFalse);
      await _key(tester, LogicalKeyboardKey.tab);
      expect(_focused(tester), _fr.shellBackToRooms, reason: 'enters the page');
    }, variant: _computer);

    testWidgets('left with ${kind.name}, back with the keyboard: not on the '
        'control the keyboard used before', (tester) async {
      await _open(tester, _room);
      await _tabTo(tester, _fr.roomSeeMembers);
      await _press(tester, _fr.historyTitle, kind);
      expect(location(tester), AppPaths.history(Fx.lesCorbeaux));
      await _enter(tester, 'Retour');
      expect(location(tester), _room);
      expect(_focused(tester), isNull);
      await _key(tester, LogicalKeyboardKey.tab);
      expect(_focused(tester), _fr.shellBackToRooms, reason: 'enters the page');
    }, variant: _computer);
  }

  testWidgets('a screen reader that opens a page and comes back moves no '
      'focus', (tester) async {
    await _open(tester, _room);
    // A keyboard was used before, on another control.
    await _tabTo(tester, _fr.roomSeeMembers);
    await _readerTap(tester, _fr.historyTitle);
    expect(location(tester), AppPaths.history(Fx.lesCorbeaux));
    await _readerTap(tester, 'Retour');
    expect(location(tester), _room);
    expect(_focused(tester), isNull);
    expect(_ring(tester), isFalse);
  }, variant: _computer);

  testWidgets('a mouse used before the keyboard changes nothing', (
    tester,
  ) async {
    await _open(tester, AppPaths.rooms);
    await _press(tester, 'Les Corbeaux', PointerDeviceKind.mouse);
    await _enter(tester, _fr.historyTitle);
    await _enter(tester, 'Retour');
    expect(location(tester), _room);
    expect(_focused(tester), _fr.historyTitle);
  }, variant: _computer);

  testWidgets('a mouse gives no ring back to the navigation', (tester) async {
    await _open(tester, AppPaths.profile);
    await _enter(tester, _fr.shellRooms);
    expect(_focused(tester), _fr.shellRooms);
    await _press(tester, 'Les Corbeaux', PointerDeviceKind.mouse);
    expect(location(tester), _room);
    await _press(tester, _fr.shellBackToRooms, PointerDeviceKind.mouse);
    expect(location(tester), AppPaths.rooms);
    expect(_focused(tester), isNull);
    expect(_ring(tester), isFalse);
  }, variant: _computer);

  testWidgets('"New room", opened with a mouse, has its field ready', (
    tester,
  ) async {
    await _open(tester, AppPaths.rooms);
    await _press(tester, _fr.roomCreate, PointerDeviceKind.mouse);
    expect(location(tester), AppPaths.newRoom);
    expect(
      FocusManager.instance.primaryFocus!.context!
          .findAncestorWidgetOfExactType<TextField>(),
      isNotNull,
    );
  }, variant: _computer);

  testWidgets('a field that a page opens with keeps the focus after a tap', (
    tester,
  ) async {
    Future<void> show(String address, Widget page) => tester.pumpWidget(
      MaterialApp(
        theme: tiedTheme(AppearanceMode.noirEtBlanc),
        home: AdaptiveShell(
          labels: _fr,
          current: AppDestination.rooms,
          profileCurrent: false,
          address: address,
          onDestination: (_) {},
          onProfile: () {},
          onNotifications: () {},
          child: Material(child: page),
        ),
      ),
    );
    await show('/a', const Center(child: Text('before')));
    await tester.tap(find.text('before'));
    await show('/b', const Center(child: TextField(autofocus: true)));
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus!.context!
          .findAncestorWidgetOfExactType<TextField>(),
      isNotNull,
    );
  });

  testWidgets('another visit of the same room starts at its top', (
    tester,
  ) async {
    await _open(tester, AppPaths.rooms);
    await _enter(tester, 'Les Corbeaux');
    await _enter(tester, _fr.historyTitle);
    await _browser(tester, _room);
    expect(_focused(tester), _fr.historyTitle);
    await _browser(tester, AppPaths.rooms);
    await _enter(tester, 'Les Corbeaux');
    expect(_focused(tester), isNull);
    await _key(tester, LogicalKeyboardKey.tab);
    expect(_focused(tester), _fr.shellBackToRooms);
  }, variant: _computer);

  testWidgets('the control is gone: the next Tab enters the page', (
    tester,
  ) async {
    await _open(tester, AppPaths.rooms);
    await _enter(tester, 'Les Corbeaux');
    final app = ProviderScope.containerOf(tester.element(find.byType(TiedApp)));
    app
        .read(fixtureStoreProvider)
        .rooms
        .removeWhere((r) => r.room.id == Fx.lesCorbeaux);
    app.read(readRoomsAgainProvider)();
    await _browser(tester, AppPaths.rooms);
    expect(_focused(tester), isNull);
    await _key(tester, LogicalKeyboardKey.tab);
    expect(_focused(tester), startsWith('Nous deux'));
  }, variant: _computer);

  testWidgets('a list read again on the way back keeps its buttons (#26)', (
    tester,
  ) async {
    await _open(tester, AppPaths.rooms);
    await _enter(tester, _fr.roomCreate);
    await _browser(tester, AppPaths.rooms);
    expect(_focused(tester), _fr.roomCreate);
  }, variant: _computer);

  testWidgets('a dialog open during the way back keeps the focus', (
    tester,
  ) async {
    await _open(tester, _room);
    await _enter(tester, _fr.historyTitle);
    showDialog<void>(
      context: tester.element(find.byType(Navigator).first),
      builder: (_) => Center(
        child: TextButton(
          autofocus: true,
          onPressed: () {},
          child: const Text('dialog'),
        ),
      ),
    ).ignore();
    await tester.pumpAndSettle();
    expect(_focused(tester), 'dialog');
    await _browser(tester, _room);
    expect(location(tester), _room);
    expect(_focused(tester), 'dialog');
  }, variant: _computer);
}
