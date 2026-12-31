import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/data/archive_repository.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/notifications_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/data/sessions_repository.dart';
import 'package:tied/data/work_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/rooms/room_provider.dart';
import 'package:tied/features/sessions/pending_session_store.dart';
import 'package:tied/features/sessions/pending_sessions.dart';
import 'package:tied/l10n/episode_format.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';
import '../../support/readable.dart';
import '../../support/touch.dart';
import '../history/history_support.dart';
import 'playlist_support.dart';
import 'support.dart';

final fr = l10nOf(AppLanguage.fr);
final _day = DateTime.utc(2026, 12, 28, 12);
const _offline = DataFailure(FailureKind.offline);

Finder _key(String name) => find.byKey(ValueKey(name));
final _archive = _key('room-archive');
final _yes = _key('leave-other');
final _no = _key('leave-main');
final _cancel = _key('archive-cancel');
final _accept = _key('archive-accept');
final _refuse = _key('archive-refuse');
final _card = _key('archive-request');
final _retry = find.widgetWithText(FilledButton, fr.loadErrorRetry);

Finder _heading(String title) => find.text(title.toUpperCase());

/// The requests of `r1`, on a server the test controls.
class _Archives implements ArchiveRepository {
  _Archives(this.server);

  final FakeServer server;
  ArchiveRequest? request;
  int _ids = 0;

  /// What was sent: the name of the call, then its key or its request.
  final List<(String, String)> sent = [];

  /// Thrown before the call counts, or once it has.
  Object? before;
  Object? after;
  Object? unread;
  Completer<void>? hold;

  void waiting({required bool mine, String by = 'Lina'}) => request = (
    id: 'q${_ids++}',
    state: ArchiveState.waiting,
    askedBy: by,
    mine: mine,
    agreedBy: null,
    agreedByMe: false,
  );

  void end(ArchiveState state, {bool byMe = false}) {
    final (:id, state: _, :askedBy, :mine, agreedBy: _, agreedByMe: _) =
        request!;
    request = (
      id: id,
      state: state,
      askedBy: askedBy,
      mine: mine,
      agreedBy: state == ArchiveState.agreed ? 'Phil' : null,
      agreedByMe: byMe && state == ArchiveState.agreed,
    );
    if (state == ArchiveState.agreed) server.archive('r1', _day);
  }

  Future<void> _write(String call, String id, void Function() act) async {
    sent.add((call, id));
    await hold?.future;
    if (before case final failure?) throw failure;
    act();
    if (after case final failure?) throw failure;
  }

  @override
  Future<ArchiveRequest?> latest(String roomId) async =>
      unread == null ? request : throw unread!;

  @override
  Future<void> ask(
    String roomId,
    String membershipId, {
    required String requestKey,
  }) => _write('ask', requestKey, () => waiting(mine: true, by: 'Phil'));

  void _open(String id) {
    if (request?.id != id || request?.state != ArchiveState.waiting) {
      throw const ArchiveRefused(ArchiveRefusal.requestOver);
    }
  }

  @override
  Future<void> answer(String requestId, {required bool accept}) =>
      _write(accept ? 'accept' : 'refuse', requestId, () {
        _open(requestId);
        end(accept ? ArchiveState.agreed : ArchiveState.refused, byMe: true);
      });

  @override
  Future<void> cancel(String requestId) => _write('cancel', requestId, () {
    _open(requestId);
    end(ArchiveState.cancelled);
  });

  @override
  Future<void> archiveAlone(String roomId, String membershipId) =>
      _write('alone', membershipId, () {
        if (server.all['r1']!.members.length > 1) {
          throw const ArchiveRefused(ArchiveRefusal.membersRemain);
        }
        server.archive('r1', _day);
      });
}

class _Sessions implements SessionsRepository {
  Object? found;
  List<CatchUp> gaps = [];
  Object? gapsUnread;

  @override
  Future<String?> confirmation({
    required String roomId,
    required String key,
  }) async {
    if (found case final Exception failure) throw failure;
    return found as String?;
  }

  @override
  Future<List<CatchUp>> catchUps(String memberId) async =>
      gapsUnread == null ? gaps : throw gapsUnread!;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Notices implements NotificationsRepository {
  _Notices(this.rows);

  final List<RoomNotification> rows;

  @override
  Future<List<RoomNotification>> list() async => rows;

  @override
  Future<void> markRead(Set<String> ids) async {}
}

CatchUp _gap(String work, List<int> episodes, {String room = 'r1'}) => CatchUp(
  memberId: 'me',
  roomId: room,
  titleId: work,
  cycleId: 'c-$work',
  episodeIds: {for (final one in episodes) one: '$work$one'},
);

/// The room `r1`, and everything the test can change about it.
class _World {
  _World({MemberRole role = MemberRole.creator, int others = 2}) {
    server.addRoom('r1', 'Les Corbeaux', role: role, others: others);
  }

  final server = FakeServer();
  late final archives = _Archives(server);
  final sessions = _Sessions();
  final store = MemoryPendingSessionStore();
  final playlists = FakePlaylists(
    names: const {
      'w1': WorkTitles(title: 'Haikyu!!'),
      'w2': WorkTitles(title: 'Spy × Family'),
    },
  );
  List<RoomNotification> notices = [];

  PendingSession evening(String key) => PendingSession(
    roomId: 'r1',
    roomName: 'Les Corbeaux',
    workId: 'w1',
    cycleId: 'c1',
    resumeOrdinal: 10,
    episodeIds: const {'e10'},
    episodeNumbers: const [10],
    film: false,
    attendeeMembershipIds: const {},
    key: key,
  );

  Future<void> open(
    WidgetTester tester, {
    String at = '/rooms/r1',
    AppLanguage language = AppLanguage.fr,
    Size size = const Size(390, 1400),
    double textScale = 1,
  }) => pumpApp(
    tester,
    language: language,
    location: at,
    session: MemorySessionGate('me'),
    size: size,
    textScale: textScale,
    overrides: [
      roomsRepositoryProvider.overrideWithValue(server),
      invitationsRepositoryProvider.overrideWithValue(server),
      joinRequestsRepositoryProvider.overrideWithValue(server),
      playlistRepositoryProvider.overrideWithValue(playlists),
      workRepositoryProvider.overrideWithValue(playlists),
      historyRepositoryProvider.overrideWithValue(FakeHistory()),
      archiveRepositoryProvider.overrideWithValue(archives),
      sessionsRepositoryProvider.overrideWithValue(sessions),
      notificationsRepositoryProvider.overrideWithValue(_Notices(notices)),
      pendingSessionStoreProvider.overrideWithValue(store),
      playlistShownProvider.overrideWithValue(true),
      roomTitlesAvailableProvider.overrideWithValue(false),
    ],
  );
}

const _members = '/rooms/r1/members';

Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(Scaffold).first));

bool _focused(WidgetTester tester, Finder finder) => Focus.of(
  tester.element(
    find.descendant(of: finder, matching: find.byType(Text)).first,
  ),
).hasFocus;

void main() {
  setUpAll(loadTiedFonts);

  group('asking', () {
    testWidgets('says that it is final, sends once, and the room shows it', (
      tester,
    ) async {
      final world = _World();
      await world.open(tester, at: _members);
      await _press(tester, _archive);
      expect(_heading(fr.archiveTitle('Les Corbeaux')), findsOneWidget);
      expect(find.text(fr.archiveNeedsOther), findsOneWidget);
      expect(find.text(fr.archiveReadOnly), findsOneWidget);
      expect(find.text(fr.archiveFinal), findsOneWidget);
      expect(world.archives.sent, isEmpty);
      await _press(tester, _yes);
      expect(world.archives.sent, hasLength(1));
      expect(location(tester), '/rooms/r1');
      expect(_card, findsOneWidget);
      expect(_heading(fr.archiveAsked), findsOneWidget);
      expect(find.text(fr.archiveWhoTwo('Ami 0', 'Ami 1')), findsOneWidget);
      expect(_accept, findsNothing);
    });

    testWidgets('"Pas maintenant" sends nothing and gives the focus back', (
      tester,
    ) async {
      final world = _World();
      await world.open(tester, at: _members);
      await _press(tester, _archive);
      await _press(tester, _no);
      expect(world.archives.sent, isEmpty);
      expect(_focused(tester, _archive), isTrue);
    });

    testWidgets('a member who does not run the room has no such button', (
      tester,
    ) async {
      final world = _World(role: MemberRole.member);
      await world.open(tester, at: _members);
      expect(_archive, findsNothing);
      expect(_key('room-leave'), findsOneWidget);
    });

    testWidgets('while it waits, the button leads to the room', (tester) async {
      final world = _World()..archives.waiting(mine: true, by: 'Phil');
      await world.open(tester, at: _members);
      expect(find.text(fr.archiveAsked), findsOneWidget);
      expect(find.text(fr.archiveRoom), findsNothing);
      await _press(tester, _archive);
      expect(location(tester), '/rooms/r1');
      expect(world.archives.sent, isEmpty);
    });

    for (final (others, line) in [
      (1, fr.archiveWhoOne('Ami 0')),
      (4, fr.archiveWhoMany),
    ]) {
      testWidgets('$others others: who can answer', (tester) async {
        final world = _World(others: others)
          ..archives.waiting(mine: true, by: 'Phil');
        await world.open(tester);
        expect(find.text(line), findsOneWidget);
      });
    }

    testWidgets('nobody can answer: said without a reason, nothing to retry', (
      tester,
    ) async {
      final world = _World()
        ..archives.before = const ArchiveRefused(ArchiveRefusal.nobodyToAnswer);
      await world.open(tester, at: _members);
      await _press(tester, _archive);
      await _press(tester, _yes);
      expect(find.text(fr.archiveNobody), findsOneWidget);
      expect(_retry, findsNothing);
      expect(find.text(fr.archiveRoom), findsOneWidget);
    });

    testWidgets('not sent: said, and sent again with the same key', (
      tester,
    ) async {
      final world = _World()..archives.before = _offline;
      await world.open(tester, at: _members);
      await _press(tester, _archive);
      await _press(tester, _yes);
      expect(find.text(fr.archiveAskFailed), findsOneWidget);
      expect(find.text(fr.errorOffline), findsOneWidget);
      world.archives.before = null;
      await _press(tester, _retry);
      expect(world.archives.sent, hasLength(2));
      expect({for (final (_, key) in world.archives.sent) key}, hasLength(1));
      expect(_card, findsOneWidget);
    });

    testWidgets('sent, and only the answer is lost: no failure is said', (
      tester,
    ) async {
      final world = _World()..archives.after = _offline;
      await world.open(tester, at: _members);
      await _press(tester, _archive);
      await _press(tester, _yes);
      expect(find.text(fr.archiveAskFailed), findsNothing);
      expect(_card, findsOneWidget);
    });

    testWidgets('nobody knows: only the same request can be sent', (
      tester,
    ) async {
      final world = _World();
      await world.open(tester, at: _members);
      await _press(tester, _archive);
      world.archives
        ..after = _offline
        ..unread = _offline;
      await _press(tester, _yes);
      expect(find.text(fr.archiveAskUnknown), findsOneWidget);
      expect(find.text(fr.archiveAskFailed), findsNothing);
      expect(tester.widget<OutlinedButton>(_archive).onPressed, isNull);
      world.archives
        ..after = null
        ..unread = null;
      await _press(tester, _retry);
      expect({for (final (_, key) in world.archives.sent) key}, hasLength(1));
      expect(_card, findsOneWidget);
    });

    testWidgets('leaving waits while it is asked', (tester) async {
      final world = _World()..archives.hold = Completer();
      await world.open(tester, at: _members);
      await _press(tester, _archive);
      await tester.tap(_yes);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        tester.widget<OutlinedButton>(_key('room-leave')).onPressed,
        isNull,
      );
      expect(tester.widget<OutlinedButton>(_archive).onPressed, isNull);
      world.archives.hold!.complete();
      await tester.pumpAndSettle();
    });
  });

  group('cancelling', () {
    testWidgets('the card goes, and the focus with it', (tester) async {
      final world = _World()..archives.waiting(mine: true, by: 'Phil');
      await world.open(tester);
      await _press(tester, _cancel);
      expect(world.archives.sent, [('cancel', 'q0')]);
      expect(_card, findsNothing);
      expect(
        tester.widget<TextButton>(_key('room-members')).focusNode!.hasFocus,
        isTrue,
      );
    });

    testWidgets('not sent, then sent', (tester) async {
      final world = _World()
        ..archives.waiting(mine: true, by: 'Phil')
        ..archives.before = _offline;
      await world.open(tester);
      await _press(tester, _cancel);
      expect(find.text(fr.archiveCancelFailed), findsOneWidget);
      expect(_card, findsOneWidget);
      world.archives.before = null;
      await _press(tester, _retry);
      expect(_card, findsNothing);
      expect(find.text(fr.archiveCancelFailed), findsNothing);
    });

    testWidgets('only the answer is lost: it is cancelled', (tester) async {
      final world = _World()
        ..archives.waiting(mine: true, by: 'Phil')
        ..archives.after = _offline;
      await world.open(tester);
      await _press(tester, _cancel);
      expect(_card, findsNothing);
      expect(_retry, findsNothing);
    });

    testWidgets('nobody knows: to be checked', (tester) async {
      final world = _World()..archives.waiting(mine: true, by: 'Phil');
      await world.open(tester);
      world.archives
        ..after = _offline
        ..unread = _offline;
      await _press(tester, _cancel);
      expect(find.text(fr.archiveCancelUnknown), findsOneWidget);
      expect(_card, findsNothing);
    });

    testWidgets('someone accepted first: the archive opens', (tester) async {
      final world = _World()..archives.waiting(mine: true, by: 'Phil');
      await world.open(tester);
      world.archives.end(ArchiveState.agreed);
      await _press(tester, _cancel);
      expect(find.text(fr.archiveTag), findsOneWidget);
    });
  });

  group('answering', () {
    _World asked() =>
        _World(role: MemberRole.member)..archives.waiting(mine: false);

    testWidgets('neither answer is put first, and the asker is named', (
      tester,
    ) async {
      await asked().open(tester);
      expect(_heading(fr.archiveOffer('Lina')), findsOneWidget);
      expect(_cancel, findsNothing);
      expect(tester.widget(_accept), isA<OutlinedButton>());
      expect(tester.widget(_refuse), isA<OutlinedButton>());
    });

    testWidgets('refusing sends at once, and the room goes on', (tester) async {
      final world = asked();
      await world.open(tester);
      await _press(tester, _refuse);
      expect(world.archives.sent, [('refuse', 'q0')]);
      expect(_card, findsNothing);
      expect(find.text(fr.archiveTag), findsNothing);
    });

    testWidgets('accepting asks first, then the archive opens', (tester) async {
      final world = asked();
      await world.open(tester);
      await _press(tester, _accept);
      expect(world.archives.sent, isEmpty);
      expect(find.text(fr.archiveReadOnly), findsOneWidget);
      expect(find.text(fr.archiveNeedsOther), findsNothing);
      expect(find.text(fr.archiveFinal), findsOneWidget);
      expect(find.textContaining('rattraper'), findsNothing);
      await _press(tester, _yes);
      expect(world.archives.sent, [('accept', 'q0')]);
      expect(find.text(fr.archiveTag), findsOneWidget);
    });

    testWidgets('"Pas maintenant" sends nothing', (tester) async {
      final world = asked();
      await world.open(tester);
      await _press(tester, _accept);
      await _press(tester, _no);
      expect(world.archives.sent, isEmpty);
      expect(_card, findsOneWidget);
      expect(_focused(tester, _accept), isTrue);
    });

    testWidgets('the episodes that leave "À rattraper", of this room only', (
      tester,
    ) async {
      final world = asked()
        ..sessions.gaps = [
          _gap('w1', [6, 7, 8, 9]),
          _gap('w2', [3], room: 'r2'),
        ];
      await world.open(tester);
      await _press(tester, _accept);
      expect(
        find.text(fr.archiveGap(4, fr.episodeNumbersKept([6, 7, 8, 9]))),
        findsOneWidget,
      );
      await _press(tester, _no);
      world.sessions.gaps = [
        _gap('w1', [6, 7, 8, 9]),
        _gap('w2', [3]),
      ];
      await _press(tester, _accept);
      expect(find.text(fr.archiveGaps), findsOneWidget);
      expect(
        find.text(
          'Haikyu!! ${fr.archiveGapEpisodes(4, fr.episodeNumbersKept([6, 7, 8, 9]))}',
        ),
        findsOneWidget,
      );
      expect(find.text('Spy × Family épisode 3'), findsOneWidget);
    });

    testWidgets('they cannot be read: the question does not open', (
      tester,
    ) async {
      final world = asked()..sessions.gapsUnread = _offline;
      await world.open(tester);
      await _press(tester, _accept);
      expect(find.text(fr.archiveFinal), findsNothing);
      expect(find.text(fr.archiveAnswerFailed), findsOneWidget);
      world.sessions.gapsUnread = null;
      await _press(tester, _retry);
      expect(find.text(fr.archiveFinal), findsOneWidget);
    });

    for (final (name, answer) in [('refuse', _refuse), ('accept', _accept)]) {
      Future<void> send(WidgetTester tester) async {
        await _press(tester, answer);
        if (name == 'accept') await _press(tester, _yes);
      }

      testWidgets('$name: not sent, then sent', (tester) async {
        final world = asked()..archives.before = _offline;
        await world.open(tester);
        await send(tester);
        expect(find.text(fr.archiveAnswerFailed), findsOneWidget);
        expect(find.text(fr.archiveTag), findsNothing);
        world.archives.before = null;
        await _press(tester, _retry);
        expect(_card, findsNothing);
        expect(
          find.text(fr.archiveTag),
          name == 'accept' ? findsOneWidget : findsNothing,
        );
      });

      testWidgets('$name: only the reply is lost', (tester) async {
        final world = asked()..archives.after = _offline;
        await world.open(tester);
        await send(tester);
        expect(_card, findsNothing);
        expect(_retry, findsNothing);
        expect(
          find.text(fr.archiveTag),
          name == 'accept' ? findsOneWidget : findsNothing,
        );
      });

      testWidgets('$name: nobody knows, and no archive is announced', (
        tester,
      ) async {
        final world = asked();
        await world.open(tester);
        await _press(tester, answer == _accept ? _accept : _card);
        world.server.failures['room'] = _offline;
        await _press(tester, name == 'accept' ? _yes : _refuse);
        expect(find.text(fr.archiveAnswerUnknown), findsOneWidget);
        expect(find.text(fr.archiveTag), findsNothing);
        expect(_card, findsNothing);
      });

      testWidgets('$name: someone refused first, the room goes on', (
        tester,
      ) async {
        final world = asked();
        await world.open(tester);
        world.archives.end(ArchiveState.cancelled);
        await _press(tester, answer);
        expect(find.text(fr.archiveOver), findsOneWidget);
        expect(find.text(fr.archiveGoesOn), findsOneWidget);
        expect(_card, findsNothing);
      });

      testWidgets('$name: someone accepted first, the archive opens', (
        tester,
      ) async {
        final world = asked();
        await world.open(tester);
        world.archives.end(ArchiveState.agreed);
        await _press(tester, answer);
        expect(find.text(fr.archiveTag), findsOneWidget);
      });
    }

    testWidgets('cancelled while the question is open: nothing is archived', (
      tester,
    ) async {
      final world = asked();
      await world.open(tester);
      await _press(tester, _accept);
      world.archives.end(ArchiveState.cancelled);
      await _press(tester, _yes);
      expect(find.text(fr.archiveOver), findsOneWidget);
      expect(find.text(fr.archiveTag), findsNothing);
    });

    testWidgets('not possible now: said without a reason, refusing stays', (
      tester,
    ) async {
      final world = asked()
        ..archives.before = const ArchiveRefused(ArchiveRefusal.notNow);
      await world.open(tester);
      await _press(tester, _accept);
      await _press(tester, _yes);
      expect(find.text(fr.archiveBlocked), findsOneWidget);
      expect(_retry, findsNothing);
      world.archives.before = null;
      await _press(tester, _refuse);
      expect(_card, findsNothing);
      expect(find.text(fr.archiveBlocked), findsNothing);
    });
  });

  group('alone', () {
    testWidgets('it happens at once, and they keep reading', (tester) async {
      final world = _World(others: 0);
      await world.open(tester, at: _members);
      await _press(tester, _archive);
      expect(find.text(fr.archiveAtOnce), findsOneWidget);
      expect(find.text(fr.archiveNeedsOther), findsNothing);
      await _press(tester, _yes);
      expect(world.archives.sent.single.$1, 'alone');
      expect(find.text(fr.archiveTag), findsOneWidget);
    });

    testWidgets('someone came in: the other question, nothing archived', (
      tester,
    ) async {
      final world = _World(others: 0);
      await world.open(tester, at: _members);
      await _press(tester, _archive);
      world.server.all['r1']!.members.add(
        FakeServer.member('new', 'Inès', MemberRole.member),
      );
      await _press(tester, _yes);
      expect(find.text(fr.archiveTag), findsNothing);
      expect(find.text(fr.archiveNeedsOther), findsOneWidget);
      await _press(tester, _yes);
      expect(
        [for (final (call, _) in world.archives.sent) call],
        ['alone', 'ask'],
      );
    });

    testWidgets('someone came in before it is tried again', (tester) async {
      final world = _World(others: 0)..archives.before = _offline;
      await world.open(tester, at: _members);
      await _press(tester, _archive);
      await _press(tester, _yes);
      expect(find.text(fr.archiveFailed), findsOneWidget);
      world.archives.before = null;
      world.server.all['r1']!.members.add(
        FakeServer.member('new', 'Inès', MemberRole.member),
      );
      await _press(tester, _retry);
      expect(find.text(fr.archiveNeedsOther), findsOneWidget);
    });

    testWidgets('only the reply is lost: the archive opens', (tester) async {
      final world = _World(others: 0)..archives.after = _offline;
      await world.open(tester, at: _members);
      await _press(tester, _archive);
      await _press(tester, _yes);
      expect(find.text(fr.archiveTag), findsOneWidget);
    });

    testWidgets('nobody knows: no archive is announced', (tester) async {
      final world = _World(others: 0);
      await world.open(tester, at: _members);
      await _press(tester, _archive);
      world.server.failures['room'] = _offline;
      await _press(tester, _yes);
      expect(find.text(fr.archiveUnknown), findsOneWidget);
      expect(find.text(fr.archiveTag), findsNothing);
    });
  });

  group('an evening kept on the phone', () {
    testWidgets('is said first; asking does not erase it', (tester) async {
      final world = _World();
      await world.store.write('me', world.evening('k1'));
      await world.open(tester, at: _members);
      await _press(tester, _archive);
      expect(find.text(fr.archiveUnsentBody), findsOneWidget);
      expect(find.text(fr.archiveUnsentDrop), findsOneWidget);
      await _press(tester, _yes);
      expect(find.text(fr.archiveNeedsOther), findsOneWidget);
      await _press(tester, _yes);
      expect(_card, findsOneWidget);
      expect(world.store.read('me'), hasLength(1));
    });

    testWidgets('"Pas maintenant" stops there', (tester) async {
      final world = _World();
      await world.store.write('me', world.evening('k1'));
      await world.open(tester, at: _members);
      await _press(tester, _archive);
      await _press(tester, _key('leave-stay'));
      expect(find.text(fr.archiveNeedsOther), findsNothing);
      expect(world.archives.sent, isEmpty);
      expect(world.store.read('me'), hasLength(1));
    });

    testWidgets('it had arrived, and was deleted since: nothing is asked', (
      tester,
    ) async {
      final world = _World()
        ..sessions.found = const SessionRefused(SessionRefusal.deleted);
      await world.store.write('me', world.evening('k1'));
      await world.open(tester, at: _members);
      await _press(tester, _archive);
      expect(find.text(fr.archiveNeedsOther), findsOneWidget);
      expect(world.store.read('me'), isEmpty);
    });

    testWidgets('it had arrived: nothing is asked about it', (tester) async {
      final world = _World()..sessions.found = 's1';
      await world.store.write('me', world.evening('k1'));
      await world.open(tester, at: _members);
      await _press(tester, _archive);
      expect(find.text(fr.archiveNeedsOther), findsOneWidget);
      expect(world.store.read('me'), isEmpty);
    });

    testWidgets('nobody knows: no question, nothing lost', (tester) async {
      final world = _World()..sessions.found = _offline;
      await world.store.write('me', world.evening('k1'));
      await world.open(tester, at: _members);
      await _press(tester, _archive);
      expect(find.text(fr.archiveNeedsOther), findsNothing);
      expect(find.text(fr.archiveAskFailed), findsOneWidget);
      expect(world.store.read('me'), hasLength(1));
    });

    testWidgets('accepting without it: it goes only once archived', (
      tester,
    ) async {
      final world = _World(role: MemberRole.member)
        ..archives.waiting(mine: false)
        ..archives.before = _offline;
      await world.store.write('me', world.evening('k1'));
      await world.open(tester);
      await _press(tester, _accept);
      await _press(tester, _yes);
      await _press(tester, _yes);
      expect(find.text(fr.archiveAnswerFailed), findsOneWidget);
      expect(world.store.read('me'), hasLength(1));
      world.archives.before = null;
      await _press(tester, _retry);
      expect(find.text(fr.archiveTag), findsOneWidget);
      expect(world.store.read('me'), isEmpty);
    });

    for (final alone in [true, false]) {
      testWidgets('kept while the question is open '
          '(${alone ? 'alone' : 'accepting'}): said before anything is '
          'archived', (tester) async {
        final world = alone
            ? _World(others: 0)
            : (_World(role: MemberRole.member)..archives.waiting(mine: false));
        await world.open(tester, at: alone ? _members : '/rooms/r1');
        await _press(tester, alone ? _archive : _accept);
        expect(find.text(fr.archiveFinal), findsOneWidget);
        await _container(tester)
            .read(pendingSessionsProvider.notifier)
            .keep(world.evening('k2'));
        await _press(tester, _yes);
        expect(world.archives.sent, isEmpty);
        expect(find.text(fr.archiveUnsentBody), findsOneWidget);
        await _press(tester, _yes);
        expect(world.archives.sent, isEmpty, reason: 'asked again');
        await _press(tester, _yes);
        expect(world.archives.sent, hasLength(1));
      });
    }
  });

  group('what cannot be read', () {
    testWidgets('the request: the room stays as it is, without the card', (
      tester,
    ) async {
      final world = _World(role: MemberRole.member)
        ..archives.waiting(mine: false)
        ..archives.unread = const DataFailure(FailureKind.notFound);
      await world.open(tester);
      expect(_card, findsNothing);
      expect(_retry, findsNothing);
      expect(_key('room-members'), findsOneWidget);
    });

    testWidgets('read again when the app comes back', (tester) async {
      final world = _World(role: MemberRole.member);
      await world.open(tester);
      expect(_card, findsNothing);
      world.archives.waiting(mine: false);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(_card, findsOneWidget);
    });
  });

  group('the notifications', () {
    RoomNotification notice(NotificationKind kind) => (
      id: kind.name,
      kind: kind,
      roomName: 'Les Corbeaux',
      roomId: 'r1',
      at: _day,
      read: false,
    );

    testWidgets('each kind has its own words, and none names who refused', (
      tester,
    ) async {
      final world = _World()
        ..notices = [for (final kind in NotificationKind.values) notice(kind)];
      await world.open(tester, at: '/notifications');
      final lines = {
        for (final kind in NotificationKind.values)
          tester
              .widgetList<Text>(
                find.descendant(
                  of: _key('notification-${kind.name}'),
                  matching: find.byType(Text),
                ),
              )
              .last
              .data,
      };
      expect(lines, hasLength(NotificationKind.values.length));
      expect(lines, contains(fr.notificationsArchiveAsked));
      expect(lines, contains(fr.notificationsArchived));
      expect(lines, contains(fr.notificationsArchiveRefused));
    });

    for (final (name, change, sees)
        in <(String, void Function(_World), Finder)>[
          ('it waits', (_) {}, _card),
          (
            'it is over',
            (world) => world.archives.end(ArchiveState.refused),
            _key('room-members'),
          ),
          (
            'the room is archived',
            (world) => world.archives.end(ArchiveState.agreed),
            find.text(fr.archiveTag),
          ),
          (
            'they have left',
            (world) => world.server.depart(
              'r1',
              world.server.all['r1']!.members.first.membershipId,
            ),
            _heading(fr.noAccessTitle),
          ),
        ]) {
      testWidgets('a request opened late, $name', (tester) async {
        final world = _World(role: MemberRole.member)
          ..archives.waiting(mine: false)
          ..notices = [notice(NotificationKind.archiveRequested)];
        change(world);
        await world.open(tester, at: '/notifications');
        await _press(tester, _key('notification-archiveRequested'));
        expect(tester.takeException(), isNull);
        expect(sees, findsOneWidget);
      });
    }
  });

  group('a screen reader', () {
    int times(WidgetTester tester, String words) =>
        tester.takeAnnouncements().where((one) => one.message == words).length;

    testWidgets(
      'hears once that it is asked, and the card does not repeat it',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final world = _World();
        await world.open(tester, at: _members);
        await _press(tester, _archive);
        await _press(tester, _yes);
        expect(times(tester, fr.archiveAsked), 1);
        expect(
          tester
              .getSemantics(_heading(fr.archiveAsked))
              .flagsCollection
              .isLiveRegion,
          isFalse,
        );
        semantics.dispose();
      },
    );

    testWidgets('hears once that the room is archived, from its members', (
      tester,
    ) async {
      final world = _World(others: 0);
      await world.open(tester);
      await _press(tester, _key('room-members'));
      expect(location(tester), _members);
      await _press(tester, _archive);
      await _press(tester, _yes);
      expect(times(tester, fr.archivedReadOnly('28 déc. 2026')), 1);
    });

    testWidgets('hears what the two answers are about, and nothing sent while '
        'it is only read', (tester) async {
      final semantics = tester.ensureSemantics();
      final world = _World(role: MemberRole.member)
        ..archives.waiting(mine: false);
      await world.open(tester);
      expect(find.bySemanticsLabel(fr.archiveAcceptSpoken), findsOneWidget);
      expect(find.bySemanticsLabel(fr.archiveRefuseSpoken), findsOneWidget);
      world.server.holds['room'] = Completer();
      await tester.tap(_accept);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text(fr.requestAnswering), findsNothing);
      expect(find.text(fr.loadingLabel), findsOneWidget);
      world.server.holds.remove('room')!.complete();
      await tester.pumpAndSettle();
      semantics.dispose();
    });
  });

  testWidgets('the request stays when it cannot be read again, and the focus '
      'goes on when someone else ends it', (tester) async {
    final world = _World(role: MemberRole.member)
      ..archives.waiting(mine: false);
    await world.open(tester);
    final again = _container(tester).read(readRoomAgainProvider);
    world.archives.unread = _offline;
    again('r1');
    await tester.pumpAndSettle();
    expect(_card, findsOneWidget);
    await _press(tester, _accept);
    expect(find.text(fr.archiveAnswerFailed), findsOneWidget);
    world.archives.unread = null;
    await _press(tester, _retry);
    await _press(tester, _no);
    expect(_focused(tester, _accept), isTrue);
    world.archives.end(ArchiveState.cancelled);
    again('r1');
    await tester.pumpAndSettle();
    expect(_card, findsNothing);
    expect(
      tester.widget<TextButton>(_key('room-members')).focusNode!.hasFocus,
      isTrue,
    );
  });

  testWidgets('alone, a room that cannot be read is no request', (
    tester,
  ) async {
    final world = _World(others: 0);
    await world.open(tester, at: _members);
    world.server.failures['room'] = _offline;
    await _press(tester, _archive);
    expect(find.text(fr.archiveFailed), findsOneWidget);
    expect(find.text(fr.archiveAskFailed), findsNothing);
  });

  for (final (language, size, scale) in [
    (AppLanguage.fr, const Size(320, 2600), 1.3),
    (AppLanguage.fr, const Size(390, 1400), 1.0),
    (AppLanguage.en, const Size(320, 2600), 2.0),
    (AppLanguage.fr, const Size(320, 2600), 2.0),
    (AppLanguage.fr, const Size(1280, 1000), 1.0),
  ]) {
    testWidgets('readable and touchable: ${language.name} ${size.width} '
        'at $scale', (tester) async {
      final semantics = tester.ensureSemantics();
      Future<void> check(String what) async {
        expect(tester.takeException(), isNull, reason: what);
        expect(touchProblems(tester), isEmpty, reason: what);
        expect(await readingProblems(tester), isEmpty, reason: what);
      }

      for (final mine in [true, false]) {
        final world =
            _World(role: mine ? MemberRole.creator : MemberRole.member)
              ..archives.waiting(mine: mine)
              ..sessions.gaps = [
                _gap('w1', [6, 7, 8, 9]),
                _gap('w2', [3]),
              ];
        await world.open(
          tester,
          language: language,
          size: size,
          textScale: scale,
        );
        await check('the card, mine: $mine');
        if (!mine) {
          await _press(tester, _accept);
          await check('the question');
        }
        await tester.pumpWidget(const SizedBox());
      }
      final world = _World();
      await world.open(
        tester,
        at: _members,
        language: language,
        size: size,
        textScale: scale,
      );
      await check('the members');
      await _press(tester, _archive);
      await check('asking');
      await _press(tester, _no);
      world.archives.before = _offline;
      await _press(tester, _archive);
      await _press(tester, _yes);
      await check('not sent');
      await tester.pumpWidget(const SizedBox());
      final alone = _World(others: 0);
      await alone.store.write('me', alone.evening('k'));
      await alone.open(
        tester,
        at: _members,
        language: language,
        size: size,
        textScale: scale,
      );
      await _press(tester, _archive);
      await check('the evening');
      await _press(tester, _yes);
      await check('alone');
      semantics.dispose();
    });
  }
}
