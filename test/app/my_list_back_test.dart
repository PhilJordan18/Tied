import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/my_list_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';

import '../features/my_list/my_list_support.dart';
import '../support/fonts.dart';
import '../support/l10n.dart';
import '../support/touch.dart';
import 'support.dart';

/// A title opened from My list leads back to it (#21), as from Home (#226).

final _fr = l10nOf(AppLanguage.fr);
final _list = _fr.shellBackLink(_fr.shellMyList);
final _search = _fr.shellBackLink(_fr.titleBack);
const _computer = TargetPlatformVariant({TargetPlatform.macOS});
final _title = AppPaths.title(Fx.haikyu);

String? _focused(WidgetTester tester) {
  final node = FocusManager.instance.primaryFocus;
  if (node == null || node is FocusScopeNode) return null;
  return touchAreas(tester)
      .where((area) => area.rect.contains(node.rect.center))
      .lastOrNull
      ?.label;
}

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
  String label, [
  PointerDeviceKind kind = PointerDeviceKind.touch,
]) async {
  final area = touchAreas(tester).firstWhere((a) => a.label.startsWith(label));
  await tester.tapAt(area.rect.center, kind: kind);
  await tester.pumpAndSettle();
}

Future<void> _go(WidgetTester tester, String to) async {
  await tester.binding.handlePushRoute(to);
  await tester.pumpAndSettle();
}

/// Three titles under way: Frieren, Haikyu!!, One Piece.
Future<FakeList> _open(
  WidgetTester tester, {
  Size size = const Size(390, 1400),
  double textScale = 1,
  AppLanguage language = AppLanguage.fr,
  FakeProfiles? profiles,
}) async {
  final server = FakeList()
    ..put('frieren', 'Frieren', ListStatus.watching)
    ..put(Fx.haikyu, 'Haikyu!!', ListStatus.watching)
    ..put('one', 'One Piece', ListStatus.watching);
  await pumpApp(
    tester,
    language: language,
    location: AppPaths.myList,
    size: size,
    textScale: textScale,
    destinations: null,
    session: MemorySessionGate(Fx.phil),
    profiles: profiles,
    overrides: [
      playlistShownProvider.overrideWithValue(true),
      myListRepositoryProvider.overrideWithValue(server),
      historyRepositoryProvider.overrideWithValue(FakeNames(server)),
    ],
  );
  return server;
}

void main() {
  setUpAll(loadTiedFonts);

  testWidgets('already open from the search, then opened from My list', (
    tester,
  ) async {
    await _open(tester);
    await _go(tester, _title);
    expect(find.text(_search), findsOneWidget);
    // Not `_press`: the button of the title starts with the same words.
    await tester.tap(nav('myList'));
    await tester.pumpAndSettle();
    await _press(tester, 'Haikyu!!');
    expect(find.text(_list), findsOneWidget);
    expect(find.text(_search), findsNothing);
    await _press(tester, _fr.shellBackToMyList);
    expect(location(tester), AppPaths.myList);
  });

  testWidgets('another tab forgets it', (tester) async {
    await _open(tester);
    await _press(tester, 'Haikyu!!');
    await _press(tester, _fr.shellRooms);
    await _press(tester, _fr.shellDiscover);
    expect(location(tester), _title);
    expect(find.text(_search), findsOneWidget);
    await _press(tester, _fr.titleBackSpoken);
    expect(location(tester), AppPaths.discover);
  });

  testWidgets('still so after the page to type a name', (tester) async {
    await _open(tester, profiles: FakeProfiles());
    await _press(tester, 'Haikyu!!');
    await _go(tester, AppPaths.nameFrom(_title));
    await tester.enterText(find.byType(TextField), 'Noah');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(location(tester), _title);
    await _press(tester, _fr.shellBackToMyList);
    expect(location(tester), AppPaths.myList);
  });

  /// Opens Haikyu!! with the keyboard, lets [change] happen, and comes back
  /// while the list is still being read, as on a real connection.
  Future<void> away(
    WidgetTester tester,
    FakeList server,
    void Function() change,
  ) async {
    await _enter(tester, 'Haikyu!!');
    expect(location(tester), _title);
    change();
    final hold = server.holds['entries'] = Completer();
    await _enter(tester, _fr.shellBackToMyList);
    expect(location(tester), AppPaths.myList);
    expect(_focused(tester), startsWith('Haikyu!!'));
    hold.complete();
    await tester.pumpAndSettle();
  }

  testWidgets('with the keyboard: the focus is on the row, even moved', (
    tester,
  ) async {
    final server = await _open(tester);
    await away(
      tester,
      server,
      () => server.put('air', 'Air', ListStatus.watching),
    );
    expect(find.text('Air'), findsOneWidget);
    expect(_focused(tester), startsWith('Haikyu!!'));
  }, variant: _computer);

  testWidgets('with the keyboard: the row is gone, the focus is on the next', (
    tester,
  ) async {
    final server = await _open(tester);
    await away(
      tester,
      server,
      () => server.put(Fx.haikyu, 'Haikyu!!', ListStatus.completed),
    );
    expect(find.text('Haikyu!!'), findsNothing);
    expect(_focused(tester), endsWith('One Piece'));
  }, variant: _computer);

  testWidgets('with the keyboard: no row is left, the focus is not lost', (
    tester,
  ) async {
    final server = await _open(tester);
    await away(tester, server, () {
      for (final id in [...server.rows.keys]) {
        server.put(id, server.names[id]!.titles.title, ListStatus.completed);
      }
    });
    expect(find.text(_fr.listNoWatching.toUpperCase()), findsOneWidget);
    final now = FocusManager.instance.primaryFocus;
    expect(now, isNotNull);
    expect(now, isNot(isA<FocusScopeNode>()));
  }, variant: _computer);

  for (final language in AppLanguage.values) {
    testWidgets('four destinations, 320 wide, 200 % text, ${language.name}', (
      tester,
    ) async {
      final l10n = l10nOf(language);
      await _open(
        tester,
        size: const Size(320, 640),
        textScale: 2,
        language: language,
      );
      expect(tester.takeException(), isNull);
      for (final name in [
        l10n.shellHome,
        l10n.shellRooms,
        l10n.shellDiscover,
        l10n.shellMyList,
      ]) {
        expect(
          find.descendant(of: bar, matching: find.text(name.toUpperCase())),
          findsOneWidget,
        );
      }
      expect(touchProblems(tester), isEmpty);
    });
  }
}
