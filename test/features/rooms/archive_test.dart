import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:tied/app/system_back.dart';
import 'package:tied/data/archive_repository.dart';
import 'package:tied/data/history_repository.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/playlist_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/data/sessions_repository.dart';
import 'package:tied/data/work_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/rooms/room_provider.dart';
import 'package:tied/features/sessions/pending_session_store.dart';
import 'package:tied/features/sessions/pending_sessions.dart';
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
const _agreed = (
  id: 'q1',
  state: ArchiveState.agreed,
  askedBy: 'Phil',
  mine: false,
  agreedBy: 'Lina',
  agreedByMe: false,
);

Finder _tab(String name) => find.byKey(ValueKey('archive-$name'));
final _erase = find.byKey(const ValueKey('archive-erase'));
final _leave = find.byKey(const ValueKey('room-leave'));
final _sure = find.byKey(const ValueKey('leave-other'));
final _again = find.byKey(const ValueKey('archive-ask-again'));

/// Headings are drawn in capitals.
Finder _heading(String title) => find.text(title.toUpperCase());

class _Archives implements ArchiveRepository {
  _Archives(this.request);

  ArchiveRequest? request;
  Object? failure;

  @override
  Future<ArchiveRequest?> latest(String roomId) async =>
      failure == null ? request : throw failure!;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// What the server says of the evening kept on the phone.
class _Sessions implements SessionsRepository {
  _Sessions(this.found);

  /// A session, null for none, or an error.
  Object? found;
  Completer<void>? hold;
  int asked = 0;

  @override
  Future<String?> confirmation({
    required String roomId,
    required String key,
  }) async {
    asked++;
    await hold?.future;
    if (found case final Exception failure) throw failure;
    return found as String?;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

FakeServer _server({
  MemberRole role = MemberRole.member,
  int others = 2,
  DateTime? at,
}) => FakeServer()
  ..addRoom(
    'r1',
    'Les Corbeaux',
    role: role,
    others: others,
    archivedAt: at ?? _day,
  );

Future<MemoryPendingSessionStore> _evening(FakeServer server) async {
  final store = MemoryPendingSessionStore();
  await store.write(
    'me',
    PendingSession(
      roomId: 'r1',
      roomName: 'Les Corbeaux',
      workId: 'w1',
      cycleId: 'c1',
      resumeOrdinal: 10,
      episodeIds: const {'e10', 'e11', 'e12'},
      episodeNumbers: const [10, 11, 12],
      film: false,
      attendeeMembershipIds: {
        server.all['r1']!.members
            .firstWhere((one) => one.id == 'other0')
            .membershipId,
      },
      key: 'k1',
    ),
  );
  return store;
}

Future<void> _open(
  WidgetTester tester,
  FakeServer server, {
  String location = '/rooms/r1',
  AppLanguage language = AppLanguage.fr,
  Size size = const Size(390, 1200),
  double textScale = 1,
  FakePlaylists? playlists,
  FakeHistory? history,
  _Archives? archives,
  PendingSessionStore? pending,
  _Sessions? sessions,
  bool settle = true,
}) {
  final lists = playlists ?? FakePlaylists();
  return pumpApp(
    tester,
    language: language,
    location: location,
    session: MemorySessionGate(server.viewer),
    size: size,
    textScale: textScale,
    settle: settle,
    overrides: [
      roomsRepositoryProvider.overrideWithValue(server),
      invitationsRepositoryProvider.overrideWithValue(server),
      joinRequestsRepositoryProvider.overrideWithValue(server),
      playlistRepositoryProvider.overrideWithValue(lists),
      workRepositoryProvider.overrideWithValue(lists),
      historyRepositoryProvider.overrideWithValue(history ?? FakeHistory()),
      archiveRepositoryProvider.overrideWithValue(
        archives ?? _Archives(_agreed),
      ),
      playlistShownProvider.overrideWithValue(true),
      roomTitlesAvailableProvider.overrideWithValue(false),
      if (pending != null)
        pendingSessionStoreProvider.overrideWithValue(pending),
      sessionsRepositoryProvider.overrideWithValue(sessions ?? _Sessions(null)),
    ],
  );
}

Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// The words of every control that can be pressed in the page itself.
Set<String> _controls(WidgetTester tester) => {
  for (final button
      in find
          .descendant(
            of: find.byType(SingleChildScrollView),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is ButtonStyleButton || w is ChoiceChip || w is IconButton,
            ),
          )
          .evaluate())
    for (final text
        in find
            .descendant(
              of: find.byWidget(button.widget),
              matching: find.byType(Text),
            )
            .evaluate())
      (text.widget as Text).data!,
};

final _back = find.byType(BackCloses);

Future<void> _readAgain(WidgetTester tester) async {
  ProviderScope.containerOf(tester.element(find.byType(Scaffold).first))
      .read(readRoomAgainProvider)('r1');
  await tester.pumpAndSettle();
}

bool _focusOn(WidgetTester tester, String label) =>
    Focus.of(tester.element(find.text(label))).hasFocus;

void main() {
  setUpAll(loadTiedFonts);

  testWidgets('says when it was archived, and by whom', (tester) async {
    // A little narrower than a phone: letters are wider on some devices.
    await _open(tester, _server(), size: const Size(384, 1200));
    expect(
      find.text(fr.archivedReadOnly('28 déc. 2026')),
      findsOneWidget,
      reason: 'the date, in full',
    );
    expect(
      tester.getSize(find.text(fr.archivedReadOnly('28 déc. 2026'))).height,
      lessThan(30),
      reason: 'one line on a phone',
    );
    expect(find.text(fr.archivedBy('Phil', 'Lina')), findsOneWidget);
    expect(find.text(fr.archiveTag), findsOneWidget);
  });

  testWidgets('names nobody when the request was not read', (tester) async {
    await _open(
      tester,
      _server(others: 0),
      archives: _Archives(null)..failure = _offline,
    );
    expect(find.text(fr.archivedReadOnly('28 déc. 2026')), findsOneWidget);
    expect(find.text(fr.archivedByYou), findsNothing);
  });

  testWidgets('no request read as accepted, and others in it: names nobody', (
    tester,
  ) async {
    await _open(tester, _server(), archives: _Archives(null));
    expect(find.text(fr.archivedReadOnly('28 déc. 2026')), findsOneWidget);
    expect(find.text(fr.archivedByYou), findsNothing);
  });

  testWidgets('an old refusal names nobody; someone alone archived it', (
    tester,
  ) async {
    const refused = (
      id: 'q1',
      state: ArchiveState.refused,
      askedBy: 'Phil',
      mine: true,
      agreedBy: null,
      agreedByMe: false,
    );
    await _open(tester, _server(others: 0), archives: _Archives(refused));
    expect(find.text(fr.archivedByYou), findsOneWidget);
    expect(find.textContaining('Demandé'), findsNothing);
  });

  testWidgets('the day is the one of the phone, around midnight', (
    tester,
  ) async {
    for (final at in [
      DateTime.utc(2026, 12, 28, 0, 5),
      DateTime.utc(2026, 12, 28, 23, 55),
    ]) {
      await _open(tester, _server(at: at));
      expect(
        find.text(fr.archivedReadOnly('${at.toLocal().day} déc. 2026')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  for (final role in MemberRole.values) {
    testWidgets('$role: nothing to change in any tab', (tester) async {
      final playlists = FakePlaylists()
        ..add('r1', 'b', mine: true, canStop: true)
        ..play('r1', 'a', resume: 10);
      // One that could be corrected if the room were open.
      final session = PastSession(
        id: 's1',
        workId: 'a',
        cycleId: 'a1',
        cycleNumber: 1,
        confirmedAt: DateTime.utc(2026, 12, 19, 12),
        episodes: const [6, 7, 8, 9],
        attended: true,
        others: const ['Noah'],
        revision: 3,
        correctedBy: 'Noah',
        correctedAt: DateTime.utc(2026, 12, 20, 12),
        canCorrect: true,
      );
      await _open(
        tester,
        _server(role: role),
        playlists: playlists,
        history: FakeHistory([session]),
      );
      for (final tab in ['playlist', 'sessions', 'members']) {
        await _press(tester, _tab(tab));
        expect(_controls(tester), {
          fr.shellBackLink(fr.shellRooms),
          fr.archivePlaylist,
          fr.archiveSessions,
          fr.membersTitle,
          if (tab == 'sessions') fr.historySeeCorrections(2),
          if (tab == 'members') fr.leaveRoom,
        }, reason: tab);
        expect(find.byType(ReorderableListView), findsNothing);
        expect(find.byType(PopupMenuButton), findsNothing);
      }
      expect(playlists.calls.toSet(), {
        'playlist',
        'current',
        'freezeState',
        'titles',
      });
    });
  }

  testWidgets('the playlist says where the room stopped', (tester) async {
    final playlists =
        FakePlaylists(
            names: const {
              'a': WorkTitles(title: 'Haikyu!!'),
              'b': WorkTitles(title: 'Spy × Family'),
              'c': WorkTitles(title: 'Frieren'),
            },
          )
          ..play('r1', 'a', resume: 10)
          ..add('r1', 'b', state: TitleState.finished)
          ..add('r1', 'c');
    await _open(tester, _server(), playlists: playlists);
    expect(find.text('Haikyu!!'), findsOneWidget);
    expect(find.text(fr.archiveStopped(9)), findsOneWidget);
    expect(find.text(fr.historyFinished), findsOneWidget);
    expect(find.text(fr.archiveNever), findsOneWidget);
    expect(find.textContaining('Reprise'), findsNothing);
  });

  testWidgets('a title whose sessions were not read is not said unwatched', (
    tester,
  ) async {
    await _open(
      tester,
      _server(),
      playlists: FakePlaylists()..add('r1', 'c'),
      history: FakeHistory()..failures['first'] = _offline,
    );
    expect(find.text(fr.archiveNever), findsNothing);
  });

  testWidgets('older sessions are left to read: a title is not said '
      'unwatched', (tester) async {
    await _open(
      tester,
      _server(),
      playlists: FakePlaylists()..add('r1', 'c'),
      history: FakeHistory([
        for (var i = 0; i <= HistoryRepository.pageSize; i++) past('s$i'),
      ]),
    );
    expect(find.text('Film c'), findsOneWidget);
    expect(find.text(fr.archiveNever), findsNothing);
  });

  testWidgets('an empty playlist says so, with no button', (tester) async {
    await _open(tester, _server());
    expect(find.text(fr.playlistEmpty), findsOneWidget);
  });

  testWidgets('the address of the members opens them, and nobody runs it', (
    tester,
  ) async {
    await _open(tester, _server(), location: '/rooms/r1/members');
    expect(tester.widget<ChoiceChip>(_tab('members')).selected, isTrue);
    expect(find.text(fr.memberCreated), findsNothing);
    expect(find.textContaining('Membre depuis'), findsNWidgets(3));
  });

  testWidgets('the past: every viewing under its title, nothing to correct', (
    tester,
  ) async {
    final playlists = FakePlaylists()..play('r1', 'a', resume: 10);
    final history = FakeHistory([
      past('s2', cycle: 'a1', episodes: const [6, 7, 8, 9]),
      past('s1', cycle: 'b1', episodes: const [1]),
    ])..resumes['b1'] = null;
    await _open(
      tester,
      _server(),
      location: '/rooms/r1/history',
      playlists: playlists,
      history: history,
    );
    expect(tester.widget<ChoiceChip>(_tab('sessions')).selected, isTrue);
    expect(find.byKey(const ValueKey('history-session-s2')), findsOneWidget);
    expect(_heading('Titre a'), findsOneWidget);
    expect(_heading('Titre b'), findsOneWidget);
    expect(find.byKey(const ValueKey('history-correct-s2')), findsNothing);
  });

  testWidgets('nothing watched: the sentence, without a button', (
    tester,
  ) async {
    await _open(
      tester,
      _server(),
      location: '/rooms/r1/history',
      playlists: FakePlaylists()..play('r1', 'a'),
    );
    expect(find.text(fr.historyNone), findsOneWidget);
    expect(find.text(fr.sessionConfirm), findsNothing);
  });

  testWidgets('archived under the eyes of the reader: it takes the place of '
      'the room', (tester) async {
    final server = FakeServer()
      ..addRoom('r1', 'Les Corbeaux', role: MemberRole.member, others: 2);
    await _open(tester, server);
    expect(find.text(fr.archiveTag), findsNothing);
    server.archive('r1', _day);
    await _readAgain(tester);
    expect(find.text(fr.archiveTag), findsOneWidget);
  });

  testWidgets('a screen reader is told once when it happens, never when an '
      'archive is opened', (tester) async {
    int told() => tester
        .takeAnnouncements()
        .where((one) => one.message == fr.archivedReadOnly('28 déc. 2026'))
        .length;
    final server = FakeServer()
      ..addRoom('r1', 'Les Corbeaux', role: MemberRole.member, others: 2);
    await _open(tester, server);
    expect(told(), 0);
    server.archive('r1', _day);
    await _readAgain(tester);
    expect(told(), 1);
    await _readAgain(tester);
    expect(told(), 0);
    await tester.pumpWidget(const SizedBox());
    await _open(tester, server);
    expect(told(), 0);
  });

  testWidgets('a change of the playlist is refused: the archive takes the '
      'place of the room', (tester) async {
    final server = FakeServer()
      ..addRoom('r1', 'Les Corbeaux', role: MemberRole.member, others: 2);
    final playlists = FakePlaylists()..add('r1', 'b', mine: true);
    await _open(tester, server, playlists: playlists);
    server.archive('r1', _day);
    playlists.failures['withdraw'] = const PlaylistRefused(
      PlaylistRefusal.unavailable,
    );
    await _press(tester, find.byKey(const ValueKey('playlist-options-b')));
    await _press(tester, find.byKey(const ValueKey('playlist-withdraw')));
    expect(find.text(fr.archiveTag), findsOneWidget);
  });

  for (final location in ['/rooms/r1', '/rooms/r1/members']) {
    testWidgets('$location: an invitation link was open when it happened: '
        'the first way back leaves the page', (tester) async {
      final server = FakeServer()
        ..addRoom('r1', 'Les Corbeaux', role: MemberRole.creator, others: 2);
      await _open(tester, server, location: location);
      await _press(tester, find.byKey(const ValueKey('link-create')));
      expect(find.byKey(const ValueKey('link-copy')), findsOneWidget);
      expect(tester.widget<BackCloses>(_back).onBack, isNotNull);
      server.archive('r1', _day);
      await _readAgain(tester);
      expect(find.text(fr.archiveTag), findsOneWidget);
      expect(tester.widget<BackCloses>(_back).onBack, isNull);
    });
  }

  testWidgets('someone who is not in it gets the page of a room they cannot '
      'open', (tester) async {
    final server = _server();
    final me = server.all['r1']!.members.first.membershipId;
    server.depart('r1', me);
    await _open(tester, server);
    expect(find.text(fr.archiveTag), findsNothing);
    expect(find.textContaining('Les Corbeaux'), findsNothing);
  });

  group('the evening kept on the phone', () {
    testWidgets('absent from the server: not saved, until it is erased', (
      tester,
    ) async {
      final server = _server();
      final store = await _evening(server);
      await _open(tester, server, pending: store, sessions: _Sessions(null));
      expect(_heading(fr.sessionLost), findsOneWidget);
      expect(find.text('Épisodes 10 à 12 · Ami 0'), findsOneWidget);
      expect(store.read('me'), hasLength(1), reason: 'still kept');
      await _press(tester, _erase);
      expect(_heading(fr.sessionLost), findsNothing);
      expect(store.read('me'), isEmpty);
      expect(_focusOn(tester, fr.archivePlaylist), isTrue);
    });

    testWidgets('it had arrived: forgotten, nothing called lost', (
      tester,
    ) async {
      final server = _server();
      final store = await _evening(server);
      await _open(tester, server, pending: store, sessions: _Sessions('s1'));
      expect(_heading(fr.sessionLost), findsNothing);
      expect(_heading(fr.pendingTag), findsNothing);
      expect(store.read('me'), isEmpty);
    });

    testWidgets('it had arrived, then someone deleted it: forgotten, nothing '
        'called lost', (tester) async {
      final server = _server();
      final store = await _evening(server);
      await _open(
        tester,
        server,
        pending: store,
        sessions: _Sessions(
          const DataFailure(
            FailureKind.refused,
            PostgrestException(code: '23514', message: 'session_deleted'),
          ),
        ),
      );
      expect(_heading(fr.sessionLost), findsNothing);
      expect(_heading(fr.pendingTag), findsNothing);
      expect(store.read('me'), isEmpty);
    });

    testWidgets('the same, as the repository says it: forgotten', (
      tester,
    ) async {
      final server = _server();
      final store = await _evening(server);
      await _open(
        tester,
        server,
        pending: store,
        sessions: _Sessions(const SessionRefused(SessionRefusal.deleted)),
      );
      expect(_heading(fr.sessionLost), findsNothing);
      expect(store.read('me'), isEmpty);
    });

    for (final (name, failure) in [
      (
        'another refusal',
        const DataFailure(
          FailureKind.refused,
          PostgrestException(code: '23514', message: 'something_else'),
        ),
      ),
      ('the network is cut', _offline),
      ('the session expired', const DataFailure(FailureKind.authExpired)),
      ('the answer cannot be read', const DataFailure(FailureKind.unexpected)),
    ]) {
      testWidgets('$name: never called lost, never erased', (tester) async {
        final server = _server();
        final store = await _evening(server);
        final sessions = _Sessions(failure);
        await _open(tester, server, pending: store, sessions: sessions);
        expect(_heading(fr.sessionLost), findsNothing);
        expect(_heading(fr.pendingTag), findsOneWidget);
        expect(_erase, findsNothing);
        expect(store.read('me'), hasLength(1));
        // Every failure leaves a way out.
        expect(_again, findsOneWidget);
        if (failure.kind != FailureKind.authExpired) {
          sessions.found = null;
          await _press(tester, _again);
          expect(_heading(fr.sessionLost), findsOneWidget);
          expect(_focusOn(tester, fr.pendingErase), isTrue);
        }
      });
    }

    testWidgets('not called lost while the server has not answered', (
      tester,
    ) async {
      final server = _server();
      final hold = Completer<void>();
      await _open(
        tester,
        server,
        pending: await _evening(server),
        sessions: _Sessions(null)..hold = hold,
        // The spinner never settles.
        settle: false,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(_heading(fr.pendingTag), findsOneWidget);
      expect(_heading(fr.sessionLost), findsNothing);
      expect(_erase, findsNothing);
      hold.complete();
      await tester.pumpAndSettle();
      expect(_heading(fr.sessionLost), findsOneWidget);
    });
  });

  group('leaving', () {
    for (final (role, others) in [
      (MemberRole.member, 2),
      (MemberRole.creator, 2),
      (MemberRole.creator, 0),
    ]) {
      testWidgets('${role.name} with $others others: asked once, for good, '
          'with nobody to choose', (tester) async {
        final server = _server(role: role, others: others);
        final me = server.all['r1']!.members.first.membershipId;
        await _open(tester, server, location: '/rooms/r1/members');
        await _press(tester, _leave);
        expect(_heading(fr.leaveTitle('Les Corbeaux')), findsOneWidget);
        expect(find.text(fr.leaveArchiveBody), findsOneWidget);
        expect(find.text(fr.archiveFinal), findsOneWidget);
        expect(find.text(fr.sessionLost), findsNothing);
        expect(server.departures, isEmpty);
        await _press(tester, _sure);
        expect(server.departures, [(me, null)]);
        expect(server.calls, isNot(contains('close')));
        expect(server.calls, isNot(contains('handOver')));
        expect(find.text(fr.leftTitle('Les Corbeaux')), findsOneWidget);
        expect(find.byKey(const ValueKey('archive-card-r1')), findsNothing);
      });
    }

    testWidgets('"Rester" sends nothing and gives the focus back', (
      tester,
    ) async {
      final server = _server();
      await _open(tester, server, location: '/rooms/r1/members');
      await _press(tester, _leave);
      await _press(tester, find.byKey(const ValueKey('leave-main')));
      expect(server.departures, isEmpty);
      expect(_focusOn(tester, fr.leaveRoom), isTrue);
    });

    testWidgets('recalls the evening that was not saved, and it goes only '
        'once they have left', (tester) async {
      final server = _server();
      final store = await _evening(server);
      await _open(
        tester,
        server,
        location: '/rooms/r1/members',
        pending: store,
        sessions: _Sessions(null),
      );
      await _press(tester, _leave);
      expect(find.text(fr.sessionLost), findsOneWidget);
      expect(find.text(fr.pendingSend), findsNothing);
      expect(store.read('me'), hasLength(1));
      await _press(tester, _sure);
      expect(store.read('me'), isEmpty);
    });

    for (final (name, answer) in <(String, Object)>[
      ('it had arrived meanwhile', 's1'),
      (
        'it had arrived, then someone deleted it',
        const DataFailure(
          FailureKind.refused,
          PostgrestException(code: '23514', message: 'session_deleted'),
        ),
      ),
    ]) {
      testWidgets('$name: nothing is recalled', (tester) async {
        final server = _server();
        final sessions = _Sessions(null);
        final store = await _evening(server);
        await _open(
          tester,
          server,
          location: '/rooms/r1/members',
          pending: store,
          sessions: sessions,
        );
        sessions.found = answer;
        await _press(tester, _leave);
        expect(find.text(fr.leaveArchiveBody), findsOneWidget);
        expect(find.text(fr.sessionLost), findsNothing);
        expect(store.read('me'), isEmpty);
      });
    }

    testWidgets('nobody knows about the evening: no question, nothing called '
        'lost', (tester) async {
      final server = _server();
      final store = await _evening(server);
      await _open(
        tester,
        server,
        location: '/rooms/r1/members',
        pending: store,
        sessions: _Sessions(_offline),
      );
      await _press(tester, _leave);
      expect(find.text(fr.leaveArchiveBody), findsNothing);
      expect(_heading(fr.sessionLost), findsNothing);
      expect(find.text(fr.leaveFailedTitle), findsOneWidget);
      expect(server.departures, isEmpty);
      expect(store.read('me'), hasLength(1));
    });

    testWidgets('the answer is lost: they are out only once the server says '
        'so', (tester) async {
      final server = _server()..failures['leave'] = _offline;
      final me = server.all['r1']!.members.first.membershipId;
      await _open(tester, server, location: '/rooms/r1/members');
      await _press(tester, _leave);
      await _press(tester, _sure);
      expect(find.text(fr.leaveFailedTitle), findsOneWidget);
      expect(find.text(fr.leftTitle('Les Corbeaux')), findsNothing);
      // This time it lands, and only its reply is lost.
      server.depart('r1', me);
      await _press(
        tester,
        find.widgetWithText(FilledButton, fr.loadErrorRetry),
      );
      expect(find.text(fr.leftTitle('Les Corbeaux')), findsOneWidget);
    });

    testWidgets('archived while the members page is open: the button then '
        'speaks of the archive', (tester) async {
      final server = FakeServer()
        ..addRoom('r1', 'Les Corbeaux', role: MemberRole.creator, others: 2);
      await _open(tester, server, location: '/rooms/r1/members');
      server.archive('r1', _day);
      await _press(tester, _leave);
      expect(find.text(fr.leaveArchiveBody), findsOneWidget);
      expect(find.text(fr.takeOverTitle), findsNothing);
      await _press(tester, find.byKey(const ValueKey('leave-main')));
      expect(find.text(fr.archiveTag), findsOneWidget);
      expect(_focusOn(tester, fr.leaveRoom), isTrue);
    });

    testWidgets('archived while the members page is open: a departure that '
        'fails is said, and can be tried again', (tester) async {
      final server = FakeServer()
        ..addRoom('r1', 'Les Corbeaux', role: MemberRole.member, others: 2);
      await _open(tester, server, location: '/rooms/r1/members');
      server.archive('r1', _day);
      server.failures['leave'] = _offline;
      await _press(tester, _leave);
      await _press(tester, _sure);
      expect(find.text(fr.archiveTag), findsOneWidget);
      expect(find.text(fr.leaveFailedTitle), findsOneWidget);
      server.failures.clear();
      await _press(
        tester,
        find.widgetWithText(FilledButton, fr.loadErrorRetry),
      );
      expect(find.text(fr.leftTitle('Les Corbeaux')), findsOneWidget);
    });
  });

  group('the Rooms tab', () {
    testWidgets('puts archives last, the newest first', (tester) async {
      final server = FakeServer()
        ..addRoom('old', 'Soirées d’été', archivedAt: DateTime.utc(2026, 10, 3))
        ..addRoom('r1', 'Les Corbeaux', archivedAt: _day)
        ..addRoom('in-use', 'Nous deux', others: 1);
      await _open(tester, server, location: '/rooms');
      double top(Finder finder) => tester.getTopLeft(finder).dy;
      final use = find.byKey(const ValueKey('room-card-in-use'));
      final newest = find.byKey(const ValueKey('archive-card-r1'));
      final oldest = find.byKey(const ValueKey('archive-card-old'));
      expect(top(use), lessThan(top(_heading(fr.archivesTitle))));
      expect(top(_heading(fr.archivesTitle)), lessThan(top(newest)));
      expect(top(newest), lessThan(top(oldest)));
      expect(find.text(fr.archivedOn('28 déc. 2026')), findsOneWidget);
      await _press(tester, newest);
      expect(find.text(fr.archiveTag), findsOneWidget);
    });

    testWidgets('reads nothing more of an archive', (tester) async {
      final server = _server();
      await _open(tester, server, location: '/rooms');
      expect(find.byKey(const ValueKey('archive-card-r1')), findsOneWidget);
      expect(server.calls, isNot(contains('members')));
    });

    testWidgets('no archive, no heading', (tester) async {
      final server = FakeServer()..addRoom('in-use', 'Nous deux', others: 1);
      await _open(tester, server, location: '/rooms');
      expect(_heading(fr.archivesTitle), findsNothing);
    });

    testWidgets('tells of an evening that was not saved, only once known', (
      tester,
    ) async {
      final server = _server();
      final sessions = _Sessions(_offline);
      final store = await _evening(server);
      await _open(
        tester,
        server,
        location: '/rooms',
        pending: store,
        sessions: sessions,
      );
      expect(find.text(fr.sessionLost), findsNothing);
      expect(find.text(fr.pendingTag), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      sessions.found = null;
      await _open(
        tester,
        server,
        location: '/rooms',
        pending: store,
        sessions: sessions,
      );
      expect(find.text(fr.sessionLost), findsOneWidget);
    });
  });

  testWidgets('the tabs answer to the keyboard and say which one is open', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _open(tester, _server());
    for (var i = 0; i < 40; i++) {
      if (_focusOn(tester, fr.archivePlaylist)) break;
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.textContaining('Membre depuis'), findsNWidgets(3));
    expect(_focusOn(tester, fr.membersTitle), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text(fr.historyNone), findsOneWidget);
    expect(_focusOn(tester, fr.archiveSessions), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_focusOn(tester, fr.membersTitle), isTrue);
    expect(
      tester.getSemantics(_tab('members')),
      isSemantics(isSelected: true, isButton: true),
    );
    semantics.dispose();
  });

  for (final language in AppLanguage.values) {
    for (final (size, scale) in [
      (const Size(320, 640), 2.0),
      (const Size(1280, 800), 1.0),
    ]) {
      testWidgets('fits $size at $scale in $language', (tester) async {
        final server = _server();
        final semantics = tester.ensureSemantics();
        for (final location in [
          '/rooms/r1',
          '/rooms/r1/history',
          '/rooms/r1/members',
          '/rooms',
        ]) {
          await _open(
            tester,
            server,
            location: location,
            language: language,
            size: size,
            textScale: scale,
            pending: await _evening(server),
            playlists: FakePlaylists()..play('r1', 'a', resume: 10),
            history: FakeHistory([
              past('s1', episodes: const [6, 7, 8, 9]),
            ]),
          );
          expect(tester.takeException(), isNull);
          expect(touchProblems(tester), isEmpty, reason: location);
          expect(await readingProblems(tester), isEmpty, reason: location);
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          if (location.endsWith('members')) {
            await _press(tester, _leave);
            expect(tester.takeException(), isNull);
            expect(touchProblems(tester), isEmpty, reason: 'the question');
            expect(await readingProblems(tester), isEmpty);
          }
          await tester.pumpWidget(const SizedBox());
        }
        semantics.dispose();
      });
    }
  }
}
