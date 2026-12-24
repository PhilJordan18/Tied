import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/components/tied_knot.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_store.dart';
import 'package:tied/data/join_requests_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';
import 'support.dart';

final fr = l10nOf(AppLanguage.fr);
Finder _key(String key) => find.byKey(ValueKey(key));
final _ask = _key('invite-ask');
final _decline = _key('invite-decline');
final _refresh = _key('wait-refresh');
final _myRooms = _key('wait-rooms');
final _action = _key('invite-action');
final _paste = _key('rooms-paste');
final _card = _key('request-card-req1');

const _offline = DataFailure(FailureKind.offline);

Future<void> _open(
  WidgetTester tester,
  FakeServer server, {
  String at = '/invite#k1',
  AppLanguage language = AppLanguage.fr,
  Size size = const Size(390, 844),
  double textScale = 1,
  FakeProfiles? profiles,
  SessionGate? session,
  bool settle = true,
}) => pumpApp(
  tester,
  language: language,
  location: at,
  session: session ?? MemorySessionGate(server.viewer),
  dataSource: DataSource.supabase,
  profiles: profiles,
  size: size,
  textScale: textScale,
  settle: settle,
  overrides: [
    roomsRepositoryProvider.overrideWithValue(server),
    invitationsRepositoryProvider.overrideWithValue(server),
    joinRequestsRepositoryProvider.overrideWithValue(server),
  ],
);

Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

KnotPose _pose(WidgetTester tester) =>
    tester.widget<TiedKnot>(find.byType(TiedKnot)).pose.value;

void _resume(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

bool _focused(WidgetTester tester, Finder finder) =>
    tester.getSemantics(finder).getSemanticsData().flagsCollection.isFocused ==
    Tristate.isTrue;

List<Object?> _spoken(WidgetTester tester) {
  final spoken = <Object?>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockDecodedMessageHandler<Object?>(
    SystemChannels.accessibility,
    (message) async {
      spoken.add(((message! as Map)['data'] as Map?)?['message']);
      return null;
    },
  );
  addTearDown(
    () => messenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      null,
    ),
  );
  return spoken;
}

void _copied(WidgetTester tester, Future<Object?> Function() read) {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) => call.method == 'Clipboard.getData' ? read() : Future.value(),
  );
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
}

void main() {
  setUpAll(loadTiedFonts);

  testWidgets('signed out, nothing is asked of the server and nobody is '
      'named; sign-in comes back to the invitation', (tester) async {
    final server = FakeServer()..invite('k1');
    final session = MemorySessionGate();
    await _open(tester, server, session: session);
    expect(heading(tester), fr.inviteOutTitle);
    expect(server.calls, isEmpty);
    expect(find.textContaining('LINA'), findsNothing);
    expect(_pose(tester).asker, isNull);

    await _press(tester, _action);
    expect(location(tester), '/sign-in?from=%2Finvite#k1');
    session.signIn(server.viewer);
    await tester.pumpAndSettle();
    expect(location(tester), '/invite#k1');
    expect(heading(tester), fr.inviteTitle('Lina', 'Ciné'));
  });

  testWidgets('someone who signs in while the page is open sees the '
      'invitation', (tester) async {
    final server = FakeServer()..invite('k1');
    final session = MemorySessionGate();
    await _open(tester, server, session: session);
    session.signIn(server.viewer);
    await tester.pumpAndSettle();
    expect(heading(tester), fr.inviteTitle('Lina', 'Ciné'));
  });

  testWidgets('asks, waits, then goes in once accepted, and no page after '
      'this one has the token', (tester) async {
    final spoken = _spoken(tester);
    final handle = tester.ensureSemantics();
    final server = FakeServer()..invite('k1');
    await _open(tester, server);
    expect(_pose(tester).asker, '', reason: 'an arrow: the ribbon can go down');
    await _press(tester, _ask);
    expect(server.calls.where((call) => call == 'ask'), hasLength(1));
    expect(heading(tester), fr.waitTitle);
    expect(find.text(fr.waitBody('Lina', 'Ciné')), findsOneWidget);
    expect(_pose(tester).asker, 'P');
    expect(_focused(tester, _refresh), isTrue);

    await _press(tester, _refresh);
    expect(heading(tester), fr.waitTitle);
    expect(spoken, contains(fr.waitStill));
    expect(_focused(tester, _refresh), isTrue);

    server.letIn('k1');
    await tester.tap(_refresh);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(fr.waitAccepted('Lina')), findsOneWidget);
    await tester.pumpAndSettle();
    expect(location(tester), '/rooms/cine');
    expect(find.text(fr.roomWelcomeTitle('Phil')), findsOneWidget);

    // Once: the next visit is an ordinary one.
    await tester.tap(nav('rooms'));
    await tester.pumpAndSettle();
    expect(location(tester), '/rooms');
    await _press(tester, _key('room-card-cine'));
    expect(find.text(fr.roomWelcomeTitle('Phil')), findsNothing);
    handle.dispose();
  });

  testWidgets('the app coming back finds the request accepted', (tester) async {
    final server = FakeServer()
      ..invite('k1')
      ..askFor('k1');
    await _open(tester, server);
    expect(heading(tester), fr.waitTitle, reason: 'reopened while it waits');
    server.letIn('k1');
    _resume(tester);
    await tester.pumpAndSettle();
    expect(location(tester), '/rooms/cine');
  });

  testWidgets('a member goes straight to the room, with no welcome', (
    tester,
  ) async {
    final server = FakeServer()
      ..invite('k1')
      ..letIn('k1');
    await _open(tester, server);
    expect(location(tester), '/rooms/cine');
    expect(find.text(fr.roomWelcomeTitle('Phil')), findsNothing);
  });

  testWidgets('a member by the time they ask goes to the room', (tester) async {
    final server = FakeServer()..invite('k1');
    await _open(tester, server);
    server.letIn('k1');
    await _press(tester, _ask);
    expect(location(tester), '/rooms/cine');
  });

  testWidgets('two taps ask once, and nothing else can be pressed meanwhile', (
    tester,
  ) async {
    final server = FakeServer()
      ..invite('k1')
      ..holds['ask'] = Completer();
    await _open(tester, server);
    await tester.tap(_ask);
    await tester.tap(_ask);
    await tester.pump();
    expect(find.text(fr.requestAnswering), findsOneWidget);
    expect(tester.widget<TextButton>(_decline).onPressed, isNull);
    _resume(tester);
    await tester.pump();
    server.holds['ask']!.complete();
    await tester.pumpAndSettle();
    expect(server.calls.where((call) => call == 'ask'), hasLength(1));
    expect(heading(tester), fr.waitTitle);
  });

  testWidgets('a reading still on its way does not undo the request', (
    tester,
  ) async {
    final server = FakeServer()..invite('k1');
    await _open(tester, server);
    final hold = server.holds['preview'] = Completer();
    _resume(tester);
    await tester.pump();
    await _press(tester, _ask);
    hold.complete();
    await tester.pumpAndSettle();
    expect(heading(tester), fr.waitTitle);
  });

  testWidgets('a lost answer can be sent again and leaves one request', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final server = FakeServer()
      ..invite('k1')
      ..failures['ask'] = _offline;
    await _open(tester, server);
    await _press(tester, _ask);
    expect(find.text(fr.inviteNotAskedTitle), findsOneWidget);
    expect(find.text(fr.errorOffline), findsOneWidget);
    expect(_focused(tester, _ask), isTrue);
    // It had reached the server.
    server.askFor('k1');
    server.failures.clear();
    expect(
      find.descendant(of: _ask, matching: find.text(fr.loadErrorRetry)),
      findsOneWidget,
    );
    await _press(tester, _ask);
    expect(heading(tester), fr.waitTitle);
    expect(server.sent, hasLength(1));
    handle.dispose();
  });

  testWidgets('without a display name, asks for it and comes back', (
    tester,
  ) async {
    final server = FakeServer()
      ..invite('k1')
      ..failures['ask'] = const JoinNameRequired();
    // The name could not be read when the app started.
    final profiles = FakeProfiles()..failure = _offline;
    await _open(tester, server, profiles: profiles);
    profiles.failure = null;
    await _press(tester, _ask);
    expect(location(tester), '/name?from=%2Finvite#k1');
    await tester.enterText(_key('name-field'), 'Noah');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    server.failures.clear();
    await tester.pumpAndSettle();
    expect(location(tester), '/invite#k1');
    await _press(tester, _ask);
    expect(_pose(tester).asker, 'N');
  });

  testWidgets('a name the server still misses is a failure, not a loop', (
    tester,
  ) async {
    final server = FakeServer()
      ..invite('k1')
      ..failures['ask'] = const JoinNameRequired();
    await _open(tester, server);
    await _press(tester, _ask);
    expect(location(tester), '/invite#k1');
    expect(find.text(fr.inviteNotAskedTitle), findsOneWidget);
  });

  testWidgets('not for me: Rooms, and nothing is sent', (tester) async {
    final server = FakeServer()..invite('k1');
    await _open(tester, server);
    await _press(tester, _decline);
    expect(location(tester), '/rooms');
    expect(server.calls, isNot(contains('ask')));
  });

  for (final (name, at) in [
    ('unknown', '/invite#other'),
    ('malformed', '/invite#a%20b'),
    ('empty', '/invite'),
  ]) {
    testWidgets('one page for a link that opens nothing: $name', (
      tester,
    ) async {
      final server = FakeServer()..invite('k1');
      await _open(tester, server, at: at);
      expect(heading(tester), fr.inviteClosedTitle);
      expect(_pose(tester).open, 0);
      await _press(tester, _action);
      expect(location(tester), '/rooms');
    });
  }

  for (final language in AppLanguage.values) {
    testWidgets('a member who opens an old link of their room gets to the room '
        'through Rooms (${language.name})', (tester) async {
      final labels = l10nOf(language);
      final server = FakeServer()..addRoom('cine', 'Ciné', others: 1);
      await _open(tester, server, at: '/invite#old', language: language);
      expect(heading(tester), labels.inviteClosedTitle);
      expect(find.text(labels.noAccessAction), findsOneWidget);
      await _press(tester, _action);
      expect(location(tester), '/rooms');
      await _press(tester, _key('room-card-cine'));
      expect(location(tester), '/rooms/cine');
    });
  }

  testWidgets('a dead link opened without a display name: the closed page, the '
      'name, then Rooms', (tester) async {
    final server = FakeServer();
    await _open(tester, server, at: '/invite#old', profiles: FakeProfiles());
    expect(heading(tester), fr.inviteClosedTitle);
    await _press(tester, _action);
    expect(location(tester), startsWith('/name'));
    await tester.enterText(_key('name-field'), 'Noah');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(location(tester), '/rooms');
  });

  testWidgets('a link that ends before the request opens the same page', (
    tester,
  ) async {
    final server = FakeServer()..invite('k1');
    await _open(tester, server);
    server.invites.clear();
    await _press(tester, _ask);
    expect(heading(tester), fr.inviteClosedTitle);
  });

  group('the link stops working while the request waits:', () {
    late FakeServer server;
    Future<void> wait(WidgetTester tester) async {
      server = FakeServer()
        ..addRoom('mine', 'Ciné')
        ..invite('k1')
        ..askFor('k1');
      await _open(tester, server);
      server.invites.clear();
    }

    testWidgets('expired, it still waits', (tester) async {
      await wait(tester);
      await _press(tester, _refresh);
      expect(heading(tester), fr.waitTitle);
      _resume(tester);
      await tester.pumpAndSettle();
      expect(heading(tester), fr.waitTitle);
    });

    testWidgets('accepted before that, the room opens', (tester) async {
      await wait(tester);
      server.sent.clear();
      server.addRoom('cine', 'Ciné', others: 1);
      await _press(tester, _refresh);
      expect(location(tester), '/rooms/cine');
      expect(find.text(fr.roomWelcomeTitle('Phil')), findsOneWidget);
    });

    testWidgets('opened again: the requests that wait, not a new link', (
      tester,
    ) async {
      server = FakeServer()
        ..invite('k1')
        ..askFor('k1')
        ..invites.clear();
      await _open(tester, server);
      expect(heading(tester), fr.inviteClosedTitle);
      expect(find.text(fr.inviteClosedBody), findsNothing);
      await _press(tester, _action);
      expect(location(tester), '/rooms');
      expect(find.text(fr.roomsWaiting), findsOneWidget);
    });

    testWidgets(
      'sent though its answer was lost, then read again: no new link',
      (tester) async {
        server = FakeServer()
          ..invite('k1')
          ..failures['ask'] = _offline;
        await _open(tester, server);
        await _press(tester, _ask);
        server
          ..askFor('k1')
          ..invites.clear();
        _resume(tester);
        await tester.pumpAndSettle();
        expect(heading(tester), fr.inviteClosedTitle);
        expect(find.text(fr.inviteClosedBody), findsNothing);
        await _press(tester, _action);
        expect(location(tester), '/rooms');
        expect(find.text(fr.roomsWaiting), findsOneWidget);
      },
    );

    testWidgets('refused, and a request to another room waits: a new link', (
      tester,
    ) async {
      await wait(tester);
      server.sent
        ..clear()
        ..add(const MyJoinRequest(id: 'other', roomName: 'Les Corbeaux'));
      await _press(tester, _refresh);
      expect(heading(tester), fr.inviteClosedTitle);
      expect(find.text(fr.inviteClosedBody), findsOneWidget);
      await _press(tester, _action);
      expect(location(tester), '/rooms');
    });

    testWidgets('refused, the link is dead', (tester) async {
      await wait(tester);
      server.sent.clear();
      final handle = tester.ensureSemantics();
      await _press(tester, _refresh);
      expect(
        heading(tester),
        fr.inviteClosedTitle,
        reason: 'their own room of that name proves nothing',
      );
      expect(_focused(tester, _action), isTrue);
      handle.dispose();
    });

    testWidgets('not known, it says so and can be read again', (tester) async {
      await wait(tester);
      server.failures['mine'] = _offline;
      await _press(tester, _refresh);
      expect(heading(tester), fr.waitTitle);
      expect(find.text(fr.waitLoadError), findsOneWidget);
      server.failures.clear();
      _resume(tester);
      await tester.pumpAndSettle();
      expect(find.text(fr.waitLoadError), findsNothing);
    });

    testWidgets('sent though its answer was lost, it waits', (tester) async {
      server = FakeServer()
        ..invite('k1')
        ..failures['ask'] = _offline;
      await _open(tester, server);
      await _press(tester, _ask);
      server
        ..askFor('k1')
        ..failures.clear()
        ..invites.clear();
      await _press(tester, _ask);
      expect(heading(tester), fr.waitTitle);
    });
  });

  testWidgets('a failed reading says why, then shows the invitation', (
    tester,
  ) async {
    final server = FakeServer()
      ..invite('k1')
      ..failures['preview'] = _offline;
    await _open(tester, server);
    expect(find.text(fr.inviteLoadError), findsOneWidget);
    expect(find.text(fr.errorOffline), findsOneWidget);
    server.failures.clear();
    await _press(tester, find.text(fr.loadErrorRetry));
    expect(heading(tester), fr.inviteTitle('Lina', 'Ciné'));

    // Coming back without a network changes nothing on screen.
    server.failures['preview'] = _offline;
    _resume(tester);
    await tester.pumpAndSettle();
    expect(heading(tester), fr.inviteTitle('Lina', 'Ciné'));
    expect(find.text(fr.errorOffline), findsNothing);
  });

  testWidgets('leaving while the request is on its way still shows it in the '
      'Rooms tab', (tester) async {
    final server = FakeServer()..invite('k1');
    await _open(tester, server, at: '/rooms');
    final router = GoRouter.of(tester.element(find.byType(Navigator).first))
      ..go('/invite#k1');
    await tester.pumpAndSettle();
    final hold = server.holds['ask'] = Completer();
    await tester.tap(_ask);
    await tester.pump();
    router.go('/rooms');
    await tester.pumpAndSettle();
    hold.complete();
    await tester.pumpAndSettle();
    expect(_card, findsOneWidget);
  });

  testWidgets('pulling the ribbon far enough asks, a little does not', (
    tester,
  ) async {
    final server = FakeServer()..invite('k1');
    await _open(tester, server);
    final knot = tester.getRect(find.byType(TiedKnot));
    Future<void> pull(double share) async {
      await tester.dragFrom(
        knot.topCenter + const Offset(0, 60),
        Offset(0, knot.height * share),
      );
      await tester.pumpAndSettle();
    }

    await tester.tapAt(knot.center);
    await pull(0.1);
    expect(server.calls, isNot(contains('ask')));
    expect(_pose(tester).asking, closeTo(0.2, 0.001));
    await pull(0.4);
    expect(heading(tester), fr.waitTitle);
  });

  testWidgets('a page that scrolls keeps the gesture', (tester) async {
    final server = FakeServer()..invite('k1');
    await _open(tester, server, size: const Size(320, 560), textScale: 2);
    await tester.dragFrom(const Offset(160, 80), const Offset(0, 160));
    await tester.pumpAndSettle();
    expect(server.calls, isNot(contains('ask')));
  });

  testWidgets('the keyboard reaches both actions of an invitation', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final server = FakeServer()..invite('k1');
    await _open(tester, server);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_focused(tester, _ask), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_focused(tester, _decline), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(location(tester), '/rooms');
    handle.dispose();
  });

  group('in the Rooms tab', () {
    testWidgets('a request that waits opens its page, without the link', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final server = FakeServer()
        ..invite('k1')
        ..askFor('k1');
      await _open(tester, server, at: '/rooms');
      expect(find.text(fr.roomsEmptyTitle), findsNothing);
      expect(find.text(fr.roomsWaiting), findsOneWidget);
      await _press(tester, _card);
      expect(location(tester), '/rooms/requests/req1');
      expect(find.text(fr.waitBodyCreator('Ciné')), findsOneWidget);
      await _press(tester, _refresh);
      expect(_focused(tester, _refresh), isTrue);

      server.failures['mine'] = _offline;
      await _press(tester, _refresh);
      expect(find.text(fr.waitLoadError), findsOneWidget);
      server.failures.clear();
      _resume(tester);
      await tester.pumpAndSettle();
      expect(find.text(fr.waitLoadError), findsNothing);

      server.letIn('k1');
      await _press(tester, _refresh);
      expect(location(tester), '/rooms');
      expect(_card, findsNothing);
      expect(_key('room-card-cine'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('the page of a request leads back to the tab', (tester) async {
      final server = FakeServer()
        ..invite('k1')
        ..askFor('k1');
      await _open(tester, server, at: '/rooms/requests/req1');
      await _press(tester, _myRooms);
      expect(location(tester), '/rooms');
      expect(_card, findsOneWidget);
    });

    testWidgets('a request that is not theirs leads to the tab', (
      tester,
    ) async {
      await _open(tester, FakeServer(), at: '/rooms/requests/other');
      expect(location(tester), '/rooms');
    });

    testWidgets('the page of a request says why it could not be read', (
      tester,
    ) async {
      final server = FakeServer()
        ..invite('k1')
        ..askFor('k1')
        ..failures['mine'] = _offline;
      await _open(tester, server, at: '/rooms/requests/req1');
      expect(find.text(fr.waitLoadError), findsOneWidget);
      server.failures.clear();
      await _press(tester, find.text(fr.loadErrorRetry));
      expect(heading(tester), fr.waitTitle);
    });

    testWidgets('the app coming back turns an accepted request into a room', (
      tester,
    ) async {
      final server = FakeServer()
        ..invite('k1')
        ..askFor('k1');
      await _open(tester, server, at: '/rooms');
      server.letIn('k1');
      _resume(tester);
      await tester.pumpAndSettle();
      expect(_card, findsNothing);
      expect(_key('room-card-cine'), findsOneWidget);
    });

    testWidgets('requests that cannot be read are not said to be none', (
      tester,
    ) async {
      final server = FakeServer()..failures['mine'] = _offline;
      await _open(tester, server, at: '/rooms');
      expect(find.text(fr.waitLoadError), findsOneWidget);
      expect(find.text(fr.roomsEmptyTitle), findsNothing);
      server.failures.clear();
      await _press(tester, find.text(fr.loadErrorRetry));
      expect(find.text(fr.waitLoadError), findsNothing);
      expect(find.text(fr.roomsEmptyTitle), findsOneWidget);
    });

    testWidgets('a pasted link opens its invitation', (tester) async {
      final server = FakeServer()..invite('k1');
      Object? text = {'text': 'rien'};
      _copied(tester, () async => text is Exception ? throw text : text);
      await _open(tester, server, at: '/rooms');
      await _press(tester, _paste);
      expect(find.text(fr.pasteLinkNone), findsOneWidget);
      text = PlatformException(code: 'denied');
      await _press(tester, _paste);
      expect(find.text(fr.pasteLinkNone), findsOneWidget);
      text = {'text': 'Viens !\nhttps://tied.example/invite#k1 '};
      await _press(tester, _paste);
      expect(location(tester), '/invite#k1');
      expect(heading(tester), fr.inviteTitle('Lina', 'Ciné'));
    });
  });

  testWidgets('an expired session offers sign-in on each page', (tester) async {
    const expired = DataFailure(FailureKind.authExpired);
    final server = FakeServer()
      ..invite('k1')
      ..failures['ask'] = expired;
    await _open(tester, server);
    await _press(tester, _ask);
    expect(find.text(fr.errorSignInAgain), findsOneWidget);
    server.failures.clear();
    await _press(tester, _ask);
    server.failures['preview'] = expired;
    await _press(tester, _refresh);
    expect(find.text(fr.errorSignInAgain), findsOneWidget);
  });

  testWidgets('less motion: every state is drawn at its end at once', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final server = FakeServer()..invite('k1');
    await _open(tester, server);
    expect(_pose(tester).asking, 0.2);
    await tester.tap(_ask);
    await tester.pump();
    await tester.pump();
    expect(_pose(tester).asking, KnotPose.askingRest);
    await tester.pumpAndSettle();
  });

  for (final language in AppLanguage.values) {
    for (final size in const [
      Size(320, 640),
      Size(640, 320),
      Size(1280, 800),
    ]) {
      testWidgets('no overflow in ${language.name} at $size with text twice as '
          'large', (tester) async {
        final server = FakeServer()
          ..invite('k1', room: 'Le ciné-club du dimanche soir')
          ..failures['ask'] = _offline;
        Future<void> open(String at, [SessionGate? session]) async {
          await tester.pumpWidget(const SizedBox());
          await _open(
            tester,
            server,
            at: at,
            language: language,
            size: size,
            textScale: 2,
            session: session,
          );
          expect(tester.takeException(), isNull, reason: at);
        }

        await open('/invite#k1', MemorySessionGate());
        await open('/invite#other');
        await open('/invite#k1');
        await _press(tester, _ask);
        expect(tester.takeException(), isNull);
        server.failures.clear();
        await _press(tester, _ask);
        expect(tester.takeException(), isNull);
        await open('/rooms/requests/req1');
        await open('/rooms');
      });
    }
  }

  group('the sample data', () {
    late FixtureStore store;
    setUp(() => store = FixtureStore(viewerName: 'Phil'));

    test('holds one invitation, accepted when it is read again', () {
      const token = FixtureStore.linasToken;
      expect(store.previewInvitation(token).standing, InvitationStanding.none);
      expect(store.askToJoin(token), isNull);
      expect(store.askToJoin(token), isNull);
      expect(store.myJoinRequests(), hasLength(1));
      final accepted = store.previewInvitation(token);
      expect(accepted.standing, InvitationStanding.member);
      expect(store.myJoinRequests(), isEmpty);
      expect(store.askToJoin(token), accepted.roomId);
      expect(store.room(accepted.roomId!).name, accepted.roomName);
    });

    test('knows its own links while they work', () {
      final link = store.createInvitation(store.rooms.first.room.id);
      expect(
        store.previewInvitation(link.token).standing,
        InvitationStanding.member,
      );
      store.revokeInvitation(link.id);
      for (final token in [link.token, 'other']) {
        expect(
          () => store.previewInvitation(token),
          throwsA(isA<InvitationUnavailable>()),
        );
      }
      store.viewerName = null;
      expect(
        () => store.askToJoin(FixtureStore.linasToken),
        throwsA(isA<JoinNameRequired>()),
      );
    });
  });
}
