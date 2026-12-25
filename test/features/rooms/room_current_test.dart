import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tied/features/sessions/confirm_session_screen.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/components/tied_knot.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/playlist_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/data/work_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';
import 'package:tied/theme/appearance_mode.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';
import 'playlist_support.dart';
import 'support.dart';

final fr = l10nOf(AppLanguage.fr);
const _offline = DataFailure(FailureKind.offline);
const _refused = PlaylistRefused(PlaylistRefusal.unavailable);
final _start = find.byKey(const ValueKey('current-start'));
final _options = find.byKey(const ValueKey('current-options'));
final _startRow = find.byKey(const ValueKey('playlist-start'));
final _stop = find.byKey(const ValueKey('playlist-stop'));
Finder _row(String work) => find.byKey(ValueKey('playlist-options-$work'));

Future<FakeServer> _open(
  WidgetTester tester,
  FakePlaylists playlists, {
  MemberRole role = MemberRole.member,
  int others = 2,
  AppLanguage language = AppLanguage.fr,
  Size size = const Size(390, 1400),
  double textScale = 1,
  AppearanceMode? mode,
  bool shown = true,
}) async {
  final server = FakeServer()
    ..addRoom('r1', 'Les Corbeaux', role: role, others: others);
  await pumpApp(
    tester,
    language: language,
    location: '/rooms/r1',
    session: MemorySessionGate(server.viewer),
    size: size,
    textScale: textScale,
    stored: mode,
    overrides: [
      roomsRepositoryProvider.overrideWithValue(server),
      invitationsRepositoryProvider.overrideWithValue(server),
      joinRequestsRepositoryProvider.overrideWithValue(server),
      playlistRepositoryProvider.overrideWithValue(playlists),
      workRepositoryProvider.overrideWithValue(playlists),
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

/// Presses, and stops while the change is being sent.
Future<void> _pressHeld(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  for (var i = 0; i < 3; i++) {
    await tester.pump(const Duration(milliseconds: 400));
  }
}

Finder _big(String text) => find.text(text.toUpperCase());

bool _focused(WidgetTester tester, Finder finder) =>
    Focus.of(tester.element(finder)).hasPrimaryFocus;

KnotPose _pose(WidgetTester tester) =>
    tester.widget<TiedKnot>(find.byType(TiedKnot).first).pose.value;

FakePlaylists _two() => FakePlaylists()
  ..add('r1', 'a')
  ..add('r1', 'b');

FakePlaylists _watching({int? resume = 1}) =>
    _two()..play('r1', 'z', resume: resume);

void main() {
  setUpAll(loadTiedFonts);

  testWidgets('a title to watch: confirming the evening is the one filled '
      'button, for a member and for a creator alone (#47)', (tester) async {
    final confirm = find.byKey(const ValueKey('session-confirm'));
    await _open(tester, _watching(resume: 6));
    expect(tester.widget(confirm), isA<FilledButton>());
    expect(find.byType(FilledButton), findsOneWidget);
    await _open(
      tester,
      _watching(resume: 6),
      role: MemberRole.creator,
      others: 0,
    );
    expect(tester.widget(confirm), isA<FilledButton>());
    expect(find.byType(FilledButton), findsOneWidget);
  });

  testWidgets('an up to date title offers no confirmation (#47)', (
    tester,
  ) async {
    await _open(tester, _two()..play('r1', 'z', state: TitleState.upToDate));
    expect(find.byKey(const ValueKey('session-confirm')), findsNothing);
  });

  testWidgets('the button opens the confirmation of the evening (QA, #212)', (
    tester,
  ) async {
    await _open(tester, _watching(resume: 6));
    await tester.tap(find.byKey(const ValueKey('session-confirm')));
    await tester.pumpAndSettle();
    expect(find.byType(ConfirmSessionScreen), findsOneWidget);
  });

  for (final language in AppLanguage.values) {
    final labels = l10nOf(language);

    testWidgets('$language: nothing in progress, the first title is offered', (
      tester,
    ) async {
      await _open(tester, _two(), language: language);
      expect(_big(labels.currentNone), findsOneWidget);
      expect(find.text(labels.currentStart('Film a')), findsOneWidget);
      expect(_options, findsNothing);
      // One filled button at most.
      expect(find.byType(FilledButton), findsOneWidget);
    });

    testWidgets('$language: a series is resumed at its next episode', (
      tester,
    ) async {
      await _open(tester, _watching(resume: 10), language: language);
      expect(_big('Film z'), findsOneWidget);
      expect(_big(labels.resumeEpisode(10)), findsOneWidget);
      expect(_start, findsNothing);
    });

    testWidgets('$language: up to date, the next one can be started', (
      tester,
    ) async {
      await _open(
        tester,
        _two()..play('r1', 'z', state: TitleState.upToDate),
        language: language,
      );
      expect(_big('Film z'), findsOneWidget);
      expect(_big(labels.currentUpToDate), findsOneWidget);
      expect(find.text(labels.currentStart('Film a')), findsOneWidget);
      expect(_options, findsOneWidget);
    });

    testWidgets('$language: finished, the next one can be started', (
      tester,
    ) async {
      await _open(
        tester,
        _two()..play('r1', 'z', state: TitleState.finished),
        language: language,
      );
      expect(_big(labels.currentFinished('Film z')), findsOneWidget);
      expect(find.text(labels.currentStart('Film a')), findsOneWidget);
      expect(_options, findsNothing);
    });

    testWidgets('$language: rows that cannot start say why', (tester) async {
      final playlists = FakePlaylists()
        ..add('r1', 'a', state: TitleState.upToDate, canStop: true)
        ..add('r1', 'b', state: TitleState.finished, canStop: true)
        ..add('r1', 'c');
      await _open(tester, playlists, language: language);
      final by = labels.playlistBy('Lina');
      expect(find.text('$by · ${labels.playlistUpToDate}'), findsOneWidget);
      expect(find.text('$by · ${labels.playlistWatched}'), findsOneWidget);
      expect(find.text(labels.currentStart('Film c')), findsOneWidget);
    });
  }

  // A film watched again and a series watched again without a session are
  // both at 1.
  for (final resume in [1, null]) {
    testWidgets('no episode is given at the start ($resume)', (tester) async {
      await _open(tester, _watching(resume: resume));
      expect(_big('Film z'), findsOneWidget);
      expect(find.textContaining('ÉPISODE'), findsNothing);
      expect(_pose(tester).word, isNull);
    });
  }

  testWidgets('a state the app does not know is never offered', (tester) async {
    await _open(
      tester,
      FakePlaylists()..add('r1', 'a', state: TitleState.unknown),
    );
    expect(_start, findsNothing);
    expect(_big(fr.currentNone), findsNothing);
    expect(_row('a'), findsNothing);
  });

  testWidgets('a title in progress of an unknown state keeps its place', (
    tester,
  ) async {
    await _open(tester, _two()..play('r1', 'z', state: TitleState.unknown));
    expect(_big('Film z'), findsOneWidget);
    expect(_start, findsNothing);
    await _press(tester, _row('a'));
    expect(_startRow, findsNothing);
  });

  testWidgets('switched off, nothing is read and nothing shown', (
    tester,
  ) async {
    final playlists = _watching();
    await _open(tester, playlists, shown: false);
    expect(playlists.calls, isEmpty);
    expect(_big('Film z'), findsNothing);
    expect(_pose(tester).horizontal, 1);
    expect(_pose(tester).people, 2);
  });

  testWidgets('a title without a name is still one', (tester) async {
    await _open(
      tester,
      FakePlaylists(names: const {'z': WorkTitles()})..play('r1', 'z'),
    );
    expect(_big(fr.titleUnknown), findsOneWidget);
  });

  testWidgets('in both readings, the title in progress wins', (tester) async {
    final playlists = _two();
    final entry = playlists.lists['r1']!.first;
    playlists.playing['r1'] = CurrentTitle(
      id: entry.id,
      workId: entry.workId,
      state: TitleState.toWatch,
      resume: 1,
    );
    await _open(tester, playlists);
    expect(_big('Film a'), findsOneWidget);
    expect(find.text('Film a'), findsNothing);
    expect(find.text('Film b'), findsOneWidget);
  });

  group('starting', () {
    testWidgets('the title takes its place, is focused and said', (
      tester,
    ) async {
      final playlists = _two()..holds['start'] = Completer();
      await _open(tester, playlists);
      await _pressHeld(tester, _start);
      expect(find.text(fr.currentStarting), findsOneWidget);
      expect(find.text(fr.playlistBy('Lina')), findsNWidgets(2));
      playlists.holds['start']!.complete();
      tester.takeAnnouncements();
      await tester.pumpAndSettle();
      expect(_big('Film a'), findsOneWidget);
      expect(find.text('Film a'), findsNothing);
      expect(_focused(tester, _big('Film a')), isTrue);
      expect([
        for (final said in tester.takeAnnouncements()) said.message,
      ], contains('Film a'));
      expect(playlists.calls.where((c) => c == 'start'), hasLength(1));
    });

    testWidgets('another title, from its row', (tester) async {
      await _open(tester, _two());
      // The one offered above has nothing else to do.
      await _press(tester, _row('a'));
      expect(_startRow, findsNothing);
      await _press(tester, find.text(fr.sheetClose));
      await _press(tester, _row('b'));
      await _press(tester, _startRow);
      expect(_big('Film b'), findsOneWidget);
    });

    testWidgets('not from a row while one is in progress', (tester) async {
      await _open(tester, _watching()..add('r1', 'c', mine: true));
      await _press(tester, _row('a'));
      expect(_startRow, findsNothing);
      await _press(tester, find.text(fr.sheetClose));
      await _press(tester, _row('c'));
      expect(_startRow, findsNothing);
    });

    testWidgets('not reached, then tried again', (tester) async {
      final playlists = _two()..failures['start'] = _offline;
      await _open(tester, playlists);
      await _press(tester, _start);
      expect(find.text(fr.currentNotStarted), findsOneWidget);
      playlists.failures.clear();
      await _press(tester, find.text(fr.loadErrorRetry));
      expect(find.text(fr.currentNotStarted), findsNothing);
      expect(_big('Film a'), findsOneWidget);
    });

    testWidgets('a lost answer: the page shows it started', (tester) async {
      final playlists = _two()..holds['start'] = Completer();
      await _open(tester, playlists);
      await _pressHeld(tester, _start);
      playlists.begin('r1', playlists.lists['r1']!.first.id);
      playlists.failures['start'] = _offline;
      playlists.holds['start']!.complete();
      await tester.pumpAndSettle();
      expect(find.text(fr.currentNotStarted), findsNothing);
      expect(_big('Film a'), findsOneWidget);
    });

    testWidgets('started, but the page is read only later', (tester) async {
      final playlists = _two();
      await _open(tester, playlists);
      playlists.failures['current'] = _offline;
      await _press(tester, _start);
      expect(find.text(fr.playlistLoadError), findsOneWidget);
      playlists.failures.clear();
      await _press(tester, find.text(fr.loadErrorRetry));
      expect(_focused(tester, _big('Film a')), isTrue);
    });

    testWidgets('from a row, that row says it', (tester) async {
      final playlists = _two()..holds['start'] = Completer();
      await _open(tester, playlists);
      await _press(tester, _row('b'));
      await _pressHeld(tester, _startRow);
      expect(find.text(fr.currentStarting), findsOneWidget);
      playlists.holds['start']!.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('the retry is at the end of its card', (tester) async {
      await _open(tester, _two()..failures['start'] = _offline);
      await _press(tester, _start);
      final retry = tester.getRect(
        find.ancestor(
          of: find.text(fr.loadErrorRetry),
          matching: find.byType(TextButton),
        ),
      );
      expect(tester.getRect(_start).right - retry.right, lessThan(16));
    });

    testWidgets('someone else started another one: no retry', (tester) async {
      final playlists = _two();
      await _open(tester, playlists);
      playlists.begin('r1', playlists.lists['r1']!.last.id);
      await _press(tester, _start);
      expect(find.text(fr.playlistNotPossible), findsOneWidget);
      expect(find.text(fr.loadErrorRetry), findsNothing);
      expect(_big('Film b'), findsOneWidget);
    });

    testWidgets('an archived room refuses once', (tester) async {
      final playlists = _two()..failures['start'] = _refused;
      await _open(tester, playlists);
      await _press(tester, _start);
      expect(find.text(fr.playlistNotPossible), findsOneWidget);
      expect(find.text(fr.loadErrorRetry), findsNothing);
      expect(playlists.calls.where((c) => c == 'start'), hasLength(1));
    });

    testWidgets('leaving the page while it is sent', (tester) async {
      final playlists = _two()..holds['start'] = Completer();
      await _open(tester, playlists);
      await _pressHeld(tester, _start);
      GoRouter.of(tester.element(find.byType(TiedKnot).first)).go('/rooms');
      await tester.pump(const Duration(seconds: 1));
      playlists.holds['start']!.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('stopping', () {
    Future<void> stop(WidgetTester tester) async {
      await _press(tester, _options);
      await _press(tester, _stop);
    }

    testWidgets('it leaves, and the page says so', (tester) async {
      await _open(tester, _watching(resume: 4));
      await stop(tester);
      expect(_big('Film z'), findsNothing);
      expect(find.text(fr.currentStopped('Film z')), findsOneWidget);
      expect(_focused(tester, find.text(fr.currentStopped('Film z'))), isTrue);
    });

    testWidgets('nothing watched: back at the front, not "stopped"', (
      tester,
    ) async {
      await _open(tester, _watching()..untouched = true);
      await _press(tester, _options);
      tester.takeAnnouncements();
      await _press(tester, _stop);
      expect(
        [for (final said in tester.takeAnnouncements()) said.message],
        [fr.currentBack('Film z')],
      );
      expect(find.text(fr.currentStopped('Film z')), findsNothing);
      expect(find.text(fr.playlistNotPossible), findsNothing);
      expect(find.text('Film z'), findsOneWidget);
      expect(_focused(tester, _big(fr.playlistTitle)), isTrue);
    });

    // The server answers false: it was not as the page showed.
    testWidgets('sent back to the front meanwhile', (tester) async {
      final playlists = _watching()..untouched = true;
      await _open(tester, playlists);
      await playlists.stop('r1', playlists.playing['r1']!.id, inProgress: true);
      await stop(tester);
      expect(find.text(fr.currentStopped('Film z')), findsNothing);
      expect(find.text(fr.playlistNotPossible), findsOneWidget);
      expect(find.text('Film z'), findsOneWidget);
    });

    testWidgets('a title that waits was started meanwhile', (tester) async {
      final playlists = FakePlaylists()..add('r1', 'a', canStop: true);
      await _open(tester, playlists);
      playlists.begin('r1', playlists.lists['r1']!.single.id);
      await _press(tester, _row('a'));
      await _press(tester, _stop);
      expect(find.text(fr.currentStopped('Film a')), findsNothing);
      expect(find.text(fr.playlistNotPossible), findsOneWidget);
      expect(_big('Film a'), findsOneWidget);
    });

    testWidgets('someone else stopped it: it has left all the same', (
      tester,
    ) async {
      final playlists = _watching();
      await _open(tester, playlists);
      playlists.playing.clear();
      await stop(tester);
      expect(find.text(fr.currentStopped('Film z')), findsOneWidget);
    });

    testWidgets('a title that waits', (tester) async {
      await _open(tester, FakePlaylists()..add('r1', 'a', canStop: true));
      await _press(tester, _row('a'));
      await _press(tester, _stop);
      expect(find.text(fr.currentStopped('Film a')), findsOneWidget);
      expect(find.text('Film a'), findsNothing);
    });

    testWidgets('not reached, then tried again', (tester) async {
      final playlists = _watching()..failures['stop'] = _offline;
      await _open(tester, playlists);
      await stop(tester);
      expect(find.text(fr.currentNotStopped), findsOneWidget);
      expect(_big('Film z'), findsOneWidget);
      playlists.failures.clear();
      await _press(tester, find.text(fr.loadErrorRetry));
      expect(find.text(fr.currentStopped('Film z')), findsOneWidget);
    });

    testWidgets('a lost answer: the page shows it stopped', (tester) async {
      final playlists = _watching()..holds['stop'] = Completer();
      await _open(tester, playlists);
      await _press(tester, _options);
      await _pressHeld(tester, _stop);
      expect(find.text(fr.currentStopping), findsOneWidget);
      playlists.playing.clear();
      playlists.failures['stop'] = _offline;
      playlists.holds['stop']!.complete();
      await tester.pumpAndSettle();
      expect(find.text(fr.currentNotStopped), findsNothing);
      expect(find.text(fr.currentStopped('Film z')), findsOneWidget);
    });

    testWidgets('done, but the page cannot be read: it is not "stopped"', (
      tester,
    ) async {
      final playlists = _watching();
      await _open(tester, playlists);
      await _press(tester, _options);
      playlists.failures['current'] = _offline;
      await _press(tester, _stop);
      expect(find.text(fr.currentStopped('Film z')), findsNothing);
      expect(find.text(fr.playlistLoadError), findsOneWidget);
    });
  });

  group('without sight or touch', () {
    testWidgets('a heading that carries its state', (tester) async {
      final semantics = tester.ensureSemantics();
      await _open(tester, _watching(resume: 10));
      final node = tester.getSemantics(_big('Film z'));
      expect(node.label, 'Film z\n${fr.resumeEpisode(10)}');
      expect(node.flagsCollection.isHeader, isTrue);
      expect(
        find.bySemanticsLabel(fr.playlistOptions('Film z')),
        findsOneWidget,
      );
      semantics.dispose();
    });

    testWidgets('a screen reader starts and stops', (tester) async {
      final semantics = tester.ensureSemantics();
      await _open(tester, _two());
      tester.semantics.tap(find.semantics.byLabel(fr.currentStart('Film a')));
      await tester.pumpAndSettle();
      expect(_big('Film a'), findsOneWidget);
      final heading = tester.getSemantics(_big('Film a'));
      expect(heading.label, 'Film a');
      expect(heading.flagsCollection.isFocused, ui.Tristate.isTrue);
      tester.semantics.tap(
        find.semantics.byLabel(fr.playlistOptions('Film a')),
      );
      await tester.pumpAndSettle();
      tester.semantics.tap(find.semantics.byLabel(fr.currentStop));
      await tester.pumpAndSettle();
      expect(find.text(fr.currentStopped('Film a')), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('the keyboard starts', (tester) async {
      await _open(tester, _two());
      final button = tester.element(find.text(fr.currentStart('Film a')));
      for (var i = 0; i < 20 && !Focus.of(button).hasPrimaryFocus; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(Focus.of(button).hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(_big('Film a'), findsOneWidget);
    });
  });

  group('the drawing', () {
    testWidgets('a strand for each member; the title ties in', (tester) async {
      await _open(tester, _two());
      expect(_pose(tester).people, 3);
      expect(_pose(tester).horizontal, 0);
      await _pressHeld(tester, _start);
      await tester.pumpAndSettle();
      expect(_pose(tester).horizontal, 1);
      expect(_pose(tester).word, isNull);
    });

    testWidgets('the next episode is written on the ribbon', (tester) async {
      await _open(tester, _watching(resume: 10));
      expect(_pose(tester).word, '10');
      expect(_pose(tester).horizontal, 1);
    });

    testWidgets('reduced motion: tied at once', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final playlists = _two();
      await _open(tester, playlists);
      await tester.tap(_start);
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(_pose(tester).horizontal, 1);
    });
  });

  for (final width in [320.0, 1070.0]) {
    testWidgets('a word is made smaller rather than cut in two ($width)', (
      tester,
    ) async {
      await _open(
        tester,
        FakePlaylists(
          names: const {'z': WorkTitles(title: 'Anticonstitutionnellement')},
        )..play('r1', 'z', resume: 4),
        size: Size(width, 640),
        textScale: width == 320 ? 2 : 1,
      );
      final text = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: _big('Anticonstitutionnellement'),
          matching: find.byType(RichText),
        ),
      );
      final lines = text.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: 25),
      );
      expect(lines, hasLength(1));
    });
  }

  testWidgets('large text: the back link stays above the ribbon', (
    tester,
  ) async {
    await _open(
      tester,
      _watching(resume: 10),
      size: const Size(320, 640),
      textScale: 2,
    );
    final knot = tester.getRect(find.byType(TiedKnot));
    // Where the top arm of the ribbon starts, on the board of the drawing.
    final ribbon = knot.top + knot.height * 590 / 900 - 238 * knot.height / 800;
    expect(
      tester.getRect(find.text(fr.shellBackLink(fr.shellRooms))).bottom,
      lessThan(ribbon),
    );
  });

  for (final size in const [Size(320, 640), Size(1280, 800)]) {
    for (final mode in AppearanceMode.values) {
      testWidgets('$mode at ${size.width}: long names, large text', (
        tester,
      ) async {
        const long = 'Une très longue histoire de poubelles sentimentales';
        await _open(
          tester,
          FakePlaylists(
              names: const {
                'a': WorkTitles(title: long),
                'z': WorkTitles(title: long),
              },
            )
            ..add('r1', 'a')
            ..play('r1', 'z', state: TitleState.upToDate),
          role: MemberRole.creator,
          size: size,
          textScale: 2,
          mode: mode,
        );
        await tester.ensureVisible(_options);
        await tester.pumpAndSettle();
        expect(tester.getSize(_options).shortestSide, greaterThan(47));
        expect(tester.takeException(), isNull);
      });
    }
  }
}
