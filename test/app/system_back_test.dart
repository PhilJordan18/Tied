import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_controls.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';

import '../support/fonts.dart';
import 'support.dart';

const _room = '/rooms/${Fx.nousDeux}';
const _title = '/titles/${Fx.eightySix}';
const _invite = '/invite#k1';

final _android = TargetPlatformVariant.only(TargetPlatform.android);

/// What the app told Android: whether it handles back itself. When it does
/// not, Android closes the app without asking.
bool? _handlesBack;
bool _left = false;

Future<void> _open(
  WidgetTester tester, {
  String location = '/',
  SessionGate? session,
  FixtureControls? controls,
  List<AppDestination> destinations = shownDestinations,
  List<Override> overrides = const [],
}) async {
  _handlesBack = null;
  _left = false;
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
      _handlesBack = call.arguments as bool;
    }
    if (call.method == 'SystemNavigator.pop') _left = true;
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await pumpApp(
    tester,
    language: AppLanguage.fr,
    location: location,
    session: session ?? MemorySessionGate(Fx.phil),
    controls: controls,
    destinations: destinations,
    overrides: overrides,
  );
}

Future<void> _link(WidgetTester tester, String link) async {
  await tester.binding.handlePushRoute(link);
  await tester.pumpAndSettle();
}

/// The back button as Android 13 and later treats it.
Future<void> _back(WidgetTester tester) async {
  if (_handlesBack != true) {
    _left = true;
    return;
  }
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadTiedFonts);

  for (final (start, link) in [
    ('/discover', _room),
    ('/discover', _invite),
    ('/discover', _title),
    ('/me/appearance', _invite),
    (_invite, '/invite#k2'),
    (_invite, 'tied://invite#k2'),
    ('/', '/me/language'),
    ('/my-list', '/nowhere'),
    (_title, 'tied://rooms/${Fx.nousDeux}'),
    // Two viewings of one room are two pages (#24).
    ('$_room/catch-up/c1', '$_room/catch-up/c2'),
  ]) {
    testWidgets('from $start, a link to $link: back returns to $start', (
      tester,
    ) async {
      await _open(tester, location: start, destinations: AppDestination.values);
      await _link(tester, link);
      expect(location(tester), isNot(start));
      await _back(tester);
      expect(location(tester), start);
      expect(_left, isFalse);
    }, variant: _android);
  }

  for (final (start, parent) in [
    (_room, '/rooms'),
    ('/rooms/new', '/rooms'),
    ('/me/appearance', '/me'),
    ('/me/privacy', '/me'),
    ('/me/language', '/me'),
    (_title, '/discover'),
    (_invite, '/rooms'),
    ('/nowhere', '/rooms'),
    (_invite, '/'),
    ('/nowhere', '/'),
  ]) {
    testWidgets('opened directly, $start goes back to $parent, then the app '
        'closes', (tester) async {
      await _open(
        tester,
        location: start,
        destinations: parent == '/' ? AppDestination.values : shownDestinations,
      );
      await _back(tester);
      expect(location(tester), parent);
      expect(_left, isFalse);
      await _back(tester);
      expect(_left, isTrue);
    }, variant: _android);
  }

  for (final start in ['/', '/rooms', '/discover', '/my-list', '/me']) {
    for (final destinations in [shownDestinations, AppDestination.values]) {
      testWidgets('back on $start closes the app, ${destinations.length} '
          'destinations shown', (tester) async {
        await _open(tester, location: start, destinations: destinations);
        await _back(tester);
        expect(_left, isTrue);
      }, variant: _android);
    }
  }

  testWidgets('the return works once: then back goes to the parent', (
    tester,
  ) async {
    await _open(tester, location: _room);
    await _link(tester, _invite);
    await _back(tester);
    expect(location(tester), _room);
    await _back(tester);
    expect(location(tester), '/rooms');
  }, variant: _android);

  testWidgets('of two links in a row, only the last page is remembered', (
    tester,
  ) async {
    await _open(tester, location: '/me');
    await _link(tester, _room);
    await _link(tester, _title);
    await _back(tester);
    expect(location(tester), _room);
    await _back(tester);
    expect(location(tester), '/rooms');
  }, variant: _android);

  testWidgets('a link to the page on screen changes nothing', (tester) async {
    await _open(tester, location: _room);
    await _link(tester, _room);
    await _back(tester);
    expect(location(tester), '/rooms');
  }, variant: _android);

  testWidgets('the same link twice still returns to the first page', (
    tester,
  ) async {
    await _open(tester, location: '/discover');
    await _link(tester, _room);
    await _link(tester, 'tied://rooms/${Fx.nousDeux}');
    await _back(tester);
    expect(location(tester), '/discover');
  }, variant: _android);

  testWidgets('moving on inside the app forgets the page', (tester) async {
    await _open(tester, location: '/me');
    await _link(tester, _room);
    await tester.tap(nav('discover'));
    await tester.pumpAndSettle();
    await _back(tester);
    expect(_left, isTrue);
    expect(location(tester), '/discover');
  }, variant: _android);

  testWidgets('leaving a failed Rooms page for Home: back closes the app', (
    tester,
  ) async {
    await _open(
      tester,
      location: '/discover',
      controls: const FixtureControls(
        failure: DataFailure(FailureKind.refused),
      ),
      destinations: AppDestination.values,
    );
    await _link(tester, '/rooms');
    await tester.tap(find.text('Aller à l’accueil'));
    await tester.pumpAndSettle();
    expect(location(tester), '/');
    await _back(tester);
    expect(_left, isTrue);
    expect(location(tester), '/', reason: 'neither Rooms nor Discover');
  }, variant: _android);

  testWidgets('from the members, back goes to the room, then to the list', (
    tester,
  ) async {
    await _open(tester, location: '$_room/members');
    await _back(tester);
    expect(location(tester), _room);
    await _back(tester);
    expect(location(tester), '/rooms');
    expect(_left, isFalse);
  }, variant: _android);

  for (final (from, back) in [('?from=/', '/'), ('', _room)]) {
    testWidgets('catching up, opened from $back: back returns there (#24)', (
      tester,
    ) async {
      await _open(
        tester,
        location: '$_room/catch-up/c1$from',
        // Home is where the link comes from: it is shown.
        destinations: AppDestination.values,
      );
      await _back(tester);
      expect(location(tester), back);
      expect(_left, isFalse);
    }, variant: _android);
  }

  for (final page in ['correct', 'corrections']) {
    testWidgets('a session\'s $page page, opened directly: back to the past '
        'sessions, then the room (#51)', (tester) async {
      await _open(
        tester,
        location: '/rooms/${Fx.lesCorbeaux}/history/$page/fx-session-1',
        overrides: [playlistShownProvider.overrideWithValue(true)],
      );
      await _back(tester);
      expect(location(tester), '/rooms/${Fx.lesCorbeaux}/history');
      expect(_left, isFalse);
    }, variant: _android);
  }

  testWidgets('back closes the invitation link first, then leaves the room a '
      'link opened', (tester) async {
    await _open(tester, location: '/discover');
    await _link(tester, _room);
    final create = find.byKey(const ValueKey('link-create'));
    await tester.ensureVisible(create);
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('link-copy')), findsOneWidget);
    await _back(tester);
    expect(location(tester), _room);
    expect(find.byKey(const ValueKey('link-copy')), findsNothing);
    await _back(tester);
    expect(location(tester), '/discover');
    expect(_left, isFalse);
  }, variant: _android);

  testWidgets('a wrong link over an open invitation link: back still leaves '
      'the page', (tester) async {
    await _open(tester, location: '/discover');
    await _link(tester, _room);
    final create = find.byKey(const ValueKey('link-create'));
    await tester.ensureVisible(create);
    await tester.tap(create);
    await tester.pumpAndSettle();
    await _link(tester, '/rooms/bad!id');
    expect(find.byKey(const ValueKey('link-copy')), findsNothing);
    await _back(tester);
    expect(location(tester), _room);
    expect(_left, isFalse);
  }, variant: _android);

  testWidgets('a dialog closes before the page is left', (tester) async {
    await _open(tester, location: '/discover');
    await _link(tester, _room);
    showDialog<void>(
      context: tester.element(find.byType(Navigator).last),
      builder: (_) => const Text('dialog'),
    ).ignore();
    await tester.pumpAndSettle();
    await _back(tester);
    expect(find.text('dialog'), findsNothing);
    expect(location(tester), _room);
    await _back(tester);
    expect(location(tester), '/discover');
  }, variant: _android);

  testWidgets('the page of the previous member never comes back', (
    tester,
  ) async {
    final session = MemorySessionGate(Fx.phil);
    await _open(tester, location: '/me/appearance', session: session);
    await _link(tester, _title);
    session.signOut();
    await tester.pumpAndSettle();
    session.signIn(Fx.noah);
    await tester.pumpAndSettle();
    expect(location(tester), _title);
    await _back(tester);
    expect(location(tester), '/discover', reason: 'its parent');
  }, variant: _android);

  testWidgets('signed out, a link does not make back return to sign-in', (
    tester,
  ) async {
    await _open(tester, session: MemorySessionGate());
    expect(location(tester), startsWith('/sign-in'));
    await _link(tester, _invite);
    await _back(tester);
    expect(location(tester), '/sign-in?from=%2F', reason: 'Home, signed out');
    await _back(tester);
    expect(_left, isTrue);
  }, variant: _android);

  testWidgets('coming back to the front says it to Android again', (
    tester,
  ) async {
    await _open(tester, location: _invite);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    _handlesBack = null;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(_handlesBack, isTrue);
  }, variant: _android);

  testWidgets('elsewhere than on Android nothing is remembered', (
    tester,
  ) async {
    await _open(tester, location: '/discover');
    await _link(tester, _invite);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(location(tester), _invite);
    expect(_left, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
