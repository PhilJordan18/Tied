import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/playlist_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';
import 'playlist_support.dart';
import 'support.dart';

final _fr = l10nOf(AppLanguage.fr);
final _changed = find.text(_fr.orderListChanged);
const _offline = DataFailure(FailureKind.offline);
Finder _handle(String work) => find.byKey(ValueKey('playlist-options-$work'));
Finder _button(String name) => find.byKey(ValueKey('playlist-$name'));

/// Someone else moves a title of the room while this page is open (#41).
void main() {
  setUpAll(loadTiedFonts);

  /// Titles "a" to "d", whose entries are e0 to e3.
  late FakePlaylists server;
  setUp(() {
    server = FakePlaylists();
    for (final work in ['a', 'b', 'c', 'd']) {
      server.add('r1', work, by: 'Phil', mine: true);
    }
  });

  int reads() => server.calls.where((call) => call == 'playlist').length;

  Future<void> open(
    WidgetTester tester, {
    AppLanguage language = AppLanguage.fr,
  }) {
    final rooms = FakeServer()
      ..addRoom('r1', 'Les Corbeaux', role: MemberRole.member, others: 2);
    return pumpApp(
      tester,
      language: language,
      location: '/rooms/r1',
      session: MemorySessionGate(rooms.viewer),
      size: const Size(390, 1400),
      overrides: [
        roomsRepositoryProvider.overrideWithValue(rooms),
        invitationsRepositoryProvider.overrideWithValue(rooms),
        joinRequestsRepositoryProvider.overrideWithValue(rooms),
        playlistRepositoryProvider.overrideWithValue(server),
        workRepositoryProvider.overrideWithValue(server),
        playlistShownProvider.overrideWithValue(true),
        roomTitlesAvailableProvider.overrideWithValue(false),
      ],
    );
  }

  Future<void> press(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> move(WidgetTester tester, String work, String where) async {
    await press(tester, _handle(work));
    await press(tester, _button(where));
  }

  void leaveApp(WidgetTester tester) {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  void returnToApp(WidgetTester tester) {
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  Future<void> comeBack(WidgetTester tester) async {
    leaveApp(tester);
    returnToApp(tester);
    await tester.pumpAndSettle();
  }

  /// The order on the screen.
  String shown(WidgetTester tester) {
    double top(String work) => tester.getTopLeft(find.text('Film $work')).dy;
    return ([
      for (final work in ['a', 'b', 'c', 'd', 'e'])
        if (find.text('Film $work').evaluate().isNotEmpty) work,
    ]..sort((a, b) => top(a).compareTo(top(b)))).join();
  }

  bool focused(WidgetTester tester, String work) => Focus.of(
    tester.element(
      find.descendant(of: _handle(work), matching: find.byType(Icon)),
    ),
  ).hasPrimaryFocus;

  String? label() => FocusManager.instance.primaryFocus?.debugLabel;

  List<String> said(WidgetTester tester) => [
    for (final said in tester.takeAnnouncements()) said.message,
  ];

  group('read again', () {
    testWidgets('on the way back to the app, once', (tester) async {
      await open(tester);
      final before = reads();
      server.place('r1', 'e3', null);
      await comeBack(tester);
      expect(reads(), before + 1);
      expect(shown(tester), 'dabc');
      // To someone who has moved nothing.
      expect(_changed, findsNothing);
    });

    testWidgets('on the way back to the tab, not behind another one', (
      tester,
    ) async {
      await open(tester);
      await move(tester, 'c', 'first');
      final before = reads();
      final router = GoRouter.of(tester.element(_handle('a')));
      await tester.tap(find.byKey(const ValueKey('nav-discover')));
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/discover');
      server.place('r1', 'e3', null);
      await comeBack(tester);
      expect(reads(), before);
      await tester.tap(find.byKey(const ValueKey('nav-rooms')));
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/rooms/r1');
      expect(reads(), before + 1);
      expect(shown(tester), 'dcab');
      expect(_changed, findsOneWidget);
    });

    testWidgets('an answer that comes behind another tab', (tester) async {
      await open(tester);
      await move(tester, 'c', 'first');
      server
        ..place('r1', 'e3', null)
        ..holds['playlist'] = Completer();
      await comeBack(tester);
      await tester.tap(find.byKey(const ValueKey('nav-discover')));
      await tester.pumpAndSettle();
      server.holds.remove('playlist')!.complete();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('nav-rooms')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(shown(tester), 'dcab');
      expect(_changed, findsOneWidget);
    });

    testWidgets('not while a move is sent; once it ends', (tester) async {
      await open(tester);
      server.holds['move'] = Completer();
      await press(tester, _handle('c'));
      await tester.tap(_button('first'));
      await tester.pumpAndSettle();
      final before = reads();
      await comeBack(tester);
      expect(reads(), before);
      server.holds.remove('move')!.complete();
      await tester.pumpAndSettle();
      // The one of the move, then the one of the return.
      expect(reads(), before + 2);
      expect(shown(tester), 'cabd');
      expect(_changed, findsNothing);
    });

    testWidgets('not under an open sheet; once it closes', (tester) async {
      await open(tester);
      await press(tester, _handle('c'));
      final before = reads();
      server.place('r1', 'e3', null);
      await comeBack(tester);
      expect(reads(), before);
      await press(tester, find.text(_fr.sheetClose));
      expect(reads(), before + 1);
      expect(shown(tester), 'dabc');
    });

    testWidgets('a title held when the app goes is put back, then read', (
      tester,
    ) async {
      await open(tester);
      final before = reads();
      final finger = await tester.startGesture(tester.getCenter(_handle('a')));
      for (var i = 0; i < 10; i++) {
        await finger.moveBy(const Offset(0, 15));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(reads(), before);
      await comeBack(tester);
      await finger.up();
      expect(server.moves, isEmpty);
      expect(reads(), before + 1);
      expect(shown(tester), 'abcd');
    });
  });

  group('someone else moved a title', () {
    for (final (language, words) in [
      (AppLanguage.fr, 'La liste a changé'),
      (AppLanguage.en, 'The list has changed'),
    ]) {
      testWidgets('after my move: shown and said, once (${language.name})', (
        tester,
      ) async {
        await open(tester, language: language);
        await move(tester, 'c', 'first');
        expect(find.text(words), findsNothing);
        server.place('r1', 'e3', null);
        said(tester);
        await comeBack(tester);
        expect(shown(tester), 'dcab');
        expect(find.text(words), findsOneWidget);
        // Read out by the line itself, not a second time.
        expect(
          tester.getSemantics(find.text(words)),
          isSemantics(label: words, isLiveRegion: true),
        );
        expect(said(tester), isEmpty);
        server.place('r1', 'e0', null);
        await comeBack(tester);
        expect(shown(tester), 'adcb');
        // The line stays until the next move; the order was forgotten.
        await move(tester, 'b', 'first');
        expect(find.text(words), findsNothing);
      });
    }

    testWidgets('while mine was sent: said with the answer, once', (
      tester,
    ) async {
      await open(tester);
      server.holds['move'] = Completer();
      await press(tester, _handle('c'));
      await tester.tap(_button('first'));
      await tester.pumpAndSettle();
      server.place('r1', 'e3', null);
      server.holds.remove('move')!.complete();
      await tester.pumpAndSettle();
      // Mine came second: it is first, and theirs is behind it.
      expect(shown(tester), 'cdab');
      expect(_changed, findsOneWidget);
      // My own result is told first, and keeps the focus.
      expect(said(tester), contains(_fr.orderPosition('Film c', 1, 4)));
      expect(focused(tester, 'c'), isTrue);
      // The order of that answer is the one remembered.
      await press(tester, find.byKey(const ValueKey('current-start')));
      expect(_changed, findsNothing);
      server.place('r1', 'e1', null);
      await comeBack(tester);
      expect(shown(tester), 'bda');
      expect(_changed, findsOneWidget);
    });

    testWidgets('the same title as mine', (tester) async {
      await open(tester);
      await move(tester, 'c', 'first');
      server.place('r1', 'e2', 'e3');
      await comeBack(tester);
      expect(shown(tester), 'abdc');
      expect(_changed, findsOneWidget);
    });

    testWidgets('and another title left', (tester) async {
      await open(tester);
      await move(tester, 'c', 'first');
      server.lists['r1']!.removeWhere((e) => e.id == 'e0');
      server.place('r1', 'e3', 'e2');
      await comeBack(tester);
      expect(shown(tester), 'cdb');
      expect(_changed, findsOneWidget);
    });
  });

  group('nothing is said', () {
    for (final (what, change) in <(String, void Function(FakePlaylists))>[
      ('a title is added', (s) => s.add('r1', 'e')),
      ('one is taken out', (s) => s.lists['r1']!.removeAt(1)),
      ('one starts', (s) => s.begin('r1', 'e0')),
    ]) {
      testWidgets(what, (tester) async {
        await open(tester);
        await move(tester, 'c', 'first');
        change(server);
        await comeBack(tester);
        expect(_changed, findsNothing);
      });
    }

    testWidgets('after a second move of my own', (tester) async {
      await open(tester);
      await move(tester, 'c', 'first');
      await move(tester, 'd', 'first');
      await comeBack(tester);
      expect(shown(tester), 'dcab');
      expect(_changed, findsNothing);
    });

    testWidgets('when a title I started comes back to the front', (
      tester,
    ) async {
      server.untouched = true;
      await open(tester);
      await move(tester, 'a', 'last');
      expect(shown(tester), 'bcda');
      await press(tester, _handle('a'));
      await press(tester, _button('start'));
      await press(tester, find.byKey(const ValueKey('current-options')));
      await press(tester, _button('stop'));
      expect(shown(tester), 'abcd');
      expect(_changed, findsNothing);
      await comeBack(tester);
      expect(_changed, findsNothing);
    });
  });

  testWidgets('a failed read keeps the list and what was remembered', (
    tester,
  ) async {
    await open(tester);
    await move(tester, 'c', 'first');
    server
      ..place('r1', 'e3', null)
      ..failures['playlist'] = _offline;
    await comeBack(tester);
    expect(shown(tester), 'cabd');
    expect(_changed, findsNothing);
    server.failures.clear();
    await comeBack(tester);
    expect(shown(tester), 'dcab');
    expect(_changed, findsOneWidget);
  });

  testWidgets('a move that went through, then a failed read', (tester) async {
    await open(tester);
    await press(tester, _handle('c'));
    server.failures['playlist'] = _offline;
    await press(tester, _button('first'));
    // The list on the screen is the old one: it tells nothing about others.
    expect(shown(tester), 'abcd');
    expect(_changed, findsNothing);
    server.failures.clear();
    // My own move is not someone else's.
    await comeBack(tester);
    expect(shown(tester), 'cabd');
    expect(_changed, findsNothing);
    server.place('r1', 'e3', null);
    await comeBack(tester);
    expect(shown(tester), 'dcab');
    expect(_changed, findsOneWidget);
  });

  testWidgets('my own result is not replaced; it is said at a later read', (
    tester,
  ) async {
    await open(tester);
    await move(tester, 'c', 'first');
    await press(tester, _handle('b'));
    server.place('r1', 'e3', null);
    await press(tester, _button('withdraw'));
    final back = find.byKey(const ValueKey('playlist-note-action'));
    expect(back, findsOneWidget);
    await comeBack(tester);
    expect(back, findsOneWidget);
    expect(_changed, findsNothing);
    await press(tester, back);
    expect(shown(tester), 'dcab');
    expect(_changed, findsOneWidget);
  });

  testWidgets('a move refused by the change says it once', (tester) async {
    await open(tester);
    await move(tester, 'c', 'first');
    await press(tester, _handle('d'));
    server.place('r1', 'e1', 'e2');
    server.failures['move'] = const PlaylistRefused(PlaylistRefusal.changed);
    await press(tester, _button('up'));
    expect(_changed, findsOneWidget);
    // Told: what I start next takes the line away, and it does not come back.
    server.failures.clear();
    await press(tester, find.byKey(const ValueKey('current-start')));
    expect(_changed, findsNothing);
  });

  group('while the sheet of a title is open', () {
    /// Opens the sheet of "c", after a move or not, then the read that was on
    /// its way arrives.
    Future<void> late(
      WidgetTester tester,
      VoidCallback change, {
      bool moved = true,
    }) async {
      await open(tester);
      if (moved) await move(tester, 'd', 'first');
      change();
      final hold = server.holds['playlist'] = Completer();
      await comeBack(tester);
      await press(tester, _handle('c'));
      server.holds.remove('playlist');
      hold.complete();
      await tester.pumpAndSettle();
    }

    void gone() => server.lists['r1']!.removeWhere((e) => e.id == 'e2');

    testWidgets('it leaves: a move says so', (tester) async {
      await late(tester, gone);
      final before = server.moves.length;
      await press(tester, _button('up'));
      expect(server.moves, hasLength(before));
      expect(find.text(_fr.playlistNotPossible), findsOneWidget);
      expect(label(), 'playlist-note');
    });

    testWidgets('it leaves: closed, the focus goes to the heading', (
      tester,
    ) async {
      await late(tester, gone, moved: false);
      await press(tester, find.text(_fr.sheetClose));
      expect(label(), 'playlist');
    });

    testWidgets('the order changes: said with my move', (tester) async {
      await late(tester, () => server.place('r1', 'e1', null));
      await press(tester, _button('first'));
      expect(shown(tester), 'cbda');
      expect(_changed, findsOneWidget);
    });
  });

  group('the keyboard focus', () {
    testWidgets('stays on its title when the order changes', (tester) async {
      await open(tester);
      await move(tester, 'c', 'first');
      for (var i = 0; i < 40 && !focused(tester, 'c'); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      }
      await tester.pumpAndSettle();
      expect(focused(tester, 'c'), isTrue);
      server.place('r1', 'e2', 'e3');
      await comeBack(tester);
      expect(_changed, findsOneWidget);
      expect(focused(tester, 'c'), isTrue);
    });

    testWidgets('goes to the heading when its title has left', (tester) async {
      await open(tester);
      await move(tester, 'c', 'first');
      expect(focused(tester, 'c'), isTrue);
      server.lists['r1']!.removeWhere((e) => e.id == 'e2');
      await comeBack(tester);
      expect(label(), 'playlist');
    });

    testWidgets('stays on the title in progress when I start one', (
      tester,
    ) async {
      await open(tester);
      await move(tester, 'c', 'first');
      server.place('r1', 'e3', 'e0');
      await press(tester, find.byKey(const ValueKey('current-start')));
      expect(_changed, findsOneWidget);
      expect(label(), 'current-title');
      // Under the list, not under the title in progress.
      expect(
        tester.getTopLeft(_changed).dy,
        greaterThan(tester.getTopLeft(find.text('Film b')).dy),
      );
    });

    for (final (what, key, before, after)
        in <
          (
            String,
            String,
            void Function(FakePlaylists),
            void Function(FakePlaylists),
          )
        >[
          (
            '"Start", when someone else starts it',
            'current-start',
            (_) {},
            (s) => s.begin('r1', 'e0'),
          ),
          (
            'the options of the title in progress, when it stops',
            'current-options',
            (s) => s.play('r1', 'x'),
            (s) => s.playing.clear(),
          ),
          (
            'the options of a single title, when another one comes',
            'playlist-options-a',
            (s) => s.lists['r1']!.removeRange(1, 4),
            (s) => s.add('r1', 'e'),
          ),
          (
            '"Retry", when the read works again',
            'playlist-note-action',
            (_) {},
            (s) => s.failures.clear(),
          ),
        ]) {
      testWidgets('is not lost on $what', (tester) async {
        before(server);
        await open(tester);
        if (key == 'playlist-note-action') {
          server.failures['playlist'] = _offline;
          await comeBack(tester);
        }
        final inside = find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byWidgetPredicate((w) => w is Text || w is Icon),
        );
        Focus.of(tester.element(inside.first)).requestFocus();
        await tester.pumpAndSettle();
        expect(label(), isNot('playlist'));
        after(server);
        await comeBack(tester);
        expect(label(), 'playlist');
      });
    }

    testWidgets('does not go to what another title offers', (tester) async {
      await open(tester);
      await press(tester, _handle('b'));
      await press(tester, _button('withdraw'));
      await move(tester, 'c', 'first');
      await press(tester, _handle('d'));
      await press(tester, _button('withdraw'));
      final offer = find.byKey(const ValueKey('playlist-note-action'));
      expect(offer, findsOneWidget);
      Focus.of(
        tester.element(
          find.descendant(of: _handle('c'), matching: find.byType(Icon)),
        ),
      ).requestFocus();
      await tester.pumpAndSettle();
      server.lists['r1']!.removeWhere((e) => e.id == 'e2');
      await comeBack(tester);
      expect(offer, findsOneWidget);
      expect(label(), 'playlist');
    });
  });
}
