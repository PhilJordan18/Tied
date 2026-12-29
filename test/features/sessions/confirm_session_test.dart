import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/screens/not_found_screen.dart';
import 'package:tied/data/catalog_repository.dart' show TitleKind;
import 'package:tied/data/data_errors.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tied/app/tied_app.dart';
import 'package:tied/components/dashed_border.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/sessions/pending_session_store.dart';
import 'package:tied/features/sessions/pending_sessions.dart';
import 'package:tied/features/sessions/confirm_session_button.dart';
import 'package:tied/l10n/app_localizations.dart';
import 'package:tied/data/sessions_repository.dart';
import 'package:tied/data/work_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/rooms/room_provider.dart';
import 'package:tied/features/sessions/session_provider.dart';
import 'package:tied/features/solo/solo_provider.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/playlist_repository.dart';
import 'package:tied/features/rooms/room_current.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/tied_focus_ring.dart';
import 'package:tied/theme/tied_theme.dart';
import 'package:tied/theme/tied_tokens.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../data/support.dart';
import '../../support/contrast.dart';
import '../../support/l10n.dart';
import '../rooms/playlist_support.dart';
import '../rooms/support.dart';
import '../solo/solo_support.dart' show FakeSolo;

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

  /// The state of the title, when it is not simply watching or finished.
  TitleProgress? state;

  /// Thrown by the read of the title in progress while set.
  Object? titleFails;

  /// Holds each answer to a confirmation until completed.
  Completer<void>? hold;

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
    state:
        state ??
        (resume == null ? TitleProgress.finished : TitleProgress.watching),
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

  /// What the server says about a key: the session it became, or null.
  Object? Function(String key) confirmed = (_) => null;
  final List<String> asked = [];

  @override
  Future<String?> confirmation({
    required String roomId,
    required String key,
  }) async {
    asked.add(key);
    final answer = confirmed(key);
    if (answer is Exception) throw answer;
    return answer as String?;
  }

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
    await hold?.future;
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
  FakeSolo? solo,
  AppearanceMode? mode,
  PendingSessionStore? pending,
}) async {
  final server = FakeServer()..addRoom('r1', 'Les Corbeaux', others: 2);
  before?.call(_memberships(server));
  await pumpApp(
    tester,
    language: language,
    location: '/rooms/r1/session',
    session: MemorySessionGate(server.viewer),
    stored: mode,
    size: size,
    textScale: textScale,
    overrides: [
      roomsRepositoryProvider.overrideWithValue(server),
      invitationsRepositoryProvider.overrideWithValue(server),
      joinRequestsRepositoryProvider.overrideWithValue(server),
      workRepositoryProvider.overrideWithValue(sessions),
      sessionsRepositoryProvider.overrideWithValue(sessions),
      soloRepositoryProvider.overrideWithValue(solo ?? FakeSolo()),
      if (pending != null)
        pendingSessionStoreProvider.overrideWithValue(pending),
      playlistShownProvider.overrideWithValue(shown),
      roomTitlesAvailableProvider.overrideWithValue(false),
      titleInProgressProvider.overrideWith((ref, roomId) async {
        sessions.calls.add('title');
        if (sessions.titleFails case final failure?) throw failure;
        return sessions.title;
      }),
      // What the screen asks to read again, once it is left.
      readRoomAgainProvider.overrideWithValue(
        (roomId) => sessions.calls.add('read room again'),
      ),
      readPlaylistAgainProvider.overrideWithValue(
        (roomId) => sessions.calls.add('read list again'),
      ),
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

/// Whether the keyboard is on [what], or on something inside it.
bool _focused(Finder what) {
  final at = FocusManager.instance.primaryFocus?.context;
  if (at == null) return false;
  final targets = what.evaluate().toSet();
  var found = targets.contains(at);
  at.visitAncestorElements((e) => !(found = found || targets.contains(e)));
  return found;
}

/// Whether [what] has the keyboard, and shows it with the ring of the design.
void _expectRing(Finder what, {String? reason}) {
  expect(_focused(what), isTrue, reason: 'focus: ${reason ?? what}');
  TiedFocusRingBox? ring;
  FocusManager.instance.primaryFocus!.context!.visitAncestorElements((e) {
    if (e.widget case final TiedFocusRingBox box) ring = box;
    return ring == null;
  });
  expect(ring?.visible, isTrue, reason: 'ring: ${reason ?? what}');
}

Future<void> _tabTo(WidgetTester tester, Finder what) async {
  for (var i = 0; i < 60 && !_focused(what); i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
  }
  expect(_focused(what), isTrue, reason: 'reached with Tab: $what');
}

Future<void> _enter(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
}

/// A key kept down: one press, then its repeats, each after a frame.
Future<void> _hold(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(key);
  await tester.pumpAndSettle();
  for (var i = 0; i < 3; i++) {
    await tester.sendKeyRepeatEvent(key);
    await tester.pumpAndSettle();
  }
  await tester.sendKeyUpEvent(key);
}

/// The keyboard is on [what], with its ring, inside the 320 x 640 window.
void _expectSeen(WidgetTester tester, Finder what, {String? reason}) {
  _expectRing(what, reason: reason);
  final box = tester.getRect(what);
  expect(box.top, greaterThanOrEqualTo(0), reason: reason);
  expect(box.bottom, lessThanOrEqualTo(640), reason: reason);
}

const _small = Size(320, 640);

Finder _button(String label) => find.ancestor(
  of: _text(label),
  matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
);

/// − or + ([direction]) of the end called [end].
Finder _step(String direction, String end) =>
    find.byTooltip([direction, end].join(fr.sessionSeparator));

/// The keyboard and large text faults of #222.
void accessibilityTests() {
  for (final language in AppLanguage.values) {
    testWidgets('${language.name}: "Adjust" over two seasons fits at 320 px, '
        'text doubled', (tester) async {
      final labels = l10nOf(language);
      await _open(
        tester,
        FakeSessions(seasons: [12, 12], resume: 12),
        language: language,
        size: const Size(320, 640),
        textScale: 2,
      );
      // Below the first screen.
      await _press(
        tester,
        find.text(labels.sessionAdjust, skipOffstage: false),
      );
      final later = find.byTooltip(
        [labels.sessionLater, labels.sessionTo].join(labels.sessionSeparator),
        skipOffstage: false,
      );
      await _press(tester, later);
      expect(tester.takeException(), isNull);
      for (final value in [
        labels.sessionOfSeason('12', 1),
        labels.sessionOfSeason('1', 2),
      ]) {
        final text = find.text(value, skipOffstage: false);
        expect(text, findsOneWidget);
        final box = tester.getRect(text);
        expect(box.left, greaterThanOrEqualTo(0));
        expect(box.right, lessThanOrEqualTo(320));
        expect(
          tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
          isFalse,
        );
      }
    });
  }

  testWidgets('keyboard: after a failure the focus is on "Try again", then on '
      'the button that follows', (tester) async {
    final sessions = FakeSessions()
      ..failures.addAll([
        const DataFailure(FailureKind.offline),
        const DataFailure(FailureKind.offline),
      ]);
    await _open(tester, sessions);
    await _continue(tester);
    await _tabTo(tester, _button(fr.sessionConfirm));
    await _enter(tester);
    _expectRing(_button(fr.sessionRetry));
    await _enter(tester);
    expect(sessions.sent, hasLength(2));
    _expectRing(_button(fr.sessionRetry), reason: 'a second failure');
    await _tabTo(tester, _button(fr.sessionChange));
    await _enter(tester);
    _expectRing(_button(fr.sessionConfirm), reason: 'after "Change"');
    await _enter(tester);
    expect(_text(fr.sessionSaved), findsOneWidget);
  });

  for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
    testWidgets('keyboard: ${key.keyLabel} held on "Change" confirms nothing '
        '(#228)', (tester) async {
      final sessions = FakeSessions()
        ..failures.add(const DataFailure(FailureKind.offline));
      await _open(tester, sessions);
      await _continue(tester);
      await _tabTo(tester, _button(fr.sessionConfirm));
      await _enter(tester);
      await _tabTo(tester, _button(fr.sessionChange));
      await _hold(tester, key);
      _expectRing(_button(fr.sessionConfirm));
      expect(sessions.sent, hasLength(1));
    });

    testWidgets('keyboard: ${key.keyLabel} held on "Continue" leads to the '
        'first person, who stays ticked (#228)', (tester) async {
      final sessions = FakeSessions();
      await _open(tester, sessions, size: _small, textScale: 2);
      await _tabTo(tester, _button(fr.sessionContinue));
      await _hold(tester, key);
      final first = find.byType(CheckboxListTile).first;
      Color? dashes() => tester
          .widget<DashedBorder>(
            find.ancestor(of: first, matching: find.byType(DashedBorder)),
          )
          .color;
      _expectSeen(tester, first);
      expect(dashes(), isNull);
      expect(tester.widget<CheckboxListTile>(first).value, isTrue);
      expect(sessions.sent, isEmpty);
      // Pressed again, it answers.
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(first).value, isFalse);
      expect(dashes(), isNotNull);
    });
  }

  testWidgets('keyboard: "Continue" says the question, and shows it above the '
      'first person', (tester) async {
    await _open(tester, FakeSessions(), size: _small);
    await _tabTo(tester, _button(fr.sessionContinue));
    tester.takeAnnouncements();
    await _enter(tester);
    expect(tester.takeAnnouncements().map((a) => a.message), [fr.sessionWho]);
    _expectSeen(tester, find.byType(CheckboxListTile).first);
    expect(_text(fr.sessionWho).hitTestable(), findsOneWidget);
  });

  testWidgets('"Continue" pressed with a finger gives the focus to nobody', (
    tester,
  ) async {
    await _open(tester, FakeSessions());
    await _continue(tester);
    expect(_focused(find.byType(CheckboxListTile)), isFalse);
    expect(tester.takeAnnouncements(), isEmpty);
  });

  testWidgets('keyboard: "Adjust" leads to its first control, and applying '
      'to the button that follows', (tester) async {
    await _open(tester, FakeSessions(resume: 6));
    await _tabTo(tester, _button(fr.sessionAdjust));
    await _enter(tester);
    _expectRing(_step(fr.sessionEarlier, fr.sessionFrom));
    await _tabTo(tester, _button(fr.sessionApplyRange));
    await _enter(tester);
    _expectRing(_button(fr.sessionContinue));
  });

  testWidgets('keyboard: on a small screen "Adjust" shows the control that has '
      'the focus', (tester) async {
    await _open(tester, FakeSessions(resume: 6), size: _small, textScale: 2);
    await _tabTo(tester, _button(fr.sessionAdjust));
    await _enter(tester);
    _expectSeen(tester, _step(fr.sessionEarlier, fr.sessionFrom));
  });

  testWidgets('keyboard: on a small screen the main button stays in sight', (
    tester,
  ) async {
    final sessions = FakeSessions(resume: 6)
      ..failures.add(const DataFailure(FailureKind.offline));
    await _open(tester, sessions, size: _small, textScale: 2);
    await _tabTo(tester, _button(fr.sessionAdjust));
    await _enter(tester);
    await _tabTo(tester, _button(fr.sessionApplyRange));
    await _enter(tester);
    _expectSeen(tester, _button(fr.sessionContinue), reason: 'applied');
    await _enter(tester);
    await _tabTo(tester, _button(fr.sessionConfirm));
    _expectSeen(tester, _button(fr.sessionConfirm), reason: 'continued');
    await _enter(tester);
    _expectSeen(tester, _button(fr.sessionRetry), reason: 'failed');
    await _enter(tester);
    _expectSeen(tester, _button(fr.sessionDone), reason: 'saved');
  });

  for (final refusal in SessionRefusal.values) {
    testWidgets('keyboard: after ${refusal.name} what happened is in sight, '
        'and the focus on the control that follows', (tester) async {
      final sessions = FakeSessions()..failures.add(SessionRefused(refusal));
      await _open(tester, sessions, size: _small);
      await _tabTo(tester, _button(fr.sessionContinue));
      await _enter(tester);
      await _tabTo(tester, _button(fr.sessionConfirm));
      await _enter(tester);
      final (notice, next) = switch (refusal) {
        SessionRefusal.progressChanged => (
          fr.sessionAlreadyNoted,
          find.byType(ChoiceChip).first,
        ),
        SessionRefusal.attendeeLeft => (
          fr.sessionAttendeeLeft,
          find.byType(CheckboxListTile).first,
        ),
        SessionRefusal.alreadySaved => (
          fr.sessionAlreadySaved,
          _button(fr.sessionBackToRoom),
        ),
        SessionRefusal.archived => (
          fr.sessionArchived,
          _button(fr.sessionBackToRoom),
        ),
        SessionRefusal.cycleClosed => (
          fr.sessionCycleClosed,
          _button(fr.sessionBackToRoom),
        ),
        // Its session was deleted since (#256): nothing is saved again.
        SessionRefusal.deleted => (
          fr.sessionDeletedFromRoom,
          _button(fr.sessionBackToRoom),
        ),
      };
      expect(_text(notice).hitTestable(), findsOneWidget);
      _expectSeen(tester, next);
    });
  }

  testWidgets('keyboard: read again after "Déjà noté", the focus is on the '
      'main button', (tester) async {
    final sessions = FakeSessions()
      ..failures.add(const SessionRefused(SessionRefusal.progressChanged));
    await _open(tester, sessions);
    await _continue(tester);
    sessions.titleFails = const DataFailure(FailureKind.offline);
    await _confirm(tester);
    sessions.titleFails = null;
    await _tabTo(tester, _button(fr.loadErrorRetry));
    await _enter(tester);
    _expectRing(_button(fr.sessionContinue));
  });

  testWidgets('keyboard: back from the people leads to the main button', (
    tester,
  ) async {
    await _open(tester, FakeSessions());
    await _continue(tester);
    final line = find.byType(CheckboxListTile).first;
    await _tabTo(tester, line);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    _expectRing(_button(fr.sessionContinue));
  });

  testWidgets('keyboard: in a long season the focus stays on the episode '
      'chosen', (tester) async {
    await _open(tester, FakeSessions(seasons: [120], resume: 61));
    await _tabTo(tester, _cell(75));
    await _enter(tester);
    _expectRing(_cell(75));
  });

  testWidgets('the ring of the tens is inside: the list would cut it', (
    tester,
  ) async {
    await _open(tester, FakeSessions(seasons: [120], resume: 61));
    final ring = tester.widget<TiedFocusRingBox>(
      find
          .ancestor(
            of: find.text(fr.episodeRange(1, 10)),
            matching: find.byType(TiedFocusRingBox),
          )
          .first,
    );
    expect(ring.inside, isTrue);
  });

  testWidgets('keyboard: "Adjust" from the first episode skips the control '
      'that is off', (tester) async {
    await _open(tester, FakeSessions(seasons: [12], resume: 1));
    await _press(tester, _cell(4));
    await _tabTo(tester, _button(fr.sessionAdjust));
    await _enter(tester);
    _expectRing(_step(fr.sessionLater, fr.sessionFrom));
  });

  testWidgets('keyboard: − at the first episode leads to +', (tester) async {
    await _open(tester, FakeSessions(seasons: [12], resume: 2));
    await _tabTo(tester, _button(fr.sessionAdjust));
    await _enter(tester);
    _expectRing(_step(fr.sessionEarlier, fr.sessionFrom));
    await _enter(tester);
    _expectRing(_step(fr.sessionLater, fr.sessionFrom));
  });

  testWidgets('keyboard: the ring is on every control', (tester) async {
    await _open(tester, FakeSessions(seasons: [12, 12, 12], resume: 13));
    for (final arrow in [fr.sessionPreviousSeason, fr.sessionNextSeason]) {
      await _tabTo(tester, find.byTooltip(arrow));
      _expectRing(find.byTooltip(arrow));
    }
    await _enter(tester);
    // The last season: the arrow used is off. The same at the first one.
    _expectRing(find.byTooltip(fr.sessionPreviousSeason));
    await _enter(tester);
    _expectRing(find.byTooltip(fr.sessionPreviousSeason));
    await _enter(tester);
    _expectRing(find.byTooltip(fr.sessionNextSeason));
    await _tabTo(tester, _button(fr.sessionAdjust));
    await _enter(tester);
    for (final control in [
      _step(fr.sessionEarlier, fr.sessionFrom),
      _step(fr.sessionLater, fr.sessionTo),
      find.byType(CheckboxListTile),
    ]) {
      await _tabTo(tester, control);
      _expectRing(control);
    }
    await _press(tester, _text(fr.sessionApplyRange));
    await _continue(tester);
    for (final name in ['Ami 0', 'Ami 1']) {
      final line = find.ancestor(
        of: find.text(name),
        matching: find.byType(CheckboxListTile),
      );
      await _tabTo(tester, line);
      _expectRing(line);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      _expectRing(line, reason: '$name, box changed');
    }
  });

  for (final keyboard in [false, true]) {
    testWidgets('${keyboard ? 'Enter' : 'a tap'} twice before the answer sends '
        'once, the first time and on "Try again"', (tester) async {
      final sessions = FakeSessions()
        ..failures.add(const DataFailure(FailureKind.offline));
      await _open(tester, sessions);
      await _continue(tester);
      Future<void> twice(String label, int sent) async {
        final hold = sessions.hold = Completer();
        final button = _button(label);
        if (keyboard) await _tabTo(tester, button);
        await tester.ensureVisible(button);
        await tester.pump();
        final at = tester.getCenter(button);
        for (var i = 0; i < 2; i++) {
          keyboard
              ? await tester.sendKeyEvent(LogicalKeyboardKey.enter)
              : await tester.tapAt(at);
          await tester.pump();
        }
        if (keyboard) _expectRing(_button(fr.sessionSaving));
        hold.complete();
        await tester.pumpAndSettle();
        expect(sessions.sent, hasLength(sent));
      }

      await twice(fr.sessionConfirm, 1);
      expect(_text(fr.sessionNotSaved), findsOneWidget);
      await twice(fr.sessionRetry, 2);
      expect(_text(fr.sessionSaved), findsOneWidget);
    });
  }

  testWidgets('the check says the room saw an episode, whoever is missing', (
    tester,
  ) async {
    final sessions = FakeSessions(resume: 12);
    await _open(
      tester,
      sessions,
      size: _small,
      textScale: 2,
      before: (all) => sessions.progress = CycleProgress(
        roomSeen: {for (var n = 1; n <= 11; n++) 'ep-$n'},
        coveredBy: {
          for (final m in all) m: {'ep-1'},
        },
      ),
    );
    await _tabTo(tester, _cell(11));
    Finder check(int n) =>
        find.descendant(of: _cell(n), matching: find.byIcon(Icons.check));
    expect(check(1), findsOneWidget);
    expect(check(11), findsOneWidget, reason: 'seen by the room, not by you');
    expect(check(12), findsNothing, reason: 'the end of the range');
    // Two digits and the check stay clear of the dashes.
    final cell = tester.getRect(_cell(11));
    expect(tester.getRect(check(11)).right, lessThan(cell.right - 3));
    final number = find.descendant(of: _cell(11), matching: find.text('11'));
    expect(tester.getRect(number).left, greaterThan(cell.left + 3));
  });

  for (final mode in AppearanceMode.values) {
    testWidgets('${mode.name}: the outline of an unseen episode is seen', (
      tester,
    ) async {
      await _open(tester, FakeSessions(), mode: mode);
      final outline =
          tester
                  .widgetList<DecoratedBox>(
                    find.descendant(
                      of: _cell(12),
                      matching: find.byType(DecoratedBox),
                    ),
                  )
                  .map((box) => box.decoration)
                  .whereType<BoxDecoration>()
                  .map((box) => box.border)
                  .nonNulls
                  .single
              as Border;
      expect(
        contrast(outline.top.color, TiedPalette.of(mode).background),
        greaterThanOrEqualTo(3),
      );
    });
  }
}

void main() {
  group('button', buttonTests);
  group('accessibility', accessibilityTests);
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

    expect(sessions.calls, isNot(contains('read room again')));
    await _press(tester, _text(fr.sessionDone));
    expect(_text(fr.sessionWho), findsNothing);
    expect(sessions.calls, containsAll(['read room again', 'read list again']));
  });

  for (final lost in [false, true]) {
    testWidgets('leaving another way than "Done" '
        '${lost ? 'after a lost answer' : 'after a save'} reads the room '
        'again all the same (QA 6)', (tester) async {
      final sessions = FakeSessions();
      if (lost) sessions.failures.add(const DataFailure(FailureKind.offline));
      await _open(tester, sessions);
      await _continue(tester);
      await _confirm(tester);
      expect(
        _text(lost ? fr.sessionNotSaved : fr.sessionSaved),
        findsOneWidget,
      );
      expect(sessions.calls, isNot(contains('read room again')));
      GoRouter.of(tester.element(find.byType(Scaffold).first)).go('/rooms/r1');
      await tester.pumpAndSettle();
      expect(
        sessions.calls,
        containsAll(['read room again', 'read list again']),
      );
    });
  }

  testWidgets('the page of the title, open elsewhere, marks them (#49)', (
    tester,
  ) async {
    final solo = FakeSolo();
    await _open(tester, FakeSessions(), solo: solo);
    final page = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    ).listen(soloProvider('w1'), (_, _) {});
    addTearDown(page.close);
    await tester.pumpAndSettle();
    expect(solo.reads, 1);
    await _press(tester, _cell(9));
    await _continue(tester);
    await _confirm(tester);
    await _press(tester, find.text(fr.sessionDone));
    expect(solo.reads, 2);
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

  testWidgets('the evening is on the device before it is sent, and goes '
      'once the server has it (#50)', (tester) async {
    final store = MemoryPendingSessionStore();
    final sessions = FakeSessions()
      ..failures.add(const DataFailure(FailureKind.offline));
    await _open(tester, sessions, pending: store);
    await _continue(tester);
    await _confirm(tester);
    final kept = store.read(FakeServer().viewer)['r1'];
    expect(kept?.key, sessions.sent.single.key);
    expect(kept?.roomName, 'Les Corbeaux');
    await _press(tester, _text(fr.sessionRetry));
    expect(store.read(FakeServer().viewer), isEmpty);
  });

  testWidgets('lost, then someone unticked on the same screen: the server '
      'is asked about the first key, then a new key goes (QA condition 3)', (
    tester,
  ) async {
    final store = MemoryPendingSessionStore();
    final sessions = FakeSessions()
      ..failures.add(const DataFailure(FailureKind.offline));
    await _open(tester, sessions, pending: store);
    await _continue(tester);
    await _confirm(tester);
    final first = sessions.sent.single.key;
    final people = {...sessions.sent.single.attendees};
    await _press(tester, find.widgetWithText(OutlinedButton, fr.sessionChange));
    final checked = find.byWidgetPredicate(
      (widget) => widget is CheckboxListTile && widget.value == true,
    );
    await _press(tester, checked);
    await _confirm(tester);
    expect(sessions.asked, [first]);
    expect(sessions.sent, hasLength(2));
    expect(sessions.sent.last.key, isNot(first));
    expect(sessions.sent.last.attendees, hasLength(people.length - 1));
    expect(_text(fr.sessionSaved), findsOneWidget);
  });

  group('an evening already waiting with other content (QA condition 3)', () {
    Future<MemoryPendingSessionStore> waiting() async {
      final store = MemoryPendingSessionStore();
      await store.write(
        FakeServer().viewer,
        PendingSession(
          roomId: 'r1',
          roomName: 'Les Corbeaux',
          workId: 'w1',
          cycleId: 'cycle-1',
          resumeOrdinal: 6,
          episodeIds: const {'ep-6', 'ep-7', 'ep-8', 'ep-9'},
          episodeNumbers: const [6, 7, 8, 9],
          film: false,
          attendeeMembershipIds: const {'m-gone'},
          key: 'k0',
        ),
      );
      return store;
    }

    testWidgets('not on the server: sent with a new key', (tester) async {
      final store = await waiting();
      final sessions = FakeSessions();
      await _open(tester, sessions, pending: store);
      await _continue(tester);
      await _confirm(tester);
      expect(sessions.asked, ['k0']);
      expect(sessions.sent.single.ordinals, {
        6,
        7,
        8,
        9,
      }, reason: 'the screen starts from the waiting evening');
      expect(sessions.sent.single.key, isNot('k0'));
      expect(_text(fr.sessionSaved), findsOneWidget);
      expect(store.read(FakeServer().viewer), isEmpty);
    });

    testWidgets('it arrived after all: says so, sends nothing', (tester) async {
      final store = await waiting();
      final sessions = FakeSessions()..confirmed = (_) => 's0';
      await _open(tester, sessions, pending: store);
      await _continue(tester);
      await _confirm(tester);
      expect(sessions.calls, isNot(contains('confirm')));
      expect(_text(fr.sessionAlreadySaved), findsOneWidget);
      expect(store.read(FakeServer().viewer), isEmpty);
    });

    testWidgets('no answer: nothing sent, the evening stays', (tester) async {
      final store = await waiting();
      final sessions = FakeSessions()
        ..confirmed = (_) => const DataFailure(FailureKind.offline);
      await _open(tester, sessions, pending: store);
      await _continue(tester);
      await _confirm(tester);
      expect(sessions.calls, isNot(contains('confirm')));
      expect(_text(fr.sessionNotSaved), findsOneWidget);
      expect(store.read(FakeServer().viewer)['r1']?.key, 'k0');
    });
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
    // Other content: a new key, once the server said the first one is not
    // there (QA condition 3 of #50).
    expect(sessions.asked, [sessions.sent.first.key]);
    expect(sessions.sent.last.key, isNot(sessions.sent.first.key));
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

  testWidgets('a film is summed up as a film, not as one episode', (
    tester,
  ) async {
    await _open(tester, FakeSessions(film: true, resume: 1, cycle: null));
    final summary = [
      fr.sessionFilm,
      fr.sessionPeopleCount(3),
    ].join(fr.sessionSeparator);
    expect(_text(summary), findsWidgets);
    expect(find.textContaining(fr.episodeCount(1)), findsNothing);
  });

  testWidgets('two taps send one confirmation, on "Confirmer" and on '
      '"Réessayer"', (tester) async {
    final sessions = FakeSessions()
      ..failures.add(const DataFailure(FailureKind.offline))
      ..hold = Completer<void>();
    await _open(tester, sessions);
    await _continue(tester);
    final confirm = find.widgetWithText(FilledButton, fr.sessionConfirm);
    await tester.ensureVisible(confirm);
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.tap(confirm, warnIfMissed: false);
    await tester.pump();
    expect(sessions.sent, hasLength(1));
    sessions.hold!.complete();
    await tester.pumpAndSettle();
    expect(_text(fr.sessionNotSaved), findsOneWidget);

    sessions.hold = Completer<void>();
    final retry = find.widgetWithText(FilledButton, fr.sessionRetry);
    await tester.tap(retry);
    await tester.tap(retry, warnIfMissed: false);
    await tester.pump();
    expect(sessions.sent, hasLength(2));
    sessions.hold!.complete();
    await tester.pumpAndSettle();
    expect(_text(fr.sessionSaved), findsOneWidget);
  });

  testWidgets('a new read while someone is choosing, or after a lost '
      'answer, keeps the choice', (tester) async {
    final sessions = FakeSessions()
      ..failures.add(const DataFailure(FailureKind.offline));
    await _open(tester, sessions);
    await _press(tester, _cell(9));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
    container.invalidate(sessionSetupProvider('r1'));
    await tester.pumpAndSettle();
    expect(_text(fr.sessionEpisodes(4, '6 à 9')), findsOneWidget);
    await _continue(tester);
    await _confirm(tester);
    container.invalidate(sessionSetupProvider('r1'));
    await tester.pumpAndSettle();
    await _press(tester, _text(fr.sessionRetry));
    expect(sessions.sent.last.ordinals, {6, 7, 8, 9});
  });

  testWidgets('after "Déjà noté", only the first new read restarts the '
      'choice; a later one keeps it', (tester) async {
    final sessions = FakeSessions()
      ..failures.add(const SessionRefused(SessionRefusal.progressChanged));
    await _open(tester, sessions);
    await _continue(tester);
    sessions.resume = 8;
    await _confirm(tester);
    expect(_text(fr.sessionAlreadyNotedBody('8')), findsOneWidget);
    await _press(tester, _cell(11));
    await _continue(tester);
    ProviderScope.containerOf(tester.element(find.byType(Scaffold).first))
        .invalidate(sessionSetupProvider('r1'));
    await tester.pumpAndSettle();
    await _confirm(tester);
    expect(sessions.sent.last.ordinals, {8, 9, 10, 11});
    expect(sessions.sent.last.resume, 8);
  });

  for (final leave in ['button', 'elsewhere']) {
    testWidgets('finished by someone else: back to the room ($leave), the '
        'room is read again and no longer offers the session (QA, #212)', (
      tester,
    ) async {
      final sessions = FakeSessions(resume: null);
      await _open(tester, sessions);
      expect(_text(fr.sessionNothingToConfirm), findsOneWidget);
      expect(sessions.calls, isNot(contains('read room again')));
      if (leave == 'button') {
        await _press(tester, _text(fr.sessionBackToRoom));
      } else {
        GoRouter.of(tester.element(find.byType(Scaffold).first))
            .go('/rooms/r1');
        await tester.pumpAndSettle();
      }
      expect(
        sessions.calls,
        containsAll(['read room again', 'read list again']),
      );
    });
  }

  testWidgets('a title that is up to date has nothing to confirm', (
    tester,
  ) async {
    final sessions = FakeSessions()..state = TitleProgress.upToDate;
    await _open(tester, sessions);
    expect(_text(fr.sessionNothingToConfirm), findsOneWidget);
    expect(sessions.calls, isNot(contains('episodes')));
  });

  for (final (refusal, title) in [
    (SessionRefusal.archived, fr.sessionArchived),
    (SessionRefusal.cycleClosed, fr.sessionCycleClosed),
  ]) {
    testWidgets('$refusal ends on the screen with the way back', (
      tester,
    ) async {
      final sessions = FakeSessions()..failures.add(SessionRefused(refusal));
      final store = MemoryPendingSessionStore();
      await _open(tester, sessions, pending: store);
      await _continue(tester);
      await _confirm(tester);
      expect(_text(title), findsOneWidget);
      // The page of the archive then says that it is lost (#61).
      expect(
        store.read(FakeServer().viewer).isNotEmpty,
        refusal == SessionRefusal.archived,
      );
      expect(
        find.widgetWithText(FilledButton, fr.sessionConfirm),
        findsNothing,
      );
      await _press(tester, _text(fr.sessionBackToRoom));
      expect(_text(title), findsNothing);
      expect(sessions.calls, contains('read room again'));
    });
  }

  testWidgets('someone who left: back to "Qui était là ?", the episodes '
      'kept', (tester) async {
    final sessions = FakeSessions()
      ..failures.add(const SessionRefused(SessionRefusal.attendeeLeft));
    await _open(tester, sessions);
    await _press(tester, _cell(9));
    await _continue(tester);
    await _confirm(tester);
    expect(_text(fr.sessionAttendeeLeft), findsOneWidget);
    expect(_text(fr.sessionWho), findsOneWidget);
    await _confirm(tester);
    expect(sessions.sent.last.ordinals, {6, 7, 8, 9});
    expect(sessions.sent.first.key, sessions.sent.last.key);
  });

  testWidgets('"Déjà noté" gives the new episode only once it is read, and '
      'a failed read says so with a way to try again', (tester) async {
    final sessions = FakeSessions()
      ..failures.add(const SessionRefused(SessionRefusal.progressChanged));
    await _open(tester, sessions);
    await _continue(tester);
    sessions
      ..resume = 9
      ..titleFails = const DataFailure(FailureKind.offline);
    await _confirm(tester);
    expect(_text(fr.sessionAlreadyNoted), findsOneWidget);
    expect(_text(fr.sessionAlreadyNotedBody('6')), findsNothing);
    expect(_text(fr.sessionAlreadyNotedBody('9')), findsNothing);
    final again = find.widgetWithText(FilledButton, fr.sessionContinue);
    expect(tester.widget<FilledButton>(again).onPressed, isNull);

    sessions.titleFails = null;
    await _press(tester, _text(fr.loadErrorRetry));
    expect(_text(fr.sessionAlreadyNotedBody('9')), findsOneWidget);
    expect(tester.widget<FilledButton>(again).onPressed, isNotNull);
  });

  for (final (kind, action) in [
    (FailureKind.notFound, fr.noAccessAction),
    (FailureKind.authExpired, fr.errorSignInAgain),
  ]) {
    testWidgets('$kind offers no retry that cannot work', (tester) async {
      final sessions = FakeSessions()..failures.add(DataFailure(kind));
      await _open(tester, sessions);
      await _continue(tester);
      await _confirm(tester);
      expect(_text(fr.sessionRetry), findsNothing);
      expect(_text(fr.sessionNotSaved), findsNothing);
      expect(_text(action), findsOneWidget);
    });
  }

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

Future<void> _current(WidgetTester tester, TitleState? state) async {
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        localizationsDelegates: TiedApp.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: AppLanguage.fr.locale,
        theme: tiedTheme(AppearanceMode.noirEtBlanc),
        home: Scaffold(
          body: SingleChildScrollView(
            child: RoomCurrent(
              current: state == null
                  ? null
                  : CurrentTitle(
                      id: 'e1',
                      workId: 'w1',
                      state: state,
                      resume: state == TitleState.toWatch ? 6 : null,
                    ),
              title: 'Haikyu!!',
              next: null,
              focus: FocusNode(),
              starting: false,
              stopping: false,
              onStart: null,
              onOptions: null,
              confirm: const ConfirmSessionButton(roomId: 'r1'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void buttonTests() {
  testWidgets('the room page offers to confirm only while a title is to '
      'watch', (tester) async {
    await _current(tester, TitleState.toWatch);
    expect(_text(fr.sessionConfirm), findsOneWidget);
    for (final state in [
      null,
      TitleState.upToDate,
      TitleState.finished,
      TitleState.unknown,
    ]) {
      await _current(tester, state);
      expect(_text(fr.sessionConfirm), findsNothing, reason: '$state');
    }
  });

  test('the title in progress keeps the cycle #40 reads, and a state the '
      'app does not know is never offered (QA, #212)', () async {
    final playlists = FakePlaylists()
      ..playing['r1'] = const CurrentTitle(
        id: 'e1',
        workId: 'w1',
        state: TitleState.toWatch,
        resume: 4,
        cycleId: 'c1',
      );
    final container = ProviderContainer(
      overrides: [playlistRepositoryProvider.overrideWithValue(playlists)],
    );
    addTearDown(container.dispose);
    final title = (await container.read(titleInProgressProvider('r1').future))!;
    expect(
      (title.workId, title.cycleId, title.resumeOrdinal, title.state),
      ('w1', 'c1', 4, TitleProgress.watching),
    );
    playlists.playing['r1'] = const CurrentTitle(
      id: 'e1',
      workId: 'w1',
      state: TitleState.unknown,
      resume: 4,
      cycleId: 'c1',
    );
    container.invalidate(titleInProgressProvider('r1'));
    final unknown = await container.read(titleInProgressProvider('r1').future);
    expect(unknown!.state, isNot(TitleProgress.watching));
  });

  test(
    'the title in progress is the one #40 reads, read again each time',
    () async {
      final container = containerOn(DataSource.fixtures);
      addTearDown(container.dispose);
      final playlists = container.read(playlistRepositoryProvider);
      const room = Fx.lesCorbeaux;
      expect(
        await container.read(titleInProgressProvider(room).future),
        isNull,
      );
      final [haikyu, _] = await playlists.playlist(room);
      await playlists.start(room, haikyu.id);
      expect(
        await container.read(titleInProgressProvider(room).future),
        isNull,
        reason: 'kept until read again',
      );
      container.invalidate(titleInProgressProvider(room));
      final title = (await container.read(
        titleInProgressProvider(room).future,
      ))!;
      expect(
        (title.workId, title.resumeOrdinal, title.state),
        (Fx.haikyu, 6, TitleProgress.watching),
      );
    },
  );
}
