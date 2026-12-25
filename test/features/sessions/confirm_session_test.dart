import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/screens/not_found_screen.dart';
import 'package:tied/data/catalog_repository.dart' show TitleKind;
import 'package:tied/data/data_errors.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tied/app/tied_app.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/features/sessions/confirm_session_button.dart';
import 'package:tied/l10n/app_localizations.dart';
import 'package:tied/data/sessions_repository.dart';
import 'package:tied/data/work_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/sessions/session_provider.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/l10n.dart';
import '../rooms/support.dart';

final fr = l10nOf(AppLanguage.fr);

/// A work, its episodes and the sessions of a room, as the server of #46
/// answers them.
class FakeSessions implements SessionsRepository, WorkRepository {
  FakeSessions({
    this.seasons = const [12],
    this.film = false,
    this.resume = 6,
    this.cycle = 'cycle-1',
  });

  /// Episodes per season; the ordinals run on across seasons.
  final List<int> seasons;
  final bool film;
  int? resume;
  String? cycle;
  Set<String> last = {};
  CycleProgress progress = const CycleProgress();

  /// Thrown, one per call, before an answer is given.
  final List<Object> failures = [];
  final List<
    ({Set<int> ordinals, Set<String> attendees, int resume, String key})
  >
  sent = [];
  final List<String> calls = [];

  List<WorkEpisode> get all {
    if (film) return const [WorkEpisode(id: 'ep-1', ordinal: 1)];
    var ordinal = 0;
    return [
      for (final (i, count) in seasons.indexed)
        for (var n = 1; n <= count; n++)
          WorkEpisode(
            id: 'ep-${++ordinal}',
            ordinal: ordinal,
            seasonNumber: i + 1,
            number: n,
          ),
    ];
  }

  TitleInProgress get title => (
    workId: 'w1',
    cycleId: cycle,
    resumeOrdinal: resume,
    state: resume == null ? TitleProgress.finished : TitleProgress.watching,
  );

  @override
  Future<Work> work(String workId) async => Work(
    id: workId,
    kind: film ? TitleKind.film : TitleKind.series,
    titles: const WorkTitles(title: 'Frieren'),
  );

  @override
  Future<List<WorkEpisode>> episodes(String workId) async {
    calls.add('episodes');
    return all;
  }

  @override
  Future<Set<String>> lastAttendees(String roomId) async => last;

  @override
  Future<CycleProgress> cycleProgress(String? cycleId) async => progress;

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
    calls.add('confirm');
    final ordinals = {
      for (final e in all)
        if (episodeIds.contains(e.id)) e.ordinal,
    };
    sent.add((
      ordinals: ordinals,
      attendees: attendeeMembershipIds,
      resume: resumeOrdinal,
      key: key,
    ));
    if (failures.isNotEmpty) throw failures.removeAt(0);
    final next = ordinals.reduce((a, b) => a > b ? a : b) + 1;
    resume = next > all.length ? null : next;
    return ConfirmedSession(
      id: 's1',
      cycleId: cycle ?? 'cycle-1',
      confirmedAt: DateTime.utc(2026, 12, 25, 21),
      episodeIds: episodeIds.toList(),
      attendeeNames: const ['Phil'],
      resumeOrdinal: resume,
      alreadyRecorded: false,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// "Les Corbeaux": Phil (the viewer), Ami 0 and Ami 1.
Future<FakeServer> _open(
  WidgetTester tester,
  FakeSessions sessions, {
  bool shown = true,
  void Function(List<String> memberships)? before,
  Size size = const Size(390, 1400),
  AppLanguage language = AppLanguage.fr,
  double textScale = 1,
}) async {
  final server = FakeServer()..addRoom('r1', 'Les Corbeaux', others: 2);
  before?.call(_memberships(server));
  await pumpApp(
    tester,
    language: language,
    location: '/rooms/r1/session',
    session: MemorySessionGate(server.viewer),
    size: size,
    textScale: textScale,
    overrides: [
      roomsRepositoryProvider.overrideWithValue(server),
      invitationsRepositoryProvider.overrideWithValue(server),
      joinRequestsRepositoryProvider.overrideWithValue(server),
      workRepositoryProvider.overrideWithValue(sessions),
      sessionsRepositoryProvider.overrideWithValue(sessions),
      playlistShownProvider.overrideWithValue(shown),
      roomTitlesAvailableProvider.overrideWithValue(false),
      titleInProgressProvider.overrideWith((ref, roomId) async {
        sessions.calls.add('title');
        return sessions.title;
      }),
    ],
  );
  return server;
}

List<String> _memberships(FakeServer server) => [
  for (final m in server.all['r1']!.members) m.membershipId,
];

/// [text] as written, or in the capitals of a heading.
Finder _text(String text) => find.byWidgetPredicate(
  (widget) =>
      widget is Text && widget.data?.toUpperCase() == text.toUpperCase(),
);

Finder _cell(int number) => find.bySemanticsLabel(RegExp('^Épisode $number, '));

Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder.first);
  await tester.pumpAndSettle();
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

Future<void> _continue(WidgetTester tester) =>
    _press(tester, find.widgetWithText(FilledButton, fr.sessionContinue));

Future<void> _confirm(WidgetTester tester) =>
    _press(tester, find.widgetWithText(FilledButton, fr.sessionConfirm));

void main() {
  group('button', buttonTests);
  testWidgets('6 to 9 with everyone on a first evening: what is sent, then '
      'the room, its title and its list are read again (QA 4, 6)', (
    tester,
  ) async {
    final sessions = FakeSessions();
    final server = await _open(tester, sessions);
    expect(_text(fr.sessionHowFar), findsOneWidget);
    await _press(tester, _cell(9));
    expect(_text(fr.sessionEpisodes(4, '6 à 9')), findsOneWidget);
    await _continue(tester);
    expect(_text(fr.sessionWho), findsOneWidget);
    await _confirm(tester);
    expect(sessions.sent.single.ordinals, {6, 7, 8, 9});
    expect(sessions.sent.single.resume, 6);
    expect(sessions.sent.single.attendees, _memberships(server).toSet());
    expect(_text(fr.sessionSaved), findsOneWidget);
    expect(_text(fr.sessionRoomResumes('10')), findsOneWidget);

    final reads = sessions.calls.where((c) => c == 'title').length;
    final roomReads = server.calls.where((c) => c == 'room').length;
    await _press(tester, _text(fr.sessionDone));
    expect(_text(fr.sessionWho), findsNothing);
    expect(
      server.calls.where((c) => c == 'room').length,
      greaterThan(roomReads),
    );
    expect(
      sessions.calls.where((c) => c == 'title').length,
      greaterThan(reads),
    );
  });

  testWidgets('the people of the last session are checked, the others not; '
      'unchecked, a row says what is left to catch up', (tester) async {
    final sessions = FakeSessions();
    late final List<String> members;
    await _open(
      tester,
      sessions,
      before: (all) {
        members = all;
        sessions.last = {all[1]};
      },
    );
    await _continue(tester);
    expect(_text(fr.sessionAbsentCatchUp(1, '6')), findsNWidgets(2));
    await _confirm(tester);
    expect(sessions.sent.single.attendees, {members[1]});
  });

  testWidgets('a range runs across seasons (QA 1)', (tester) async {
    final sessions = FakeSessions(seasons: [12, 12], resume: 11);
    await _open(tester, sessions);
    await _press(tester, find.byTooltip(fr.sessionNextSeason));
    await _press(tester, _cell(2));
    expect(
      _text(
        fr.sessionEpisodes(
          4,
          fr.sessionSpan(
            fr.sessionOfSeason('11', 1),
            fr.sessionOfSeason('2', 2),
          ),
        ),
      ),
      findsOneWidget,
    );
    await _continue(tester);
    await _confirm(tester);
    expect(sessions.sent.single.ordinals, {11, 12, 13, 14});
  });

  testWidgets('a skipped episode is named before anything is sent', (
    tester,
  ) async {
    final sessions = FakeSessions();
    await _open(tester, sessions);
    await _press(tester, _text(fr.sessionSingle));
    await _press(tester, _cell(9));
    await _continue(tester);
    await _confirm(tester);
    expect(_text(fr.sessionSkipTitle(3, '6 à 8')), findsOneWidget);
    expect(sessions.sent, isEmpty);
    await _press(tester, _text(fr.sessionSkipConfirm));
    expect(sessions.sent.single.ordinals, {9});
  });

  testWidgets('lost, then tried again: the same key both times', (
    tester,
  ) async {
    final sessions = FakeSessions()
      ..failures.add(const DataFailure(FailureKind.offline));
    await _open(tester, sessions);
    await _continue(tester);
    await _confirm(tester);
    expect(_text(fr.sessionNotSaved), findsOneWidget);
    await _press(tester, _text(fr.sessionRetry));
    expect(sessions.sent, hasLength(2));
    expect(sessions.sent.first.key, sessions.sent.last.key);
    expect(_text(fr.sessionSaved), findsOneWidget);
  });

  testWidgets('a key already used for another selection says the first one '
      'was saved, with the way back (QA 3)', (tester) async {
    final sessions = FakeSessions()
      ..failures.add(
        const SessionRefused(SessionRefusal.alreadySaved, savedSessionId: 's0'),
      );
    await _open(tester, sessions);
    await _continue(tester);
    await _confirm(tester);
    expect(_text(fr.sessionAlreadySaved), findsOneWidget);
    await _press(tester, _text(fr.sessionBackToRoom));
    expect(_text(fr.sessionAlreadySaved), findsNothing);
  });

  testWidgets('someone confirmed meanwhile: the screen starts again from '
      'the new resume point', (tester) async {
    final sessions = FakeSessions()
      ..failures.add(const SessionRefused(SessionRefusal.progressChanged));
    await _open(tester, sessions);
    await _continue(tester);
    sessions.resume = 9;
    await _confirm(tester);
    expect(_text(fr.sessionAlreadyNoted), findsOneWidget);
    expect(_text(fr.sessionAlreadyNotedBody('9')), findsOneWidget);
    expect(_text(fr.sessionHowFar), findsOneWidget);
    await _continue(tester);
    await _confirm(tester);
    expect(sessions.sent.last.resume, 9);
    expect(sessions.sent.last.ordinals, {9});
    expect(sessions.sent.first.key, sessions.sent.last.key);
  });

  testWidgets('nobody checked: nothing can be sent', (tester) async {
    final sessions = FakeSessions();
    await _open(tester, sessions);
    await _continue(tester);
    for (final row in find.byType(CheckboxListTile).evaluate().toList()) {
      await _press(tester, find.byWidget(row.widget));
    }
    expect(_text(fr.sessionNobody), findsOneWidget);
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, fr.sessionConfirm),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('a film asks only who was there', (tester) async {
    final sessions = FakeSessions(film: true, resume: 1, cycle: null);
    await _open(tester, sessions);
    expect(_text(fr.sessionHowFar), findsNothing);
    expect(_text(fr.sessionWho), findsOneWidget);
    await _confirm(tester);
    expect(sessions.sent.single.ordinals, {1});
    expect(sessions.sent.single.resume, 1);
    expect(_text(fr.sessionRoomFinished), findsOneWidget);
  });

  testWidgets('a finished title has nothing to confirm', (tester) async {
    final sessions = FakeSessions(resume: null);
    await _open(tester, sessions);
    expect(_text(fr.sessionNothingToConfirm), findsOneWidget);
    expect(sessions.calls, isNot(contains('episodes')));
  });

  testWidgets('with the playlist off the page does not exist and nothing is '
      'read (QA 5)', (tester) async {
    final sessions = FakeSessions();
    await _open(tester, sessions, shown: false);
    expect(find.byType(NotFoundScreen), findsOneWidget);
    expect(sessions.calls, isEmpty);
  });

  testWidgets('in English at 200 % text, both steps fit and are spoken '
      'without the en dash', (tester) async {
    final en = l10nOf(AppLanguage.en);
    final sessions = FakeSessions(seasons: [120], resume: 61);
    await _open(
      tester,
      sessions,
      language: AppLanguage.en,
      textScale: 2,
      size: const Size(390, 844),
    );
    await _press(tester, find.bySemanticsLabel(RegExp('^Episode 64, ')));
    expect(
      // The summary is one merged sentence: it starts with the heading.
      find.bySemanticsLabel(
        RegExp(
          '^${RegExp.escape(en.sessionEpisodes(4, en.episodeRangeSpoken(61, 64)))}',
        ),
      ),
      findsOneWidget,
    );
    await _press(tester, find.widgetWithText(FilledButton, en.sessionContinue));
    expect(_text(en.sessionWho), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a long season shows 30 cells at most, reached by tens', (
    tester,
  ) async {
    final sessions = FakeSessions(seasons: [120], resume: 61);
    await _open(tester, sessions);
    expect(_cell(61), findsOneWidget);
    expect(_cell(1), findsNothing);
    expect(
      find.bySemanticsLabel(RegExp(r'^Épisode \d+, ')).evaluate().length,
      lessThanOrEqualTo(30),
    );
    await _press(tester, find.bySemanticsLabel(fr.sessionJumpTo(1, 10)));
    expect(_cell(1), findsOneWidget);
  });
}

Future<List<String>> _button(
  WidgetTester tester, {
  bool shown = true,
  bool archived = false,
  int? resume = 6,
}) async {
  final reads = <String>[];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        playlistShownProvider.overrideWithValue(shown),
        titleInProgressProvider.overrideWith((ref, roomId) async {
          reads.add(roomId);
          return FakeSessions(resume: resume).title;
        }),
      ],
      child: MaterialApp(
        localizationsDelegates: TiedApp.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: AppLanguage.fr.locale,
        home: Scaffold(
          body: ConfirmSessionButton(
            room: Room(id: 'r1', name: 'Les Corbeaux', archived: archived),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return reads;
}

void buttonTests() {
  testWidgets('the button shows for a title being watched', (tester) async {
    await _button(tester);
    expect(_text(fr.sessionConfirm), findsOneWidget);
  });

  testWidgets('no button and nothing read with the playlist off (QA 5)', (
    tester,
  ) async {
    final reads = await _button(tester, shown: false);
    expect(_text(fr.sessionConfirm), findsNothing);
    expect(reads, isEmpty);
  });

  testWidgets('no button in an archived room, or for a finished title', (
    tester,
  ) async {
    await _button(tester, archived: true);
    expect(_text(fr.sessionConfirm), findsNothing);
    await _button(tester, resume: null);
    expect(_text(fr.sessionConfirm), findsNothing);
  });
}
