import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/screens/not_found_screen.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/history_repository.dart';
import 'package:tied/data/playlist_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/data/work_repository.dart';
import 'package:tied/features/history/history_ribbon.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';
import 'package:tied/theme/appearance_mode.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';
import '../rooms/playlist_support.dart';
import '../rooms/support.dart';
import 'history_support.dart';

final fr = l10nOf(AppLanguage.fr);
const _offline = DataFailure(FailureKind.offline);
const _gone = DataFailure(FailureKind.notFound);
final _olderButton = find.byKey(const ValueKey('history-older'));
final _retry = find.byKey(const ValueKey('history-retry'));
final _entry = find.byKey(const ValueKey('room-history'));
Finder _row(String id) => find.byKey(ValueKey('history-session-$id'));

CurrentTitle _title(
  String cycle, {
  TitleState state = TitleState.toWatch,
  int? resume = 10,
}) => CurrentTitle(
  id: 'entry',
  workId: cycle[0],
  state: state,
  resume: state == TitleState.toWatch ? resume : null,
  cycleId: cycle,
);

Future<FakeServer> _open(
  WidgetTester tester,
  FakeHistory history, {
  CurrentTitle? current,
  AppLanguage language = AppLanguage.fr,
  Size size = const Size(390, 1200),
  double textScale = 1,
  AppearanceMode? mode,
  bool shown = true,
  int others = 2,
  String page = '/history',
  bool settle = true,
}) async {
  final server = FakeServer()
    ..addRoom('r1', 'Les Corbeaux', role: MemberRole.member, others: others);
  final playlists = FakePlaylists();
  if (current != null) playlists.playing['r1'] = current;
  await pumpApp(
    tester,
    language: language,
    location: '/rooms/r1$page',
    session: MemorySessionGate(server.viewer),
    size: size,
    textScale: textScale,
    stored: mode,
    settle: settle,
    overrides: [
      roomsRepositoryProvider.overrideWithValue(server),
      invitationsRepositoryProvider.overrideWithValue(server),
      joinRequestsRepositoryProvider.overrideWithValue(server),
      playlistRepositoryProvider.overrideWithValue(playlists),
      workRepositoryProvider.overrideWithValue(playlists),
      historyRepositoryProvider.overrideWithValue(history),
      playlistShownProvider.overrideWithValue(shown),
      roomTitlesAvailableProvider.overrideWithValue(false),
    ],
  );
  return server;
}

Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

String _said(WidgetTester tester, String id) =>
    tester.getSemantics(_row(id)).label;

bool _focusIn(WidgetTester tester, Finder finder) {
  final focused = FocusManager.instance.primaryFocus?.context;
  if (focused == null) return false;
  return find
      .descendant(
        of: finder,
        matching: find.byElementPredicate((e) => e == focused),
        matchRoot: true,
      )
      .evaluate()
      .isNotEmpty;
}

/// Whether the focus is on what holds these words.
bool _focusOn(Finder words) {
  final focused = FocusManager.instance.primaryFocus?.context;
  return find
      .ancestor(
        of: words,
        matching: find.byElementPredicate(
          (e) => e == focused && e.widget is! FocusScope,
        ),
      )
      .evaluate()
      .isNotEmpty;
}

List<PastSession> _many(int count) => [
  for (var i = 0; i < count; i++) past('s$i', episodes: [count - i]),
];

void main() {
  testWidgets('from the room to its past sessions, and back', (tester) async {
    final history = FakeHistory([past('1')]);
    await _open(tester, history, page: '');
    expect(history.calls, isEmpty, reason: 'the room page asks for nothing');
    await _press(tester, _entry);
    expect(_row('1'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(fr.roomBack('Les Corbeaux')));
    await tester.pumpAndSettle();
    expect(_entry, findsOneWidget);
  });

  testWidgets('opened by its address, the page leads to the room', (
    tester,
  ) async {
    await _open(tester, FakeHistory());
    await tester.tap(find.bySemanticsLabel(fr.roomBack('Les Corbeaux')));
    await tester.pumpAndSettle();
    expect(_entry, findsOneWidget);
  });

  testWidgets('switched off: no button, no request, no page', (tester) async {
    final history = FakeHistory([past('1')]);
    await _open(tester, history, page: '', shown: false);
    expect(_entry, findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _open(tester, history, shown: false);
    expect(find.byType(NotFoundScreen), findsOneWidget);
    expect(history.calls, isEmpty);
  });

  testWidgets('the title in progress, what the reader missed, and each '
      'session as one sentence', (tester) async {
    final handle = tester.ensureSemantics();
    final now = DateTime.now();
    final history = FakeHistory([
      past('2', episodes: [6, 7, 8, 9], attended: false, at: now),
      past('1', episodes: [1, 3], at: DateTime(now.year - 1, 12, 19, 12)),
    ])..missed = [6, 7, 8, 9];
    await _open(tester, history, current: _title('a1'));
    expect(find.text('TITRE A'), findsOneWidget);
    expect(find.text(fr.resumeEpisode(10)), findsOneWidget);
    expect(find.text(fr.forYouCatchUp('6 à 9')), findsOneWidget);
    expect(find.text('6 À 9'), findsOneWidget);
    expect(find.text(fr.historyViewing(1)), findsNothing);
    expect(_said(tester, '2'), 'Épisodes 6 à 9, Lina et Noah, Aujourd’hui');
    // On the web, each focusable one would be a stop of the Tab key.
    expect(tester.getSemantics(_row('2')), isSemantics(isFocusable: false));
    expect(
      _said(tester, '1'),
      'Épisodes 1 et 3, Lina, Noah et toi, 19 déc. ${now.year - 1}',
    );
    handle.dispose();
  });

  testWidgets('in English; alone; a namesake; a film; a day of this year', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final now = DateTime.now();
    // Any day of this year but today.
    final other = now.month == 1 ? 2 : 1;
    final history = FakeHistory([
      past('1', others: const [], at: DateTime(now.year, other, 5, 12)),
      past('2', others: const ['Phil', 'Phil'], attended: false, at: now),
      past('3', cycle: 'f1', others: const ['Phil'], at: now),
    ]);
    history.known['f'] = (
      titles: const WorkTitles(title: 'Your Name.'),
      film: true,
      airing: false,
    );
    await _open(tester, history, language: AppLanguage.en);
    expect(
      _said(tester, '1'),
      'Episode 1, You, ${other == 1 ? 'Jan' : 'Feb'} 5',
    );
    expect(_said(tester, '2'), 'Episode 1, Phil and Phil, Today');
    expect(_said(tester, '3'), 'Film, Phil and you, Today');
    expect(find.text('FILM'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('no title in progress: the page is named once, with the '
      'people', (tester) async {
    await _open(tester, FakeHistory([past('1')]));
    expect(find.text(fr.historyTitle.toUpperCase()), findsOneWidget);
    expect(find.textContaining('Reprise'), findsNothing);
    expect(find.text('TITRE A'), findsOneWidget);
    final panel = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((paint) => paint.painter)
        .whereType<HistoryRibbon>()
        .first;
    expect(panel.ribbon, isNull);
    expect(panel.people, [true, true, true]);
  });

  testWidgets('finished, up to date, stopped partway, and seen twice', (
    tester,
  ) async {
    final history = FakeHistory([
      past('1', cycle: 'a2'),
      past('2', cycle: 'b1'),
      past('3', cycle: 'c1'),
      past('4', cycle: 'd2'),
    ]);
    history.resumes.addAll({'c1': 6, 'd2': 6});
    history.known['b'] = (
      titles: const WorkTitles(title: 'Titre b'),
      film: false,
      airing: true,
    );
    await _open(tester, history);
    expect(find.text('Visionnage 2 · Terminé'), findsOneWidget);
    expect(find.text(fr.currentUpToDate), findsOneWidget);
    expect(find.text('Visionnage 2'), findsOneWidget);
    expect(find.textContaining(fr.historyFinished), findsOneWidget);
    expect(find.text('TITRE C'), findsOneWidget);
  });

  testWidgets('the viewing in progress is numbered under its title', (
    tester,
  ) async {
    await _open(
      tester,
      FakeHistory([past('1', cycle: 'a2'), past('0', cycle: 'a1')]),
      current: _title('a2', state: TitleState.finished),
    );
    expect(find.text('Visionnage 2'), findsOneWidget);
    expect(find.text(fr.historyFinished), findsNWidgets(2));
    expect(find.text('TITRE A'), findsNWidgets(2));
  });

  testWidgets('a film in progress has no episode number', (tester) async {
    final history = FakeHistory([past('1')])..missed = [1];
    history.known['f'] = (
      titles: const WorkTitles(title: 'Your Name.'),
      film: true,
      airing: false,
    );
    await _open(tester, history, current: _title('f1', resume: 1));
    expect(find.text(fr.titleEpisode(1)), findsNothing);
    expect(find.text(fr.forYouCatchUp(fr.sessionFilm)), findsOneWidget);
  });

  testWidgets('nothing watched: with the way to confirm, or without', (
    tester,
  ) async {
    final confirm = find.byKey(const ValueKey('session-confirm'));
    await _open(tester, FakeHistory(), current: _title('a1', resume: 1));
    expect(find.text(fr.historyNone), findsOneWidget);
    expect(find.text(fr.titleEpisode(1)), findsOneWidget);
    expect(confirm, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await _open(tester, FakeHistory());
    expect(find.text(fr.historyNone), findsOneWidget);
    expect(confirm, findsNothing);
  });

  testWidgets('a first read that fails is tried again; the focus goes to the '
      'title', (tester) async {
    final history = FakeHistory([past('1')])..failures['works'] = _offline;
    await _open(tester, history);
    expect(find.text(fr.historyLoadError), findsOneWidget);
    expect(_row('1'), findsNothing);
    history.failures.clear();
    await _press(tester, _retry);
    expect(find.text(fr.historyLoadError), findsNothing);
    expect(_row('1'), findsOneWidget);
    expect(_focusOn(find.text(fr.historyTitle.toUpperCase())), isTrue);
  });

  testWidgets('pulled down: read again; what is shown stays when that '
      'fails', (tester) async {
    final history = FakeHistory([past('1')]);
    await _open(tester, history);
    history.all = [past('2'), past('1')];
    await tester.fling(_row('1'), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(_row('2'), findsOneWidget);
    history.failures['first'] = _offline;
    await tester.fling(_row('1'), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(_row('2'), findsOneWidget);
    expect(find.text(fr.historyLoadError), findsOneWidget);
    history.failures.clear();
    await _press(tester, _retry);
    expect(find.text(fr.historyLoadError), findsNothing);
  });

  testWidgets('older ones join their viewing: those on screen keep their '
      'order, and the focus goes to the first new one on the page', (
    tester,
  ) async {
    // A, B, then A again beyond the first 50.
    final history = FakeHistory([
      past('a-new'),
      for (var i = 0; i < 49; i++) past('b$i', cycle: 'b1'),
      past('b-old', cycle: 'b1'),
      past('a-old'),
    ]);
    await _open(tester, history);
    expect(find.text(fr.historyOlder), findsOneWidget);
    await _press(tester, _olderButton);
    double y(String id) => tester.getTopLeft(_row(id)).dy;
    expect(y('a-new'), lessThan(y('a-old')));
    expect(y('a-old'), lessThan(y('b0')));
    expect(y('b48'), lessThan(y('b-old')));
    expect(find.text('TITRE A'), findsOneWidget);
    expect(_olderButton, findsNothing);
    expect(_focusIn(tester, _row('a-old')), isTrue);
    expect(history.only('resume'), hasLength(2));
  });

  testWidgets('101 sessions come in three times; one press at a time', (
    tester,
  ) async {
    final history = FakeHistory(_many(101));
    await _open(tester, history);
    final hold = history.holds['older'] = Completer();
    await tester.ensureVisible(_olderButton);
    await tester.pumpAndSettle();
    await tester.tap(_olderButton);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(fr.loadingLabel), findsOneWidget);
    await tester.tap(_olderButton);
    hold.complete();
    await tester.pumpAndSettle();
    expect(history.only('older'), ['older s49']);
    expect(_focusIn(tester, _row('s50')), isTrue);
    await _press(tester, _olderButton);
    expect(_row('s100'), findsOneWidget);
    expect(_olderButton, findsNothing);
  });

  testWidgets('exactly 50: an empty end leaves the focus on the last one', (
    tester,
  ) async {
    await _open(tester, FakeHistory(_many(50)));
    await _press(tester, _olderButton);
    expect(_olderButton, findsNothing);
    expect(find.text(fr.historyLoadError), findsNothing);
    expect(_focusIn(tester, _row('s49')), isTrue);
  });

  testWidgets('older ones that fail: what is shown stays, and trying again '
      'works', (tester) async {
    final history = FakeHistory([..._many(50), past('old', cycle: 'b1')]);
    await _open(tester, history);
    history.failures['resume'] = _offline;
    await _press(tester, _olderButton);
    expect(find.text(fr.historyLoadError), findsOneWidget);
    expect(find.text(fr.loadErrorRetry), findsOneWidget);
    expect(_row('s0'), findsOneWidget);
    expect(_row('old'), findsNothing);
    expect(_focusIn(tester, _olderButton), isTrue);
    tester.takeAnnouncements();
    await _press(tester, _olderButton);
    expect(tester.takeAnnouncements().map((said) => said.message), [
      fr.historyLoadError,
    ], reason: 'the words on screen have not changed');
    expect(_focusIn(tester, _olderButton), isTrue);
    history.failures.clear();
    await _press(tester, _olderButton);
    expect(find.text(fr.historyLoadError), findsNothing);
    expect(_row('old'), findsOneWidget);
  });

  testWidgets('the end of the list has moved: the fresh list from its top, '
      'and why', (tester) async {
    final history = FakeHistory(_many(50));
    await _open(tester, history);
    history.all = [past('new')];
    await _press(tester, _olderButton);
    expect(find.text(fr.orderListChanged), findsOneWidget);
    expect(_row('new'), findsOneWidget);
    expect(_row('s0'), findsNothing);
    expect(_focusOn(find.text(fr.orderListChanged)), isTrue);
    expect(history.only('first'), hasLength(2));
  });

  testWidgets('the room is closed meanwhile: its page says so', (tester) async {
    final history = FakeHistory(_many(50));
    final server = await _open(tester, history);
    history.failures.addAll({'older': _gone, 'first': _gone});
    server.all.clear();
    await _press(tester, _olderButton);
    expect(find.text(fr.roomClosedTitle.toUpperCase()), findsOneWidget);
    expect(_row('s0'), findsNothing);
  });

  testWidgets('the end of the list has moved and nothing is left', (
    tester,
  ) async {
    final history = FakeHistory(_many(50));
    await _open(tester, history);
    history.all = [];
    await _press(tester, _olderButton);
    expect(find.text(fr.historyNone), findsOneWidget);
    expect(_focusOn(find.text(fr.historyTitle.toUpperCase())), isTrue);
  });

  testWidgets('removed while the page is open: pulled down, it closes; '
      'without the network nothing stays on screen either', (tester) async {
    for (final lost in [false, true]) {
      final history = FakeHistory([past('1')]);
      await tester.pumpWidget(const SizedBox());
      final server = await _open(tester, history);
      history.failures['first'] = _gone;
      server.all.clear();
      if (lost) server.failures['room'] = _offline;
      await tester.fling(_row('1'), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(_row('1'), findsNothing, reason: 'lost: $lost');
      expect(
        find.text(fr.roomClosedTitle.toUpperCase()),
        lost ? findsNothing : findsOneWidget,
      );
    }
  });

  testWidgets('removed, then older ones asked for without the network: '
      'nothing stays on screen', (tester) async {
    final history = FakeHistory(_many(50));
    final server = await _open(tester, history);
    history.failures.addAll({'older': _gone, 'first': _gone});
    server.failures['room'] = _offline;
    await _press(tester, _olderButton);
    expect(_row('s0'), findsNothing);
    expect(find.text(fr.historyLoadError), findsOneWidget);
    expect(_focusIn(tester, _retry), isTrue);
  });

  testWidgets('an expired session offers to sign in again', (tester) async {
    final history = FakeHistory()
      ..failures['first'] = const DataFailure(FailureKind.authExpired);
    await _open(tester, history);
    expect(find.text(fr.errorSignInAgain), findsOneWidget);
  });

  testWidgets('with the keyboard: back, then the button at the end', (
    tester,
  ) async {
    await _open(tester, FakeHistory(_many(50)));
    var found = false;
    for (var i = 0; i < 12 && !found; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      found = _focusIn(tester, _olderButton);
    }
    expect(found, isTrue, reason: 'no session takes the focus on the way');
  });

  testWidgets('the knots are tied once, and at once with less motion', (
    tester,
  ) async {
    HistoryRibbon ribbon() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((paint) => paint.painter)
        .whereType<HistoryRibbon>()
        .last;
    final history = FakeHistory([past('1')]);
    await _open(tester, history, settle: false);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(ribbon().time.value, lessThan(HistoryRibbon.end));
    await tester.pumpAndSettle();
    expect(ribbon().time.value, HistoryRibbon.end);
    await tester.fling(_row('1'), const Offset(0, 400), 1000);
    for (var i = 0; i < 40 && history.only('first').length < 2; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(history.only('first'), hasLength(2));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(ribbon().time.value, HistoryRibbon.end);
    }
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox());
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    await _open(tester, history, settle: false);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    expect(ribbon().time.value, HistoryRibbon.end);
  });

  for (final language in AppLanguage.values) {
    for (final (size, scale) in const [
      (Size(320, 568), 2.0),
      (Size(390, 844), 1.0),
      (Size(1280, 800), 1.0),
    ]) {
      testWidgets('fits: ${language.name} ${size.width} ×$scale', (
        tester,
      ) async {
        const ten = [
          'Adam',
          'Inès',
          'Lina',
          'Louis',
          'Maya',
          'Noah',
          'Sami',
          'Théo',
          'Zoé',
        ];
        final history = FakeHistory([
          past('1', episodes: [6, 7, 8, 9], others: ten),
          past('2', cycle: 'b2', episodes: [1100, 1102, 1155]),
          for (var i = 0; i < 48; i++) past('s$i', cycle: 'c1'),
        ])..missed = [6, 9];
        for (final (current, failure) in [
          (_title('a1', resume: 1155), null),
          (null, null),
          (null, _offline),
        ]) {
          history.failures.clear();
          if (failure != null) history.failures['first'] = failure;
          await tester.pumpWidget(const SizedBox());
          await _open(
            tester,
            history,
            current: current,
            language: language,
            size: size,
            textScale: scale,
            others: 9,
          );
          expect(tester.takeException(), isNull);
        }
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      });
    }
  }

  testWidgets('at 320 px with text ×2 no word is cut in two', (tester) async {
    await tester.runAsync(loadTiedFonts);
    await _open(
      tester,
      FakeHistory([
        past('1', cycle: 'a2', others: ['Maximilienne'], at: DateTime.now()),
        past('2', cycle: 'b2'),
      ])..missed = [6],
      current: _title('a2'),
      size: const Size(320, 900),
      textScale: 2,
    );
    for (final words in [
      fr.historyToday,
      'Maximilienne et toi',
      fr.historyViewing(2),
      '${fr.historyViewing(2)} · ${fr.historyFinished}',
      fr.resumeEpisode(10),
      fr.forYouCatchUp('6'),
    ]) {
      final text = tester.renderObject<RenderParagraph>(
        find.descendant(of: find.text(words), matching: find.byType(RichText)),
      );
      expect(
        text.getMinIntrinsicWidth(double.infinity),
        lessThanOrEqualTo(text.size.width + 0.5),
        reason: words,
      );
    }
  });

  test('strands: one for each name seen in a viewing, the reader last', () {
    expect(
      strandsOf([
        past('1', others: ['Lina'], attended: false),
        past('2', others: ['Noah', 'Lina']),
      ]),
      [
        [true, false, false],
        [true, true, true],
      ],
    );
    expect(
      strandsOf([
        past('1', others: ['Lina', 'Lina']),
        past('2', others: ['Lina']),
      ]),
      [
        [true, true, true],
        [true, false, true],
      ],
      reason: 'two people of one name',
    );
    expect(strandsHeight(40), strandsHeight(10));
  });
}
