import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';

import '../features/home/home_support.dart';
import '../support/l10n.dart';
import '../support/touch.dart';
import 'support.dart';

/// A title opened from Home leads back to Home, and the focus with it (#226).

final _fr = l10nOf(AppLanguage.fr);
final _home = _fr.shellBackLink(_fr.shellHome);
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

/// Home: a room first, then Haikyu watched alone.
Future<void> _open(
  WidgetTester tester, {
  double width = 390,
  bool soloFirst = false,
  MemorySessionGate? gate,
  AppLanguage language = AppLanguage.fr,
  FakeProfiles? profiles,
}) {
  final cards = [
    inRoom('Corbeaux', work: 'w1', resume: 6),
    alone(Fx.haikyu, resume: 9),
  ];
  final server = FakeHome()
    ..names = {Fx.haikyu: named('Haikyu'), 'w1': named('Show 1')}
    ..cards = soloFirst ? cards.reversed.toList() : cards;
  return pumpApp(
    tester,
    language: language,
    location: AppPaths.home,
    size: Size(width, 1400),
    destinations: null,
    session: gate ?? MemorySessionGate(Fx.phil),
    profiles: profiles,
    overrides: [
      playlistShownProvider.overrideWithValue(true),
      resumesRepositoryProvider.overrideWithValue(HomeResumes(server)),
      historyRepositoryProvider.overrideWithValue(HomeHistory(server)),
    ],
  );
}

void main() {
  testWidgets('its link says Home and leads there', (tester) async {
    await _open(tester);
    await _press(tester, 'Haikyu');
    expect(location(tester), _title);
    expect(find.text(_home), findsOneWidget);
    expect(find.text(_search), findsNothing);
    expect(find.bySemanticsLabel(_fr.shellBackToHome), findsOneWidget);
    await _press(tester, _fr.shellBackToHome);
    expect(location(tester), AppPaths.home);
  });

  testWidgets('so does a title that did not load', (tester) async {
    await _open(tester);
    await _press(tester, 'Haikyu');
    await _go(tester, AppPaths.title('unknown'));
    await tester.tap(find.text(_fr.shellBackToHome).last);
    await tester.pumpAndSettle();
    expect(location(tester), AppPaths.home);
  });

  testWidgets('still so after "J’ai regardé", opened there or from Home', (
    tester,
  ) async {
    await _open(tester, soloFirst: true);
    await _press(tester, _fr.soloWatched);
    expect(location(tester), AppPaths.watched(Fx.haikyu));
    await _go(tester, _title);
    expect(find.text(_home), findsOneWidget);
    await _press(tester, _fr.soloWatched);
    await _go(tester, _title);
    expect(find.text(_home), findsOneWidget);
  });

  testWidgets('still so after "Mes visionnages" (#53)', (tester) async {
    await _open(tester);
    await _press(tester, 'Haikyu');
    await _go(tester, AppPaths.viewings(Fx.haikyu));
    expect(location(tester), AppPaths.viewings(Fx.haikyu));
    await _go(tester, _title);
    expect(find.text(_home), findsOneWidget);
  });

  testWidgets('still so after the page to type a name', (tester) async {
    await _open(tester, profiles: FakeProfiles());
    await _press(tester, 'Haikyu');
    await _go(tester, AppPaths.nameFrom(_title));
    expect(location(tester), AppPaths.nameFrom(_title));
    await tester.enterText(find.byType(TextField), 'Noah');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(location(tester), _title);
    expect(find.text(_home), findsOneWidget);
    await _press(tester, _fr.shellBackToHome);
    expect(location(tester), AppPaths.home);
  });

  /// What the link shows, says, and where it leads.
  Future<void> leads(WidgetTester tester, {required bool home}) async {
    expect(find.text(_home), home ? findsOneWidget : findsNothing);
    expect(find.text(_search), home ? findsNothing : findsOneWidget);
    await _press(tester, home ? _fr.shellBackToHome : _fr.titleBackSpoken);
    expect(location(tester), home ? AppPaths.home : AppPaths.discover);
  }

  testWidgets('a title already open from the search, opened from Home', (
    tester,
  ) async {
    await _open(tester);
    await _go(tester, _title);
    expect(find.text(_search), findsOneWidget);
    await _press(tester, _fr.shellHome);
    await _press(tester, 'Haikyu');
    await leads(tester, home: true);
  });

  testWidgets('a title opened from Home, found again in Discover', (
    tester,
  ) async {
    await _open(tester);
    await _press(tester, 'Haikyu');
    await _press(tester, _fr.shellBackToHome);
    await _press(tester, _fr.shellDiscover);
    expect(location(tester), _title);
    await leads(tester, home: false);
  });

  testWidgets('in English', (tester) async {
    await _open(tester, language: AppLanguage.en);
    await _press(tester, 'Haikyu');
    expect(find.text('‹ Home'), findsOneWidget);
    await _press(tester, 'Back to Home');
    expect(location(tester), AppPaths.home);
  });

  testWidgets('one visit: later, from the search, it says Search', (
    tester,
  ) async {
    await _open(tester);
    await _press(tester, 'Haikyu');
    await _go(tester, AppPaths.discover);
    await _go(tester, _title);
    expect(find.text(_search), findsOneWidget);
    expect(find.text(_home), findsNothing);
  });

  testWidgets('forgotten with the person', (tester) async {
    final gate = MemorySessionGate(Fx.phil);
    await _open(tester, gate: gate);
    await _press(tester, 'Haikyu');
    gate.signIn(Fx.lina);
    await tester.pumpAndSettle();
    await _go(tester, AppPaths.title(Fx.eightySix));
    expect(find.text(_search), findsOneWidget);
  });

  testWidgets('back on Android leads to Home', (tester) async {
    await _open(tester);
    await _press(tester, 'Haikyu');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(location(tester), AppPaths.home);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  for (final width in [390.0, 1280.0]) {
    testWidgets('$width wide, with the keyboard: the focus is on the control '
        'that was used', (tester) async {
      await _open(tester, width: width);
      await _enter(tester, 'Haikyu');
      expect(location(tester), _title);
      await _enter(tester, _fr.shellBackToHome);
      expect(location(tester), AppPaths.home);
      expect(_focused(tester), startsWith('Haikyu'));

      // Through another page of the title, then back at once.
      await _key(tester, LogicalKeyboardKey.enter);
      await _enter(tester, _fr.soloWatched);
      expect(location(tester), startsWith(AppPaths.watched(Fx.haikyu)));
      await _go(tester, AppPaths.home);
      expect(_focused(tester), startsWith('Haikyu'));

      await _enter(tester, _fr.sessionConfirm);
      expect(location(tester), AppPaths.session('room-Corbeaux'));
      await _go(tester, AppPaths.home);
      expect(_focused(tester), _fr.sessionConfirm);
    }, variant: _computer);
  }

  testWidgets('back with a mouse: nothing has the focus', (tester) async {
    await _open(tester);
    await _enter(tester, 'Haikyu');
    await _press(tester, _fr.shellBackToHome, PointerDeviceKind.mouse);
    expect(location(tester), AppPaths.home);
    expect(_focused(tester), isNull);
    await _enter(tester, _fr.sessionConfirm);
    await _go(tester, AppPaths.home);
    expect(_focused(tester), _fr.sessionConfirm, reason: 'not the one before');
  }, variant: _computer);

  testWidgets('Home chosen in the navigation keeps the focus there, and '
      'starts again', (tester) async {
    await _open(tester);
    await _enter(tester, 'Haikyu');
    await _enter(tester, _fr.shellHome);
    expect(location(tester), AppPaths.home);
    expect(_focused(tester), _fr.shellHome);
    // Nothing is left to come back to.
    await _go(tester, _title);
    await _go(tester, AppPaths.home);
    expect(_focused(tester), _fr.shellHome);
  }, variant: _computer);

  testWidgets('coming back forgets the pages left after it', (tester) async {
    final room = AppPaths.room(Fx.lesCorbeaux);
    await _open(tester);
    await _tabTo(tester, 'Haikyu');
    await _go(tester, room);
    await _enter(tester, _fr.playlistPropose);
    expect(location(tester), AppPaths.discover);
    await _go(tester, AppPaths.home);
    expect(_focused(tester), startsWith('Haikyu'));
    await _go(tester, room);
    expect(_focused(tester), isNull);
  }, variant: _computer);

  testWidgets('back from the browser while the focus is in the navigation', (
    tester,
  ) async {
    await _open(tester);
    await _enter(tester, 'Haikyu');
    for (var i = 0; _focused(tester) != _fr.shellRooms; i++) {
      expect(i, lessThan(40));
      await _key(tester, LogicalKeyboardKey.tab);
    }
    await _go(tester, AppPaths.home);
    expect(_focused(tester), startsWith('Haikyu'));
  }, variant: _computer);

  testWidgets('a page that takes the focus by itself keeps it', (tester) async {
    await _open(tester);
    for (var i = 0; _focused(tester) != _fr.sessionConfirm; i++) {
      expect(i, lessThan(40));
      await _key(tester, LogicalKeyboardKey.tab);
    }
    final other = FocusManager.instance.primaryFocus!;
    await _enter(tester, 'Haikyu');
    await tester.binding.handlePushRoute(AppPaths.home);
    tester.binding.addPostFrameCallback((_) => other.requestFocus());
    await tester.pumpAndSettle();
    expect(_focused(tester), _fr.sessionConfirm);
  }, variant: _computer);

  testWidgets('a dialog open on the way back keeps the focus', (tester) async {
    await _open(tester);
    await _enter(tester, 'Haikyu');
    showDialog<void>(
      context: tester.element(find.byType(Navigator).first),
      builder: (_) => const Center(child: Text('dialog')),
    ).ignore();
    await tester.pumpAndSettle();
    final inDialog = FocusManager.instance.primaryFocus;
    await _go(tester, AppPaths.home);
    expect(find.text('dialog'), findsOneWidget);
    // Not `_focused`: it does not see what is behind a dialog.
    expect(FocusManager.instance.primaryFocus, inDialog);
  }, variant: _computer);
}
