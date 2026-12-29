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

final _changed = find.text(l10nOf(AppLanguage.fr).orderListChanged);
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
      await press(tester, find.text(l10nOf(AppLanguage.fr).sheetClose));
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
        expect(said(tester), [words]);
        server.place('r1', 'e0', null);
        await comeBack(tester);
        expect(shown(tester), 'adcb');
        expect(said(tester), isEmpty);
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
      said(tester);
      await comeBack(tester);
      expect(said(tester), isEmpty);
      // The order of that answer is the one remembered.
      server.place('r1', 'e1', null);
      await comeBack(tester);
      expect(said(tester), [l10nOf(AppLanguage.fr).orderListChanged]);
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
    server.place('r1', 'e0', null);
    server.failures['move'] = const PlaylistRefused(PlaylistRefusal.changed);
    await press(tester, _button('up'));
    expect(_changed, findsOneWidget);
    said(tester);
    await comeBack(tester);
    expect(said(tester), isEmpty);
  });

  group('the keyboard focus', () {
    bool focused(WidgetTester tester, String work) => Focus.of(
      tester.element(
        find.descendant(of: _handle(work), matching: find.byType(Icon)),
      ),
    ).hasPrimaryFocus;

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
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'playlist');
    });
  });
}
