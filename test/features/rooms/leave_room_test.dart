import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/data/sessions_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/rooms/room_departure.dart';
import 'package:tied/features/sessions/pending_session_store.dart';
import 'package:tied/features/sessions/pending_sessions.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';
import 'playlist_support.dart';
import 'support.dart';

final fr = l10nOf(AppLanguage.fr);
final _leave = find.byKey(const ValueKey('room-leave'));

/// The first button of a sheet, the one beside it, and "Rester" when it is the
/// third.
final _main = find.byKey(const ValueKey('leave-main'));
final _other = find.byKey(const ValueKey('leave-other'));
final _stay = find.byKey(const ValueKey('leave-stay'));
final _again = find.widgetWithText(FilledButton, fr.loadErrorRetry);
final _left = find.text(fr.leftTitle('Les Corbeaux'));
final _closed = find.byKey(const ValueKey('closed-rooms'));

/// Headings are drawn in capitals.
Finder _heading(String title) => find.text(title.toUpperCase());
Finder _heir(int friend) => find.byKey(ValueKey('heir-other$friend'));

const _offline = DataFailure(FailureKind.offline);

/// What the server says of the evening that waits.
class _Sessions implements SessionsRepository {
  /// The answer about its key: a session, null, or an error.
  Object? found;

  /// The answer to sending it: null is saved.
  Object? refusal;
  final List<String> sent = [];
  Completer<void>? hold;
  int asked = 0;

  @override
  Future<String?> confirmation({
    required String roomId,
    required String key,
  }) async {
    asked++;
    if (found case final Exception failure) throw failure;
    return found as String?;
  }

  @override
  Future<ConfirmedSession> confirmSession({
    required String roomId,
    required String workId,
    required String? cycleId,
    required int resumeOrdinal,
    required Set<String> episodeIds,
    required Set<String> attendeeMembershipIds,
    required String key,
  }) async {
    sent.add(key);
    await hold?.future;
    if (refusal case final Exception failure) throw failure;
    return ConfirmedSession(
      id: 's1',
      cycleId: 'c1',
      confirmedAt: DateTime.utc(2026, 12, 28),
      episodeIds: const ['e6'],
      attendeeNames: const ['Ami 0'],
      resumeOrdinal: 7,
      alreadyRecorded: false,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// "Les Corbeaux", with Ami 0 and Ami 1.
FakeServer _server({MemberRole role = MemberRole.member, int others = 2}) =>
    FakeServer()..addRoom('r1', 'Les Corbeaux', role: role, others: others);

String _membership(FakeServer server, String id) =>
    server.all['r1']!.members.firstWhere((one) => one.id == id).membershipId;

Future<MemoryPendingSessionStore> _evening(FakeServer server) async {
  final store = MemoryPendingSessionStore();
  await store.write(
    'me',
    PendingSession(
      roomId: 'r1',
      roomName: 'Les Corbeaux',
      workId: 'w1',
      cycleId: 'c1',
      resumeOrdinal: 6,
      episodeIds: const {'e6', 'e7'},
      episodeNumbers: const [6, 7],
      film: false,
      attendeeMembershipIds: {_membership(server, 'other0')},
      key: 'k1',
    ),
  );
  return store;
}

final _playlists = FakePlaylists()
  ..add('r1', 'a')
  ..play('r1', 'z', resume: 6);

Future<void> _open(
  WidgetTester tester,
  FakeServer server, {
  String location = '/rooms/r1/members',
  AppLanguage language = AppLanguage.fr,
  Size size = const Size(390, 1200),
  double textScale = 1,
  MemorySessionGate? session,
  PendingSessionStore? pending,
  SessionsRepository? sessions,
}) => pumpApp(
  tester,
  language: language,
  location: location,
  session: session ?? MemorySessionGate(server.viewer),
  size: size,
  textScale: textScale,
  overrides: [
    roomsRepositoryProvider.overrideWithValue(server),
    invitationsRepositoryProvider.overrideWithValue(server),
    joinRequestsRepositoryProvider.overrideWithValue(server),
    roomTitlesAvailableProvider.overrideWithValue(false),
    if (pending != null) ...[
      pendingSessionStoreProvider.overrideWithValue(pending),
      // The page of the room has its card.
      playlistRepositoryProvider.overrideWithValue(_playlists),
      workRepositoryProvider.overrideWithValue(_playlists),
      playlistShownProvider.overrideWithValue(true),
    ],
    if (sessions != null)
      sessionsRepositoryProvider.overrideWithValue(sessions),
  ],
);

Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// While an answer is held, the spinner never settles.
Future<void> _pressAndHold(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 500));
  }
}

bool _enabled(WidgetTester tester, Finder finder) =>
    tester.widget<ButtonStyleButton>(finder).enabled;

bool _focused(WidgetTester tester, Finder finder) =>
    Focus.of(tester.element(finder)).hasFocus;

String _address(WidgetTester tester) =>
    GoRouter.of(tester.element(find.byType(Scaffold).first))
        .routerDelegate
        .currentConfiguration
        .uri
        .path;

void main() {
  setUpAll(loadTiedFonts);

  group('a member', () {
    testWidgets('leaves with the admission shown, and Rooms says it once', (
      tester,
    ) async {
      final server = _server()..addRoom('r2', 'Nous deux');
      final mine = _membership(server, 'me');
      await _open(tester, server);
      await _press(tester, _leave);
      expect(_heading(fr.leaveTitle('Les Corbeaux')), findsOneWidget);
      expect(find.text(fr.leaveBody), findsOneWidget);
      expect(server.departures, isEmpty);
      await _press(tester, _other);

      expect(server.departures, [(mine, null)]);
      expect(_address(tester), '/rooms');
      expect(_left, findsOneWidget);
      expect(_focused(tester, _left), isTrue);
      expect(find.byKey(const ValueKey('room-card-r1')), findsNothing);
      expect(find.byKey(const ValueKey('room-card-r2')), findsOneWidget);

      await _press(tester, find.byKey(const ValueKey('room-card-r2')));
      await _press(tester, find.bySemanticsLabel(fr.shellBackToRooms));
      expect(_left, findsNothing);
      expect(find.byKey(const ValueKey('room-card-r1')), findsNothing);
    });

    testWidgets('stays: nothing is sent, and the button has the focus', (
      tester,
    ) async {
      final server = _server();
      await _open(tester, server);
      await _press(tester, _leave);
      expect(_focused(tester, find.text(fr.leaveStay)), isTrue);
      await _press(tester, _main);
      expect(server.departures, isEmpty);
      expect(_focused(tester, find.text(fr.leaveRoom)), isTrue);
    });

    testWidgets('the closed-room page is never shown on the way', (
      tester,
    ) async {
      final server = _server();
      await _open(tester, server);
      await _press(tester, _leave);
      await tester.tap(_other);
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 25));
        expect(_closed, findsNothing);
      }
      expect(_left, findsOneWidget);
    });

    testWidgets('working, nothing else can be pressed', (tester) async {
      final server = _server();
      server.holds['leave'] = Completer();
      await _open(tester, server);
      await _press(tester, _leave);
      await _pressAndHold(tester, _other);
      expect(find.text(fr.leaving), findsOneWidget);
      expect(_enabled(tester, _leave), isFalse);
      server.holds['leave']!.complete();
      await tester.pumpAndSettle();
      expect(server.departures, hasLength(1));
      expect(_left, findsOneWidget);
    });

    testWidgets('who runs the room now is asked who takes over', (
      tester,
    ) async {
      final server = _server();
      await _open(tester, server);
      await _press(tester, _leave);
      server.promote('r1', 'me');
      await _press(tester, _other);
      expect(_heading(fr.takeOverTitle), findsOneWidget);
      expect(server.departures, hasLength(1));
    });

    testWidgets('an archived room says so, with no way to try again', (
      tester,
    ) async {
      final server = _server();
      server.failures['leave'] = const LeaveRefused(LeaveRefusal.archived);
      await _open(tester, server);
      await _press(tester, _leave);
      await _press(tester, _other);
      expect(find.text(fr.leaveFailedTitle), findsOneWidget);
      expect(find.text(fr.sessionArchived), findsOneWidget);
      expect(_again, findsNothing);
      expect(_focused(tester, find.text(fr.leaveFailedTitle)), isTrue);
    });

    testWidgets('an expired session offers to sign in again', (tester) async {
      final server = _server();
      server.failures['leave'] = const DataFailure(FailureKind.authExpired);
      await _open(tester, server);
      await _press(tester, _leave);
      await _press(tester, _other);
      expect(
        find.widgetWithText(FilledButton, fr.errorSignInAgain),
        findsOneWidget,
      );
    });

    testWidgets('removed meanwhile, the page says that the room is closed', (
      tester,
    ) async {
      final server = _server();
      await _open(tester, server);
      server.takeOut('r1', _membership(server, 'me'));
      await _press(tester, _leave);
      expect(_closed, findsOneWidget);
      expect(server.departures, isEmpty);
    });
  });

  group('a lost answer', () {
    testWidgets('the room is closed to them: they have left', (tester) async {
      final server = _server();
      final mine = _membership(server, 'me');
      await _open(tester, server);
      await _press(tester, _leave);
      server
        ..failures['leave'] = _offline
        ..depart('r1', mine);
      await _press(tester, _other);
      expect(_left, findsOneWidget);
      expect(_closed, findsNothing);
    });

    testWidgets('still there: the same admission is sent again', (
      tester,
    ) async {
      final server = _server();
      final mine = _membership(server, 'me');
      server.failures['leave'] = _offline;
      await _open(tester, server);
      await _press(tester, _leave);
      await _press(tester, _other);
      expect(find.text(fr.leaveFailedTitle), findsOneWidget);
      expect(_left, findsNothing);
      server.failures.clear();
      await _press(tester, _again);
      expect(server.departures, [(mine, null), (mine, null)]);
      expect(_left, findsOneWidget);
    });

    testWidgets('nobody knows: only the same request can be sent, and a read '
        'that failed never says that they left', (tester) async {
      final server = _server(role: MemberRole.creator);
      final mine = _membership(server, 'me');
      final heir = _membership(server, 'other1');
      await _open(tester, server);
      await _press(tester, _leave);
      await _press(tester, _heir(1));
      await _press(tester, _main);
      server
        ..failures['handOver'] = _offline
        ..failures['members'] = const DataFailure(FailureKind.notFound)
        ..depart('r1', mine, heir);
      await _press(tester, _other);
      expect(_left, findsNothing);
      expect(server.departures, [(mine, heir)]);
      if (_again.evaluate().isNotEmpty) {
        server.failures.clear();
        await _press(tester, _again);
        expect(server.departures, [(mine, heir), (mine, heir)]);
      }
    });

    testWidgets('offline for everything: in doubt, then sent again as it was', (
      tester,
    ) async {
      final server = _server(role: MemberRole.creator);
      final mine = _membership(server, 'me');
      final heir = _membership(server, 'other1');
      await _open(tester, server);
      await _press(tester, _leave);
      await _press(tester, _heir(1));
      await _press(tester, _main);
      server
        ..failures['handOver'] = _offline
        ..failures['members'] = _offline;
      await _press(tester, _other);
      expect(find.text(fr.leaveUnknownTitle), findsOneWidget);
      expect(_enabled(tester, _leave), isFalse);
      server.failures.clear();
      await _press(tester, _again);
      expect(server.departures, [(mine, heir), (mine, heir)]);
      expect(_left, findsOneWidget);
    });
  });

  group('who runs the room', () {
    testWidgets('alone, the room closes with them, and only once agreed', (
      tester,
    ) async {
      final server = _server(role: MemberRole.creator, others: 0);
      final mine = _membership(server, 'me');
      await _open(tester, server);
      await _press(tester, _leave);
      expect(find.text(fr.closeBody), findsOneWidget);
      expect(find.text(fr.closeConfirm), findsOneWidget);
      await _press(tester, _main);
      expect(server.departures, isEmpty);
      expect(_focused(tester, find.text(fr.leaveRoom)), isTrue);
      await _press(tester, _leave);
      await _press(tester, _other);
      expect(server.calls, contains('close'));
      expect(server.departures, [(mine, null)]);
      expect(_left, findsOneWidget);
    });

    testWidgets('alone, a link that works and who waits are said, and asked '
        'again when someone else asks', (tester) async {
      final server = _server(role: MemberRole.creator, others: 0)
        ..createLink('r1')
        ..asked('r1', ['Zoé']);
      await _open(tester, server);
      await _press(tester, _leave);
      String body(int count) =>
          '${fr.closeBody} ${fr.removeEndsLinkAndRequests(count)}';
      expect(find.text(body(1)), findsOneWidget);
      server.asked('r1', ['Zoé', 'Max']);
      await _press(tester, _other);
      expect(server.departures, isEmpty);
      expect(find.text(body(2)), findsOneWidget);
      await _press(tester, _other);
      expect(server.departures, hasLength(1));
    });

    testWidgets('alone, a lost answer sends the closing again, never a simple '
        'departure', (tester) async {
      final server = _server(role: MemberRole.creator, others: 0);
      await _open(tester, server);
      await _press(tester, _leave);
      server.failures['close'] = _offline;
      await _press(tester, _other);
      expect(find.text(fr.leaveFailedTitle), findsOneWidget);
      server.failures.clear();
      await _press(tester, _again);
      expect(server.calls, isNot(contains('leave')));
      expect(server.calls.where((one) => one == 'close'), hasLength(2));
      expect(_left, findsOneWidget);
    });

    testWidgets('someone came in meanwhile: the room stays open and they are '
        'the one to choose', (tester) async {
      final server = _server(role: MemberRole.creator, others: 0);
      await _open(tester, server);
      await _press(tester, _leave);
      server.all['r1']!.members.add(
        Member(
          id: 'new',
          membershipId: 'in-new',
          displayName: 'Zoé',
          role: MemberRole.member,
          since: DateTime.utc(2026, 12, 28),
        ),
      );
      await _press(tester, _other);
      expect(_left, findsNothing);
      expect(_heading(fr.takeOverTitle), findsOneWidget);
      expect(find.byKey(const ValueKey('heir-new')), findsOneWidget);
    });

    testWidgets('hands it to the one ticked, the oldest by default', (
      tester,
    ) async {
      final server = _server(role: MemberRole.creator);
      final (mine, first) = (
        _membership(server, 'me'),
        _membership(server, 'other0'),
      );
      await _open(tester, server);
      await _press(tester, _leave);
      await _press(tester, _main);
      expect(find.text(fr.takeOverBody('Ami 0')), findsOneWidget);
      expect(server.departures, isEmpty);
      await _press(tester, _other);
      expect(server.departures, [(mine, first)]);
      expect(server.all['r1']!.members.first.role, MemberRole.creator);
      expect(_left, findsOneWidget);
    });

    testWidgets('the arrows change who is ticked', (tester) async {
      final server = _server(role: MemberRole.creator);
      final second = _membership(server, 'other1');
      await _open(tester, server);
      await _press(tester, _leave);
      // The choice has the focus, not the button under it.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await _press(tester, _main);
      await _press(tester, _other);
      expect(server.departures.single.$2, second);
    });

    testWidgets('the link and the requests are said, and asked again when more '
        'would end', (tester) async {
      final server = _server(role: MemberRole.creator)..createLink('r1');
      server.asked('r1', ['Zoé']);
      await _open(tester, server);
      await _press(tester, _leave);
      await _press(tester, _main);
      String body(int count) =>
          '${fr.takeOverBody('Ami 0')} ${fr.removeEndsLinkAndRequests(count)}';
      expect(find.text(body(1)), findsOneWidget);
      server.asked('r1', ['Zoé', 'Max']);
      await _press(tester, _other);
      expect(server.departures, isEmpty);
      expect(find.text(body(2)), findsOneWidget);
      await _press(tester, _other);
      expect(server.departures, hasLength(1));
      expect(server.links['r1']!.first.live, isFalse);
    });

    testWidgets('"Rester", at the choice and at the question, sends nothing', (
      tester,
    ) async {
      final server = _server(role: MemberRole.creator);
      await _open(tester, server);
      await _press(tester, _leave);
      await _press(tester, _stay);
      expect(_focused(tester, find.text(fr.leaveRoom)), isTrue);
      await _press(tester, _leave);
      await _press(tester, _main);
      await _press(tester, _main);
      expect(find.text(fr.leaveRoom), findsOneWidget);
      expect(server.departures, isEmpty);
    });

    testWidgets('refused, the next one is ticked but sent only once agreed', (
      tester,
    ) async {
      final server = _server(role: MemberRole.creator);
      final (first, second) = (
        _membership(server, 'other0'),
        _membership(server, 'other1'),
      );
      server.blocked.add(first);
      await _open(tester, server);
      await _press(tester, _leave);
      await _press(tester, _main);
      await _press(tester, _other);
      expect(server.departures.map((one) => one.$2), [first]);
      expect(find.text(fr.takeOverCannot), findsOneWidget);

      // Neither a tap nor the arrows tick the one who cannot.
      await tester.tap(_heir(0));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await _press(tester, _main);
      expect(find.text(fr.takeOverBody('Ami 1')), findsOneWidget);
      expect(server.departures, hasLength(1));
      await _press(tester, _other);
      expect(server.departures.last.$2, second);
      expect(_left, findsOneWidget);
    });

    testWidgets('nobody can: it leads to the first "Retirer", and does not go '
        'round', (tester) async {
      final server = _server(role: MemberRole.creator);
      server.blocked.addAll([
        _membership(server, 'other0'),
        _membership(server, 'other1'),
      ]);
      await _open(tester, server);
      await _press(tester, _leave);
      for (var i = 0; i < 2; i++) {
        await _press(tester, _main);
        await _press(tester, _other);
      }
      expect(_heading(fr.takeOverNobodyTitle), findsOneWidget);
      expect(find.text(fr.takeOverNobodyBody(2, 'Ami 0')), findsOneWidget);
      await _press(tester, _main);
      expect(server.departures, hasLength(2));
      expect(
        Focus.of(
          tester.element(
            find.descendant(
              of: find.byKey(const ValueKey('member-remove-other0')),
              matching: find.text(fr.memberRemove),
            ),
          ),
        ).hasFocus,
        isTrue,
      );
      await _press(tester, _leave);
      expect(_heading(fr.takeOverNobodyTitle), findsOneWidget);
    });
  });

  group('an evening not sent', () {
    late FakeServer server;
    late MemoryPendingSessionStore store;
    late _Sessions sessions;

    Future<void> start(WidgetTester tester) async {
      server = _server();
      store = await _evening(server);
      sessions = _Sessions();
      await _open(tester, server, pending: store, sessions: sessions);
    }

    testWidgets('is said first, and goes only once they have left', (
      tester,
    ) async {
      await start(tester);
      await _press(tester, _leave);
      expect(_heading(fr.leaveUnsentTitle), findsOneWidget);
      expect(find.textContaining('6 à 7'), findsWidgets);
      expect(find.textContaining('Ami 0'), findsWidgets);
      await _press(tester, _other);
      expect(_heading(fr.leaveTitle('Les Corbeaux')), findsOneWidget);
      expect(store.read('me'), contains('r1'));
      server.holds['leave'] = Completer();
      await _pressAndHold(tester, _other);
      expect(store.read('me'), contains('r1'));
      server.holds['leave']!.complete();
      await tester.pumpAndSettle();
      expect(store.read('me'), isEmpty);
      expect(sessions.sent, isEmpty);
      expect(_left, findsOneWidget);
    });

    testWidgets('stays after a departure that failed', (tester) async {
      await start(tester);
      server.failures['leave'] = _offline;
      await _press(tester, _leave);
      await _press(tester, _other);
      await _press(tester, _other);
      expect(find.text(fr.leaveFailedTitle), findsOneWidget);
      expect(store.read('me'), contains('r1'));
    });

    testWidgets('stays when the person stays', (tester) async {
      await start(tester);
      await _press(tester, _leave);
      await _press(tester, _stay);
      expect(store.read('me'), contains('r1'));
      expect(server.departures, isEmpty);
      expect(_focused(tester, find.text(fr.leaveRoom)), isTrue);
    });

    testWidgets('had arrived: nothing is said about it', (tester) async {
      await start(tester);
      sessions.found = 's1';
      await _press(tester, _leave);
      expect(_heading(fr.leaveUnsentTitle), findsNothing);
      expect(_heading(fr.leaveTitle('Les Corbeaux')), findsOneWidget);
      expect(store.read('me'), isEmpty);
    });

    testWidgets('its session deleted since (#256): nothing is said, the '
        'evening goes', (tester) async {
      await start(tester);
      sessions.found = const SessionRefused(SessionRefusal.deleted);
      await _press(tester, _leave);
      expect(_heading(fr.leaveUnsentTitle), findsNothing);
      expect(_heading(fr.leaveTitle('Les Corbeaux')), findsOneWidget);
      expect(store.read('me'), isEmpty);
    });

    testWidgets('nobody knows whether it arrived: nobody leaves', (
      tester,
    ) async {
      await start(tester);
      sessions.found = _offline;
      await _press(tester, _leave);
      expect(find.text(fr.leaveFailedTitle), findsOneWidget);
      expect(_heading(fr.leaveUnsentTitle), findsNothing);
      expect(store.read('me'), contains('r1'));
      sessions.found = null;
      await _press(tester, _again);
      expect(_heading(fr.leaveUnsentTitle), findsOneWidget);
    });

    testWidgets('is sent, then the question comes', (tester) async {
      await start(tester);
      await _press(tester, _leave);
      await _press(tester, _main);
      expect(sessions.sent, ['k1']);
      expect(store.read('me'), isEmpty);
      expect(_heading(fr.leaveTitle('Les Corbeaux')), findsOneWidget);
      expect(server.departures, isEmpty);
    });

    testWidgets('without a network it waits, and the sheet says so', (
      tester,
    ) async {
      await start(tester);
      sessions
        ..refusal = _offline
        ..hold = Completer();
      await _press(tester, _leave);
      // Disabled for a while: that is when the focus is lost.
      await _pressAndHold(tester, _main);
      expect(_enabled(tester, _main), isFalse);
      sessions.hold!.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('leave-unsent-failed')), findsOneWidget);
      expect(find.text(fr.pendingNoNetwork), findsWidgets);
      expect(_focused(tester, find.text(fr.pendingSend).last), isTrue);
      expect(store.read('me'), contains('r1'));
      expect(server.departures, isEmpty);
    });

    testWidgets('the room has moved on: back to the room, which says it', (
      tester,
    ) async {
      await start(tester);
      sessions.refusal = const SessionRefused(SessionRefusal.progressChanged);
      await _press(tester, _leave);
      await _press(tester, _main);
      expect(_address(tester), '/rooms/r1');
      expect(find.text(fr.pendingRoomMoved), findsOneWidget);
      expect(store.read('me'), contains('r1'));
      expect(server.departures, isEmpty);
    });
  });

  testWidgets('the answer comes on another tab: nothing moves there', (
    tester,
  ) async {
    final server = _server();
    final store = await _evening(server);
    server.holds['leave'] = Completer();
    await _open(tester, server, pending: store, sessions: _Sessions());
    await _press(tester, _leave);
    await _press(tester, _other);
    await _pressAndHold(tester, _other);
    await tester.tap(find.text(fr.shellDiscover.toUpperCase()).last);
    await tester.pump(const Duration(seconds: 1));
    final before = _address(tester);
    expect(before, '/discover');
    server.holds['leave']!.complete();
    await tester.pumpAndSettle();
    expect(_address(tester), before);
    expect(store.read('me'), isEmpty);
  });

  testWidgets('a failure or a question on another tab takes nothing there', (
    tester,
  ) async {
    for (final held in ['leave', 'members']) {
      final server = _server();
      await tester.pumpWidget(const SizedBox());
      await _open(tester, server);
      if (held == 'leave') {
        await _press(tester, _leave);
        server.holds['leave'] = Completer();
        await _pressAndHold(tester, _other);
        expect(find.text(fr.leaving), findsOneWidget);
      } else {
        server.holds['members'] = Completer();
        await _pressAndHold(tester, _leave);
      }
      await tester.tap(find.text(fr.shellDiscover.toUpperCase()).last);
      await tester.pump(const Duration(seconds: 1));
      final focus = FocusManager.instance.primaryFocus;
      if (held == 'leave') {
        // A refusal shows its card at once: the room is not read again.
        server.holds[held]!.completeError(
          const DataFailure(FailureKind.tooManyRequests),
        );
      } else {
        server.holds[held]!.complete();
      }
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, focus, reason: held);
      expect(find.byType(BottomSheet), findsNothing, reason: held);
      await tester.tap(find.text(fr.shellRooms.toUpperCase()).last);
      await tester.pumpAndSettle();
      expect(
        find.text(fr.leaveFailedTitle),
        held == 'leave' ? findsOneWidget : findsNothing,
        reason: 'it waits on its page',
      );
    }
  });

  testWidgets('from a long list of rooms, scrolled down, it is still said', (
    tester,
  ) async {
    final server = _server();
    for (var i = 2; i < 14; i++) {
      server.addRoom('r$i', 'Salon $i');
    }
    await _open(tester, server, location: '/rooms', size: const Size(390, 640));
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    GoRouter.of(tester.element(find.byType(ListView))).go('/rooms/r1/members');
    await tester.pumpAndSettle();
    await _press(tester, _leave);
    await _press(tester, _other);
    expect(_left.hitTestable(), findsOneWidget);
    expect(_focused(tester, _left), isTrue);
  });

  testWidgets('the list read before is never shown under the note, nor when it '
      'cannot be read again', (tester) async {
    final server = _server();
    final card = find.byKey(const ValueKey('room-card-r1'));
    await _open(tester, server, location: '/rooms');
    expect(card, findsOneWidget);
    GoRouter.of(tester.element(card)).go('/rooms/r1/members');
    await tester.pumpAndSettle();
    await _press(tester, _leave);
    server.holds['rooms'] = Completer();
    await _pressAndHold(tester, _other);
    expect(_left, findsOneWidget);
    expect(card, findsNothing);
    server.holds['rooms']!.completeError(_offline);
    await tester.pumpAndSettle();
    expect(find.text(fr.roomsLoadError), findsOneWidget);
    expect(_left, findsOneWidget);
    expect(card, findsNothing);
  });

  test('an answer after the sign-out writes nothing', () {
    // The data of a person goes with their container (#14).
    final container = ProviderContainer();
    final left = container.read(roomLeftProvider);
    container.dispose();
    expect(() => left(const Room(id: 'r1', name: 'A')), returnsNormally);
  });

  testWidgets('signed out during the call: nothing of theirs is touched', (
    tester,
  ) async {
    final server = _server();
    final session = MemorySessionGate('me');
    server.holds['leave'] = Completer();
    await _open(tester, server, session: session);
    await _press(tester, _leave);
    await _pressAndHold(tester, _other);
    session.signOut();
    await tester.pump(const Duration(seconds: 1));
    server.holds['leave']!.complete();
    await tester.pumpAndSettle();
    expect(_left, findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final language in AppLanguage.values) {
    testWidgets('every sheet fits 320 at 200 % (${language.name})', (
      tester,
    ) async {
      final server = _server(role: MemberRole.creator);
      server.blocked.addAll([
        _membership(server, 'other0'),
        _membership(server, 'other1'),
      ]);
      server
        ..createLink('r1')
        ..asked('r1', ['Zoé']);
      final store = await _evening(server);
      await _open(
        tester,
        server,
        language: language,
        size: const Size(320, 640),
        textScale: 2,
        pending: store,
        sessions: _Sessions(),
      );
      await _press(tester, _leave);
      await _press(tester, _other);
      for (var i = 0; i < 2; i++) {
        await _press(tester, _main);
        await _press(tester, _other);
      }
      expect(_heading(l10nOf(language).takeOverNobodyTitle), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
