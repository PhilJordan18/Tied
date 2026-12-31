import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/invitations_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/data/sessions_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/sessions/pending_session_store.dart';
import 'package:tied/features/sessions/pending_sessions.dart';
import 'package:tied/l10n/episode_format.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';
import 'support.dart';

final fr = l10nOf(AppLanguage.fr);
final _keep = find.byKey(const ValueKey('sheet-keep'));
final _confirm = find.byKey(const ValueKey('sheet-confirm'));
final _again = find.widgetWithText(FilledButton, fr.loadErrorRetry);
final _closed = find.byKey(const ValueKey('closed-rooms'));
Finder _remove(int friend) =>
    find.byKey(ValueKey('member-remove-other$friend'));

const _offline = DataFailure(FailureKind.offline);

/// What `get_confirmation` answers for the evening that waited.
class _Confirmation implements SessionsRepository {
  _Confirmation(this.answer);
  final Object? answer;

  @override
  Future<String?> confirmation({
    required String roomId,
    required String key,
  }) async {
    if (answer case final Exception failure) throw failure;
    return answer as String?;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// "Les Corbeaux", with Ami 0 and Ami 1.
FakeServer _server({
  bool live = false,
  List<String> asks = const [],
  MemberRole role = MemberRole.creator,
}) {
  final server = FakeServer()
    ..addRoom('r1', 'Les Corbeaux', role: role, others: 2);
  if (live) server.createLink('r1');
  if (asks.isNotEmpty) server.asked('r1', asks);
  return server;
}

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
    if (pending != null) pendingSessionStoreProvider.overrideWithValue(pending),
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

/// The first other member is removed, up to the answer.
Future<void> _removeFirst(WidgetTester tester) async {
  await _press(tester, _remove(0));
  await _press(tester, _confirm);
}

/// Confirms while the answer is held: the spinner never settles.
Future<void> _confirmAndHold(WidgetTester tester) async {
  await tester.tap(_confirm);
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 500));
  }
}

void _resume(WidgetTester tester) {
  for (final state in const [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

bool _enabled(WidgetTester tester, Finder finder) =>
    tester.widget<ButtonStyleButton>(finder).enabled;

bool _focused(WidgetTester tester, Finder finder) =>
    Focus.of(tester.element(finder)).hasFocus;

String _membership(FakeServer server, int friend) => server.all['r1']!.members
    .firstWhere((one) => one.id == 'other$friend')
    .membershipId;

List<String> _listen(WidgetTester tester) {
  final spoken = <String>[];
  tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
    SystemChannels.accessibility,
    (message) async {
      if (message case {
        'type': 'announce',
        'data': {'message': final String said},
      }) {
        spoken.add(said);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
      SystemChannels.accessibility,
      null,
    ),
  );
  return spoken;
}

void main() {
  setUpAll(loadTiedFonts);

  testWidgets('only the creator can remove, and never themselves', (
    tester,
  ) async {
    await _open(tester, _server());
    expect(_remove(0), findsOneWidget);
    expect(_remove(1), findsOneWidget);
    expect(find.text(fr.memberRemove), findsNWidgets(2));
    expect(find.bySemanticsLabel(fr.memberRemoveSpoken('Ami 0')), findsOne);
  });

  testWidgets('a member sees nobody to remove', (tester) async {
    await _open(tester, _server(role: MemberRole.member));
    expect(find.text('Ami 1'), findsOneWidget);
    expect(find.text(fr.memberRemove), findsNothing);
  });

  group('the question', () {
    for (final (name, live, asks, body) in [
      ('nothing else ends', false, <String>[], ''),
      ('a link', true, <String>[], ' Le lien d’invitation s’arrête aussi.'),
      (
        'a link and a request',
        true,
        ['Noah'],
        ' Le lien d’invitation et 1\u00a0demande en attente s’arrêtent aussi.',
      ),
      (
        'a link and requests',
        true,
        ['Noah', 'Sami'],
        ' Le lien d’invitation et 2\u00a0demandes en attente s’arrêtent aussi.',
      ),
      (
        'requests of an expired link',
        false,
        ['Noah', 'Sami'],
        ' 2\u00a0demandes en attente se fermeront aussi.',
      ),
    ]) {
      testWidgets('$name; keeping sends nothing', (tester) async {
        final server = _server(live: live, asks: asks);
        await _open(tester, server);
        await _press(tester, _remove(0));
        expect(find.text('RETIRER AMI 0\u202f?'), findsOneWidget);
        expect(
          find.text('Ami 0 perd le salon et garde son historique.$body'),
          findsOneWidget,
        );
        expect(tester.widget<FilledButton>(_keep).autofocus, isTrue);
        await _press(tester, _keep);
        expect(server.removals, isEmpty);
        expect(_focused(tester, find.text(fr.memberRemove).first), isTrue);
      });
    }

    testWidgets('requests that cannot be counted are said without a number', (
      tester,
    ) async {
      for (final (live, body) in [
        (false, fr.requestsCloseUnknown),
        (true, '${fr.removeEndsLink} ${fr.requestsCloseUnknown}'),
      ]) {
        final server = _server(live: live)..failures['waiting'] = _offline;
        await _open(tester, server);
        await _press(tester, _remove(0));
        expect(find.text('${fr.removeBody('Ami 0')} $body'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(server.removals, isEmpty);
      }
    });

    testWidgets('comes back when more people wait', (tester) async {
      final server = _server(live: true);
      await _open(tester, server);
      await _press(tester, _remove(0));
      server.asked('r1', ['Noah']);
      await _press(tester, _confirm);
      expect(find.textContaining('1\u00a0demande'), findsOneWidget);
      expect(server.removals, isEmpty);
      await _press(tester, _confirm);
      expect(server.removals, hasLength(1));
    });

    testWidgets('fits a small phone with large text, in both languages', (
      tester,
    ) async {
      for (final language in AppLanguage.values) {
        for (final size in const [Size(320, 640), Size(1280, 800)]) {
          final server = _server(live: true, asks: ['Noah', 'Sami']);
          await _open(
            tester,
            server,
            language: language,
            size: size,
            textScale: 2,
          );
          await _press(tester, _remove(1));
          server.failures['remove'] = _offline;
          await _press(tester, _confirm);
          expect(tester.takeException(), isNull);
          expect(
            find.text(l10nOf(language).removeFailedTitle('Ami 1')),
            findsOneWidget,
          );
        }
      }
    });
  });

  testWidgets('removed: the row, the link and the requests go, said once', (
    tester,
  ) async {
    final server = _server(live: true, asks: ['Noah']);
    final leaving = _membership(server, 0);
    await _open(tester, server);
    final spoken = _listen(tester);
    final hold = server.holds['remove'] = Completer<void>();
    await _press(tester, _remove(0));
    await _confirmAndHold(tester);
    expect(find.text(fr.memberRemoving), findsOneWidget);
    expect(_enabled(tester, _remove(0)), isFalse);
    expect(_enabled(tester, _remove(1)), isFalse);
    hold.complete();
    await tester.pumpAndSettle();
    expect(server.removals, [leaving]);
    expect(find.text('Ami 0'), findsNothing);
    expect(find.text('Ami 1'), findsOneWidget);
    expect(find.text(fr.linkNone), findsOneWidget);
    expect(spoken, [fr.removeDone('Ami 0')]);
    expect(_focused(tester, find.text(fr.memberYou('Phil'))), isTrue);
  });

  testWidgets('someone let in again meanwhile: the admission of now is ended', (
    tester,
  ) async {
    final server = _server();
    await _open(tester, server);
    final members = server.all['r1']!.members;
    members[1] = FakeServer.member('other0', 'Ami 0', MemberRole.member);
    await _removeFirst(tester);
    expect(server.removals, hasLength(1));
    expect(members.map((one) => one.id), ['me', 'other1']);
  });

  testWidgets('already gone: no question, and the row leaves', (tester) async {
    final server = _server();
    await _open(tester, server);
    final spoken = _listen(tester);
    server.takeOut('r1', _membership(server, 0));
    await _press(tester, _remove(0));
    expect(_confirm, findsNothing);
    expect(find.text('Ami 0'), findsNothing);
    expect(spoken, [fr.removeDone('Ami 0')]);
  });

  testWidgets('a link created while the question is open is said', (
    tester,
  ) async {
    final server = _server();
    await _open(tester, server);
    await _press(tester, _remove(0));
    server.createLink('r1');
    await _press(tester, _confirm);
    expect(server.removals, isEmpty);
    expect(find.textContaining(fr.removeEndsLink), findsOneWidget);
    await _press(tester, _confirm);
    expect(server.removals, hasLength(1));
  });

  testWidgets('no link is created while someone is being removed', (
    tester,
  ) async {
    final server = _server();
    await _open(tester, server);
    final hold = server.holds['members'] = Completer<void>();
    await tester.tap(_remove(0));
    await tester.pump();
    final create = find.byKey(const ValueKey('link-create'));
    expect(_enabled(tester, create), isFalse);
    hold.complete();
    await tester.pumpAndSettle();
    await _press(tester, _keep);
    expect(_enabled(tester, create), isTrue);
  });

  testWidgets('let in again while it is sent: the button is still theirs', (
    tester,
  ) async {
    final server = _server();
    await _open(tester, server);
    final spoken = _listen(tester);
    final hold = server.holds['remove'] = Completer<void>();
    await _press(tester, _remove(0));
    await _confirmAndHold(tester);
    server.all['r1']!.members.add(
      FakeServer.member('other0', 'Ami 0', MemberRole.member),
    );
    hold.complete();
    await tester.pumpAndSettle();
    expect(find.text('Ami 0'), findsOneWidget);
    expect(spoken, isEmpty);
    expect(
      tester.widget<OutlinedButton>(_remove(0)).focusNode!.hasFocus,
      isTrue,
    );
  });

  testWidgets('an answer that comes on another tab takes no focus there', (
    tester,
  ) async {
    final server = _server();
    await _open(tester, server);
    final hold = server.holds['remove'] = Completer<void>();
    await _press(tester, _remove(0));
    await _confirmAndHold(tester);
    await tester.tap(find.text(fr.shellDiscover.toUpperCase()).last);
    await tester.pump(const Duration(milliseconds: 600));
    expect(location(tester), '/discover');
    final before = FocusManager.instance.primaryFocus;
    hold.complete();
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, before);
  });

  group('a removal that fails', () {
    testWidgets('at the end of a long list is said on screen', (tester) async {
      final server = FakeServer()
        ..addRoom('r1', 'Les Corbeaux', others: 12)
        ..failures['remove'] = _offline;
      await _open(tester, server, size: const Size(320, 640));
      await _press(tester, _remove(11));
      await _press(tester, _confirm);
      final card = tester.getRect(find.text(fr.removeFailedTitle('Ami 11')));
      expect(card.top, greaterThanOrEqualTo(0));
      expect(card.bottom, lessThan(560));
    });

    testWidgets('in doubt, then gone when the app comes back: said once', (
      tester,
    ) async {
      final server = _server();
      await _open(tester, server);
      final spoken = _listen(tester);
      final leaving = _membership(server, 0);
      await _press(tester, _remove(0));
      server.failures
        ..['remove'] = _offline
        ..['members'] = _offline
        ..['newest'] = _offline;
      await _press(tester, _confirm);
      expect(find.text(fr.removeUnknownTitle('Ami 0')), findsOneWidget);
      expect(find.text(fr.loadErrorRetry), findsOneWidget, reason: 'one only');
      server
        ..failures.clear()
        ..takeOut('r1', leaving);
      _resume(tester);
      await tester.pumpAndSettle();
      expect(spoken, [fr.removeDone('Ami 0')]);
      expect(find.text('Ami 0'), findsNothing);
      expect(_focused(tester, find.text(fr.memberYou('Phil'))), isTrue);
    });

    testWidgets('in doubt, then still there: the link is read again too', (
      tester,
    ) async {
      final server = _server();
      await _open(tester, server);
      await _press(tester, _remove(0));
      server.failures
        ..['remove'] = _offline
        ..['members'] = _offline
        ..['newest'] = _offline;
      await _press(tester, _confirm);
      expect(find.text(fr.linkUnknownTitle), findsOneWidget);
      server.failures.clear();
      await _press(tester, _again);
      expect(find.text(fr.removeFailedTitle('Ami 0')), findsOneWidget);
      expect(find.text(fr.linkUnknownTitle), findsNothing);
      expect(server.removals, hasLength(1));
    });

    testWidgets('then a new link: Try again asks before ending it', (
      tester,
    ) async {
      final server = _server()..failures['remove'] = _offline;
      await _open(tester, server);
      await _removeFirst(tester);
      server
        ..failures.clear()
        ..createLink('r1');
      await _press(tester, _again);
      expect(server.removals, hasLength(1));
      expect(find.textContaining(fr.removeEndsLink), findsOneWidget);
      await _press(tester, _confirm);
      expect(server.removals.toSet(), hasLength(1), reason: 'same admission');
      expect(find.text('Ami 0'), findsNothing);
    });

    testWidgets('while they are still there: not removed yet, and Try again '
        'sends the same admission', (tester) async {
      final server = _server()..failures['remove'] = _offline;
      await _open(tester, server);
      await _removeFirst(tester);
      expect(find.text(fr.removeFailedTitle('Ami 0')), findsOneWidget);
      expect(
        _focused(tester, find.text(fr.removeFailedTitle('Ami 0'))),
        isTrue,
      );
      expect(_enabled(tester, _remove(0)), isTrue);
      server.failures.clear();
      await _press(tester, _again);
      expect(server.removals, hasLength(2));
      expect(server.removals.toSet(), hasLength(1));
      expect(find.text('Ami 0'), findsNothing);
      expect(_again, findsNothing);
    });

    testWidgets('though it was done: they are gone, and nothing failed', (
      tester,
    ) async {
      final server = _server();
      await _open(tester, server);
      final leaving = _membership(server, 0);
      await _press(tester, _remove(0));
      server
        ..failures['remove'] = const DataFailure(FailureKind.timeout)
        ..takeOut('r1', leaving);
      await _press(tester, _confirm);
      expect(find.text('Ami 0'), findsNothing);
      expect(_again, findsNothing);
    });

    testWidgets(
      'and nobody can tell: not confirmed, and Try again only reads',
      (tester) async {
        final server = _server();
        await _open(tester, server);
        await _press(tester, _remove(0));
        server.failures
          ..['remove'] = _offline
          ..['members'] = _offline;
        await _press(tester, _confirm);
        final doubt = find.text(fr.removeUnknownTitle('Ami 0'));
        expect(doubt, findsOneWidget);
        expect(find.text('Ami 0'), findsOneWidget);
        expect(_enabled(tester, _remove(0)), isFalse);
        expect(_enabled(tester, _remove(1)), isTrue);

        await _press(tester, _again);
        expect(doubt, findsOneWidget);
        server.failures.remove('members');
        await _press(tester, _again);
        expect(server.removals, hasLength(1));
        expect(doubt, findsNothing);
        expect(find.text(fr.removeFailedTitle('Ami 0')), findsOneWidget);

        server.failures.clear();
        await _press(tester, _again);
        expect(server.removals, hasLength(2));
        expect(find.text('Ami 0'), findsNothing);
      },
    );

    testWidgets('and was done, seen once the network is back', (tester) async {
      final server = _server();
      await _open(tester, server);
      final leaving = _membership(server, 0);
      await _press(tester, _remove(0));
      server.failures
        ..['remove'] = _offline
        ..['members'] = _offline;
      await _press(tester, _confirm);
      server
        ..failures.clear()
        ..takeOut('r1', leaving);
      await _press(tester, _again);
      expect(server.removals, hasLength(1));
      expect(find.text('Ami 0'), findsNothing);
      expect(find.text(fr.removeUnknownTitle('Ami 0')), findsNothing);
    });

    testWidgets('refused, as in an archived room: why, and nothing to try '
        'again', (tester) async {
      final server = _server()
        ..failures['remove'] = const DataFailure(FailureKind.refused);
      await _open(tester, server);
      await _removeFirst(tester);
      expect(find.text(fr.removeFailedTitle('Ami 0')), findsOneWidget);
      expect(find.text(fr.errorRefused), findsOneWidget);
      expect(_again, findsNothing);
    });

    testWidgets('before the question: nothing was sent', (tester) async {
      final server = _server();
      await _open(tester, server);
      server.failures['newest'] = _offline;
      await _press(tester, _remove(0));
      expect(_confirm, findsNothing);
      expect(find.text(fr.removeFailedTitle('Ami 0')), findsOneWidget);
      server.failures.clear();
      await _press(tester, _again);
      expect(_confirm, findsOneWidget);
      expect(server.removals, isEmpty);
    });
  });

  testWidgets('confirmed, then the network drops: the row does not come back', (
    tester,
  ) async {
    final server = _server();
    await _open(tester, server);
    final hold = server.holds['remove'] = Completer<void>();
    await _press(tester, _remove(0));
    await _confirmAndHold(tester);
    server.failures['members'] = _offline;
    hold.complete();
    await tester.pumpAndSettle();
    expect(find.text('Ami 0'), findsNothing);
    expect(find.text('Ami 1'), findsOneWidget);
  });

  testWidgets('left before the answer: the room shows who is still in it', (
    tester,
  ) async {
    final server = _server();
    await _open(tester, server);
    final hold = server.holds['remove'] = Completer<void>();
    await _press(tester, _remove(0));
    await _confirmAndHold(tester);
    await tester.tap(find.bySemanticsLabel(fr.roomBack('Les Corbeaux')));
    await tester.pump(const Duration(milliseconds: 600));
    hold.complete();
    await tester.pumpAndSettle();
    await _press(tester, find.byKey(const ValueKey('room-members')));
    expect(find.text('Ami 0'), findsNothing);
    expect(find.text('Ami 1'), findsOneWidget);
  });

  group('the removed person', () {
    for (final path in ['/rooms/r1', '/rooms/r1/members']) {
      testWidgets('is told on $path when the app comes back', (tester) async {
        final server = _server(role: MemberRole.member);
        await _open(tester, server, location: path);
        expect(_closed, findsNothing);
        server.all.remove('r1');
        _resume(tester);
        await tester.pumpAndSettle();
        expect(heading(tester), fr.roomClosedTitle);
        expect(find.text(fr.roomClosedBody), findsOneWidget);
        expect(find.text('TIED'), findsOneWidget);
        expect(find.textContaining('Ami'), findsNothing);
        await _press(tester, _closed);
        expect(location(tester), '/rooms');
        expect(find.text('Les Corbeaux'), findsNothing);
      });
    }

    for (final (answer, said, kept, outcome) in [
      (
        null,
        fr.pendingUnconfirmed,
        true,
        'absent, which only answers someone still in the room: it stays',
      ),
      ('s0', fr.pendingSaved, false, 'arrived: "C\'est noté"'),
      (
        const DataFailure(FailureKind.notFound),
        fr.pendingUnconfirmed,
        true,
        'a 404: it stays on the device',
      ),
      (_offline, fr.pendingUnconfirmed, true, 'no answer: it stays'),
      (
        const SessionRefused(SessionRefusal.deleted),
        fr.pendingUnconfirmed,
        false,
        'its session deleted since (#256): it goes',
      ),
      (
        const DataFailure(
          FailureKind.notFound,
          PostgrestException(message: 'room_unavailable', code: '42501'),
        ),
        fr.pendingUnconfirmed,
        false,
        'refused as room_unavailable, the person removed: it goes',
      ),
      (
        const DataFailure(
          FailureKind.notFound,
          PostgrestException(message: 'permission denied', code: '42501'),
        ),
        fr.pendingUnconfirmed,
        true,
        'another 42501: it stays',
      ),
    ]) {
      testWidgets('an evening that waited for the room, the server asked '
          'first (#50); $outcome', (tester) async {
        final server = _server(role: MemberRole.member);
        final store = MemoryPendingSessionStore();
        await store.write(
          server.viewer,
          PendingSession(
            roomId: 'r1',
            roomName: 'Les Corbeaux',
            workId: 'w1',
            cycleId: 'c1',
            resumeOrdinal: 6,
            episodeIds: const {'e6', 'e7', 'e8', 'e9'},
            episodeNumbers: const [6, 7, 8, 9],
            film: false,
            attendeeMembershipIds: const {'m1'},
            key: 'k1',
          ),
        );
        await _open(
          tester,
          server,
          location: '/rooms/r1',
          pending: store,
          sessions: _Confirmation(answer),
        );
        server.all.remove('r1');
        _resume(tester);
        await tester.pumpAndSettle();
        expect(heading(tester), fr.roomClosedTitle);
        expect(find.text(said), findsOneWidget);
        expect(
          find.text(fr.sessionEpisodes(4, fr.episodeNumbers([6, 7, 8, 9]))),
          findsOneWidget,
        );
        expect(store.read(server.viewer), contains('r1'));
        await _press(tester, _closed);
        expect(store.read(server.viewer).containsKey('r1'), kept);
      });
    }

    testWidgets('is told when they pull the page down', (tester) async {
      final server = _server(role: MemberRole.member);
      await _open(tester, server, location: '/rooms/r1');
      server.all.remove('r1');
      await tester.fling(find.text('LES CORBEAUX'), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(heading(tester), fr.roomClosedTitle);
    });

    testWidgets('who never saw the room gets the usual page', (tester) async {
      await _open(tester, FakeServer(), location: '/rooms/r1');
      expect(heading(tester), fr.noAccessTitle);
      expect(_closed, findsNothing);
    });

    testWidgets('is told nothing by a failure', (tester) async {
      for (final kind in [
        FailureKind.offline,
        FailureKind.timeout,
        FailureKind.authExpired,
      ]) {
        final server = _server(role: MemberRole.member);
        await _open(tester, server, location: '/rooms/r1');
        for (final call in ['room', 'members', 'rooms']) {
          server.failures[call] = DataFailure(kind);
        }
        _resume(tester);
        await tester.pumpAndSettle();
        expect(_closed, findsNothing, reason: kind.name);
        expect(find.text(fr.noAccessTitle), findsNothing, reason: kind.name);
      }
    });

    testWidgets('leaves nothing for the next account', (tester) async {
      final server = _server(role: MemberRole.member);
      final session = MemorySessionGate('me');
      await _open(tester, server, location: '/rooms/r1', session: session);
      server.all.remove('r1');
      session
        ..signOut()
        ..signIn('someone-else');
      await tester.pumpAndSettle();
      GoRouter.of(tester.element(find.byType(Navigator).last)).go('/rooms/r1');
      await tester.pumpAndSettle();
      expect(_closed, findsNothing);
    });

    testWidgets('has a page that fits, in both languages', (tester) async {
      for (final language in AppLanguage.values) {
        for (final size in const [Size(320, 640), Size(1280, 800)]) {
          final server = _server(role: MemberRole.member);
          await _open(
            tester,
            server,
            location: '/rooms/r1',
            language: language,
            size: size,
            textScale: 2,
          );
          server.all.remove('r1');
          _resume(tester);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(heading(tester), l10nOf(language).roomClosedTitle);
        }
      }
    });
  });

  testWidgets('a creator who loses the room while removing sees it closed', (
    tester,
  ) async {
    final server = _server();
    await _open(tester, server);
    await _press(tester, _remove(0));
    server
      ..failures['remove'] = const DataFailure(FailureKind.notFound)
      ..all.remove('r1');
    await _press(tester, _confirm);
    expect(heading(tester), fr.roomClosedTitle);
    expect(find.text(fr.removeFailedTitle('Ami 0')), findsNothing);
  });

  testWidgets('after a cut, trying a request again also reads the link again', (
    tester,
  ) async {
    final server = _server(live: true, asks: ['Noah']);
    await _open(tester, server, location: '/rooms/r1');
    for (final call in ['answer', 'waiting', 'newest']) {
      server.failures[call] = _offline;
    }
    _resume(tester);
    await tester.pumpAndSettle(const Duration(milliseconds: 600));
    expect(find.text(fr.linkUnknownTitle), findsOneWidget);
    server.failures.clear();
    await _press(tester, _again);
    expect(find.text(fr.linkUnknownTitle), findsNothing);
    expect(find.byKey(const ValueKey('requests-end-link')), findsOneWidget);
    expect(server.links['r1']!.first.state, InvitationState.live);
  });
}
