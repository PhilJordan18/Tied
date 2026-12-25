import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/data/work_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/rooms/room_provider.dart';
import 'package:tied/session/session_gate.dart';
import 'package:tied/theme/appearance_mode.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';
import 'playlist_support.dart';
import 'support.dart';

final fr = l10nOf(AppLanguage.fr);
const _offline = DataFailure(FailureKind.offline);
const _up = ValueKey('playlist-up');
const _first = ValueKey('playlist-first');
const _down = ValueKey('playlist-down');
const _last = ValueKey('playlist-last');
Finder _handle(String work) => find.byKey(ValueKey('playlist-options-$work'));

Future<void> _open(
  WidgetTester tester,
  FakePlaylists playlists, {
  AppLanguage language = AppLanguage.fr,
  Size size = const Size(390, 844),
  double textScale = 1,
  AppearanceMode? mode,
}) {
  final server = FakeServer()
    ..addRoom('r1', 'Les Corbeaux', role: MemberRole.member, others: 2);
  return pumpApp(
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
      playlistShownProvider.overrideWithValue(true),
      roomTitlesAvailableProvider.overrideWithValue(false),
    ],
  );
}

/// Titles "a", "b", "c"…, whose entries are e0, e1, e2…
FakePlaylists _list(int count, {Map<String, WorkTitles> names = const {}}) {
  final playlists = FakePlaylists(names: names);
  for (var i = 0; i < count; i++) {
    playlists.add('r1', String.fromCharCode(97 + i));
  }
  return playlists;
}

String _order(FakePlaylists playlists) =>
    playlists.lists['r1']!.map((e) => e.workId).join();

/// The order on the screen.
String _shown(WidgetTester tester, int count) {
  final works = [for (var i = 0; i < count; i++) String.fromCharCode(97 + i)];
  double top(String work) => tester.getTopLeft(find.text('Film $work')).dy;
  return (works..sort((a, b) => top(a).compareTo(top(b)))).join();
}

Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, String work, Key move) async {
  await _press(tester, _handle(work));
  await _press(tester, find.byKey(move));
}

/// Tabs to the handle of [work].
Future<void> _reach(WidgetTester tester, String work) async {
  for (var i = 0; i < 40 && !_focused(tester, work); i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
  }
  expect(_focused(tester, work), isTrue);
}

bool _focused(WidgetTester tester, String work) => Focus.of(
  tester.element(
    find.descendant(of: _handle(work), matching: find.byType(Icon)),
  ),
).hasPrimaryFocus;

Future<void> _key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

Future<TestGesture> _lift(WidgetTester tester, String work, Offset by) async {
  await tester.ensureVisible(_handle(work));
  await tester.pumpAndSettle();
  final finger = await tester.startGesture(tester.getCenter(_handle(work)));
  await tester.pump();
  for (var i = 0; i < 10; i++) {
    await finger.moveBy(by / 10);
    await tester.pump(const Duration(milliseconds: 16));
  }
  return finger;
}

List<String> _said(WidgetTester tester) => [
  for (final said in tester.takeAnnouncements()) said.message,
];

void main() {
  setUpAll(loadTiedFonts);

  group('dragging', () {
    for (final (count, work, y, sent) in [
      (10, 'j', 75.0, ('e9', null)),
      (18, 'r', 75.0, ('e17', null)),
      (18, 'a', 780.0, ('e0', 'e17')),
    ]) {
      testWidgets('$work of $count to the other end: the page follows', (
        tester,
      ) async {
        final playlists = _list(count);
        await _open(tester, playlists);
        final finger = await _lift(tester, work, const Offset(0, 10));
        // Held at the edge of the page, next to a bar of the app.
        await finger.moveTo(Offset(340, y));
        for (var i = 0; i < 500; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        await finger.up();
        await tester.pumpAndSettle();
        expect(playlists.moves, [sent]);
      });
    }

    testWidgets('one place down, sent once and said', (tester) async {
      final playlists = _list(3);
      await _open(tester, playlists);
      tester.takeAnnouncements();
      final finger = await _lift(tester, 'a', const Offset(0, 68));
      expect(_shown(tester, 3), 'bac');
      expect(playlists.moves, isEmpty);
      await finger.up();
      await tester.pumpAndSettle();
      expect(playlists.moves, [('e0', 'e1')]);
      expect(_said(tester), [fr.orderPosition('Film a', 2, 3)]);
      expect(_shown(tester, 3), 'bac');
    });

    testWidgets('back to its place: nothing is sent', (tester) async {
      final playlists = _list(3);
      await _open(tester, playlists);
      final finger = await _lift(tester, 'a', const Offset(0, 68));
      await finger.moveBy(const Offset(0, -68));
      await finger.up();
      await tester.pumpAndSettle();
      expect(playlists.moves, isEmpty);
      expect(_shown(tester, 3), 'abc');
    });

    testWidgets('rows of different heights: it lands where it is seen', (
      tester,
    ) async {
      const long =
          'Une très longue histoire de poubelles sentimentales et de '
          'chats qui parlent aux étoiles';
      final playlists = _list(3, names: const {'b': WorkTitles(title: long)});
      await _open(tester, playlists, size: const Size(320, 1400));
      final tall = tester.getSize(find.text(long)).height;
      expect(tall, greaterThan(60));
      // Less than half of the tall row: it does not pass it.
      var finger = await _lift(tester, 'a', Offset(0, tall / 2 - 8));
      await finger.up();
      await tester.pumpAndSettle();
      expect(playlists.moves, isEmpty);
      finger = await _lift(tester, 'a', Offset(0, tall));
      await finger.up();
      await tester.pumpAndSettle();
      expect(playlists.moves, [('e0', 'e1')]);
    });

    for (final (what, cancel) in [
      ('a call', (WidgetTester tester, TestGesture finger) => finger.cancel()),
      (
        'the background',
        (WidgetTester tester, TestGesture finger) async => tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.inactive),
      ),
      (
        'a second finger',
        (WidgetTester tester, TestGesture finger) async {
          final other = await tester.startGesture(
            const Offset(200, 80),
            pointer: 7,
          );
          await other.up();
        },
      ),
    ]) {
      testWidgets('$what puts the title back and sends nothing', (
        tester,
      ) async {
        final playlists = _list(3);
        await _open(tester, playlists);
        final finger = await _lift(tester, 'a', const Offset(0, 68));
        expect(_shown(tester, 3), 'bac');
        await cancel(tester, finger);
        await tester.pumpAndSettle();
        expect(_shown(tester, 3), 'abc');
        if (what != 'a call') await finger.up();
        await tester.pumpAndSettle();
        expect(playlists.moves, isEmpty);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      });
    }

    testWidgets('the rest of the row scrolls the page', (tester) async {
      final playlists = _list(10);
      await _open(tester, playlists);
      final before = tester.getTopLeft(find.text('Film a')).dy;
      await tester.drag(find.text('Film a'), const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('Film a')).dy, lessThan(before - 100));
      expect(playlists.moves, isEmpty);
    });

    testWidgets('someone else changes the list during a drag', (tester) async {
      final playlists = _list(3);
      await _open(tester, playlists);
      final finger = await _lift(tester, 'a', const Offset(0, 68));
      playlists.lists['r1']!.removeAt(1);
      await finger.up();
      await tester.pumpAndSettle();
      expect(playlists.moves, [('e0', 'e1')]);
      expect(find.text(fr.orderListChanged), findsOneWidget);
      expect(find.text(fr.loadErrorRetry), findsNothing);
      expect(find.text('Film b'), findsNothing);
    });
  });

  group('the sheet', () {
    for (final (work, move, order, sent) in [
      ('b', _up, 'bac', ('e1', null)),
      ('c', _up, 'acb', ('e2', 'e0')),
      ('c', _first, 'cab', ('e2', null)),
      ('a', _down, 'bac', ('e0', 'e1')),
      ('a', _last, 'bca', ('e0', 'e2')),
    ]) {
      testWidgets('${move.value} from $work', (tester) async {
        final playlists = _list(3);
        await _open(tester, playlists);
        await _choose(tester, work, move);
        expect(playlists.moves, [sent]);
        expect(_order(playlists), order);
        expect(_shown(tester, 3), order);
        expect(_focused(tester, work), isTrue);
      });
    }

    testWidgets('to the end of a long list: the page follows', (tester) async {
      await _open(tester, _list(12));
      await _choose(tester, 'a', _last);
      expect(_focused(tester, 'a'), isTrue);
      final handle = tester.getRect(_handle('a'));
      expect(handle.top, greaterThan(60));
      expect(handle.bottom, lessThan(797));
    });

    for (final (width, scale, columns) in [
      (390.0, 1.0, 2),
      (320.0, 1.3, 1),
      (390.0, 2.0, 1),
    ]) {
      testWidgets('the moves at $width, text x$scale', (tester) async {
        await _open(tester, _list(2), size: Size(width, 844), textScale: scale);
        await _press(tester, _handle('a'));
        final up = tester.getRect(find.byKey(_up));
        final first = tester.getRect(find.byKey(_first));
        expect(first.top == up.top ? 2 : 1, columns);
      });
    }

    testWidgets('words on two lines are in the middle', (tester) async {
      await _open(
        tester,
        _list(1)..add('r1', 'b', mine: true),
        size: const Size(320, 844),
        textScale: 2,
      );
      await _press(tester, _handle('b'));
      final words = tester.widget<Text>(find.text(fr.playlistWithdrawMine));
      expect(words.textAlign, TextAlign.center);
    });

    testWidgets('the moves that change nothing are off', (tester) async {
      await _open(tester, _list(2));
      bool on(Key key) =>
          tester.widget<ButtonStyleButton>(find.byKey(key)).enabled;
      await _press(tester, _handle('a'));
      expect(
        [on(_up), on(_first), on(_down), on(_last)],
        [false, false, true, true],
      );
      await _press(tester, find.text(fr.sheetClose));
      await _press(tester, _handle('b'));
      expect(
        [on(_up), on(_first), on(_down), on(_last)],
        [true, true, false, false],
      );
    });

    testWidgets('what the row could already do is still there', (tester) async {
      final playlists = _list(2)..add('r1', 'c', mine: true);
      await _open(tester, playlists);
      await _press(tester, _handle('c'));
      expect(find.byKey(const ValueKey('playlist-start')), findsOneWidget);
      await _press(tester, find.byKey(const ValueKey('playlist-withdraw')));
      expect(_order(playlists), 'ab');
    });

    testWidgets('a single title keeps its dots, or nothing', (tester) async {
      await _open(tester, _list(1));
      expect(_handle('a'), findsNothing);
      final playlists = FakePlaylists()..add('r1', 'a', mine: true);
      await _open(tester, playlists);
      expect(find.byIcon(Icons.more_horiz), findsOneWidget);
      await _press(tester, _handle('a'));
      expect(find.byKey(_up), findsNothing);
    });
  });

  group('the row', () {
    testWidgets('tapped anywhere, it opens the sheet', (tester) async {
      await _open(tester, _list(2));
      await _press(tester, find.text('Film a'));
      expect(find.byKey(_down), findsOneWidget);
    });

    testWidgets('is no button of its own, and Tab stops on the handle only', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _open(tester, _list(2));
      final row = tester.getSemantics(find.text('Film a'));
      expect(row.getSemanticsData().hasAction(SemanticsAction.tap), isFalse);
      expect(row.flagsCollection.isButton, isFalse);
      await _reach(tester, 'a');
      await _key(tester, LogicalKeyboardKey.tab);
      expect(_focused(tester, 'b'), isTrue);
      semantics.dispose();
    });

    testWidgets('with nothing to do, it does nothing', (tester) async {
      await _open(tester, _list(1));
      await _press(tester, find.text('Film a'));
      expect(find.text(fr.sheetClose), findsNothing);
    });

    testWidgets('with a mouse, the handle says its name', (tester) async {
      await _open(tester, _list(2));
      final mouse = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_handle('a')));
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(find.text(fr.orderHandle('Film a')), findsOneWidget);
    });

    testWidgets('held a moment, it can still be dragged', (tester) async {
      final playlists = _list(3);
      await _open(tester, playlists);
      final finger = await tester.startGesture(tester.getCenter(_handle('a')));
      await tester.pump(const Duration(seconds: 1));
      await finger.moveBy(const Offset(0, 30));
      await finger.moveBy(const Offset(0, 38));
      await tester.pump();
      await finger.up();
      await tester.pumpAndSettle();
      expect(playlists.moves, [('e0', 'e1')]);
    });
  });

  group('the keyboard', () {
    testWidgets('Space, arrows, Space', (tester) async {
      final playlists = _list(3);
      await _open(tester, playlists);
      await _reach(tester, 'c');
      tester.takeAnnouncements();
      await _key(tester, LogicalKeyboardKey.space);
      await _key(tester, LogicalKeyboardKey.arrowUp);
      await _key(tester, LogicalKeyboardKey.arrowUp);
      // Already first.
      await _key(tester, LogicalKeyboardKey.arrowUp);
      expect(_said(tester), [
        fr.orderPickedUp('Film c', 3, 3),
        for (final at in [2, 1, 1]) fr.orderPosition('Film c', at, 3),
      ]);
      expect(playlists.moves, isEmpty);
      await _key(tester, LogicalKeyboardKey.space);
      expect(playlists.moves, [('e2', null)]);
      expect(_shown(tester, 3), 'cab');
      expect(_focused(tester, 'c'), isTrue);
    });

    testWidgets('Enter drops too', (tester) async {
      final playlists = _list(3);
      await _open(tester, playlists);
      await _reach(tester, 'a');
      await _key(tester, LogicalKeyboardKey.space);
      await _key(tester, LogicalKeyboardKey.arrowDown);
      await _key(tester, LogicalKeyboardKey.enter);
      expect(playlists.moves, [('e0', 'e1')]);
      expect(find.byKey(_up), findsNothing);
    });

    testWidgets('Enter on a title that is not picked up opens the sheet', (
      tester,
    ) async {
      await _open(tester, _list(3));
      await _reach(tester, 'a');
      await _key(tester, LogicalKeyboardKey.enter);
      expect(find.byKey(_up), findsOneWidget);
    });

    testWidgets('Enter held after a drop does not open the sheet', (
      tester,
    ) async {
      await _open(tester, _list(3));
      await _reach(tester, 'a');
      await _key(tester, LogicalKeyboardKey.space);
      tester.takeAnnouncements();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byKey(_up), findsNothing);
      // Dropped where it was.
      expect(_said(tester), [fr.orderPosition('Film a', 1, 3)]);
    });

    testWidgets('Escape when the title has left the list meanwhile', (
      tester,
    ) async {
      final playlists = _list(3);
      await _open(tester, playlists);
      await _reach(tester, 'a');
      await _key(tester, LogicalKeyboardKey.space);
      playlists.lists['r1']!.removeAt(0);
      ProviderScope.containerOf(tester.element(_handle('a')))
          .read(readPlaylistAgainProvider)('r1');
      await tester.pumpAndSettle();
      expect(find.text('Film a'), findsOneWidget);
      await _key(tester, LogicalKeyboardKey.escape);
      expect(tester.takeException(), isNull);
      expect(find.text('Film a'), findsNothing);
    });

    testWidgets('someone who went on while it is sent stays there', (
      tester,
    ) async {
      final playlists = _list(3)..holds['move'] = Completer();
      await _open(tester, playlists);
      await _reach(tester, 'a');
      await _key(tester, LogicalKeyboardKey.space);
      await _key(tester, LogicalKeyboardKey.arrowDown);
      await _key(tester, LogicalKeyboardKey.space);
      await _key(tester, LogicalKeyboardKey.tab);
      expect(_focused(tester, 'c'), isTrue);
      playlists.holds['move']!.complete();
      await tester.pumpAndSettle();
      expect(_focused(tester, 'c'), isTrue);
    });

    testWidgets('arrows alone move nothing', (tester) async {
      final playlists = _list(3);
      await _open(tester, playlists);
      await _reach(tester, 'b');
      await _key(tester, LogicalKeyboardKey.arrowDown);
      expect(_shown(tester, 3), 'abc');
      expect(playlists.moves, isEmpty);
    });

    for (final key in [LogicalKeyboardKey.escape, LogicalKeyboardKey.tab]) {
      testWidgets('${key.keyLabel} puts it back', (tester) async {
        final playlists = _list(3);
        await _open(tester, playlists);
        await _reach(tester, 'a');
        await _key(tester, LogicalKeyboardKey.space);
        await _key(tester, LogicalKeyboardKey.arrowDown);
        expect(_shown(tester, 3), 'bac');
        await _key(tester, key);
        expect(_shown(tester, 3), 'abc');
        expect(playlists.moves, isEmpty);
        expect(_focused(tester, 'a'), key == LogicalKeyboardKey.escape);
      });
    }
  });

  group('a screen reader', () {
    for (final language in AppLanguage.values) {
      testWidgets('$language: the four actions, once each', (tester) async {
        final labels = l10nOf(language);
        final semantics = tester.ensureSemantics();
        final playlists = _list(3);
        await _open(tester, playlists, language: language);
        List<String> actions() {
          final found = <String>[];
          bool visit(SemanticsNode node) {
            for (final id
                in node.getSemanticsData().customSemanticsActionIds ??
                    const <int>[]) {
              final label = CustomSemanticsAction.getAction(id)!.label;
              if (label != null) found.add(label);
            }
            node.visitChildren(visit);
            return true;
          }

          visit(
            tester
                .binding
                .renderViews
                .single
                .owner!
                .semanticsOwner!
                .rootSemanticsNode!,
          );
          return found..sort();
        }

        // The first row cannot go up, nor the last one down.
        expect(
          actions(),
          [
            labels.orderUp,
            labels.orderUp,
            labels.orderFirst,
            labels.orderFirst,
            labels.orderDown,
            labels.orderDown,
            labels.orderLast,
            labels.orderLast,
          ]..sort(),
        );
        expect(
          find.bySemanticsLabel(labels.orderHandle('Film a')),
          findsOneWidget,
        );
        for (final (label, work, order) in [
          (labels.orderLast, 'a', 'bca'),
          (labels.orderFirst, 'c', 'cba'),
          (labels.orderDown, 'c', 'bca'),
          (labels.orderUp, 'a', 'bac'),
        ]) {
          tester.semantics.customAction(
            find.semantics.byLabel(RegExp('Film $work\n')),
            CustomSemanticsAction(label: label),
          );
          await tester.pumpAndSettle();
          expect(_order(playlists), order);
        }
        semantics.dispose();
      });

      testWidgets('$language: the buttons of the sheet', (tester) async {
        final labels = l10nOf(language);
        final semantics = tester.ensureSemantics();
        final playlists = _list(3);
        await _open(tester, playlists, language: language);
        for (final (label, order) in [
          (labels.orderLast, 'bca'),
          (labels.orderUp, 'bac'),
          (labels.orderFirst, 'abc'),
          (labels.orderDown, 'bac'),
        ]) {
          tester.semantics.tap(
            // It has options too once another title is the one to start.
            find.semantics.byLabel(RegExp(r': Film a$')),
          );
          await tester.pumpAndSettle();
          tester.semantics.tap(find.semantics.byLabel(label));
          await tester.pumpAndSettle();
          expect(_order(playlists), order);
          final handle = tester.getSemantics(_handle('a'));
          expect(handle.flagsCollection.isFocused, ui.Tristate.isTrue);
        }
        semantics.dispose();
      });
    }

    testWidgets('the name says when there is more than moves', (tester) async {
      final semantics = tester.ensureSemantics();
      await _open(tester, _list(1)..add('r1', 'b', mine: true));
      expect(find.bySemanticsLabel(fr.orderHandle('Film a')), findsOneWidget);
      expect(
        find.bySemanticsLabel(fr.orderHandleOptions('Film b')),
        findsOneWidget,
      );
      semantics.dispose();
    });
  });

  group('when it is not done', () {
    testWidgets('not reached: the order comes back, then it is tried again', (
      tester,
    ) async {
      final playlists = _list(3)..failures['move'] = _offline;
      await _open(tester, playlists);
      tester.takeAnnouncements();
      await _choose(tester, 'c', _first);
      expect(_shown(tester, 3), 'abc');
      expect(find.text(fr.orderNotChanged), findsOneWidget);
      // Never said to be where it is not.
      expect(_said(tester), isEmpty);
      playlists.failures.clear();
      await _press(tester, find.text(fr.loadErrorRetry));
      expect(playlists.moves, [('e2', null), ('e2', null)]);
      expect(_shown(tester, 3), 'cab');
      expect(find.text(fr.orderNotChanged), findsNothing);
    });

    testWidgets('a lost answer: the title is in its place, no error', (
      tester,
    ) async {
      final playlists = _list(3)..holds['move'] = Completer();
      await _open(tester, playlists);
      await _press(tester, _handle('c'));
      await tester.tap(find.byKey(_first));
      await tester.pump(const Duration(milliseconds: 600));
      // Shown before the answer.
      await tester.pump(const Duration(milliseconds: 600));
      expect(_shown(tester, 3), 'cab');
      playlists
        ..place('r1', 'e2', null)
        ..failures['move'] = _offline
        ..holds['move']!.complete();
      await tester.pumpAndSettle();
      expect(find.text(fr.orderNotChanged), findsNothing);
      expect(_shown(tester, 3), 'cab');
    });

    testWidgets('the title itself has left', (tester) async {
      final playlists = _list(3);
      await _open(tester, playlists);
      await _press(tester, _handle('c'));
      playlists.lists['r1']!.removeLast();
      await _press(tester, find.byKey(_first));
      expect(find.text(fr.playlistNotPossible), findsOneWidget);
      expect(find.text(fr.loadErrorRetry), findsNothing);
      expect(find.text('Film c'), findsNothing);
    });

    testWidgets('one at a time', (tester) async {
      final playlists = _list(3)..holds['move'] = Completer();
      await _open(tester, playlists);
      await _press(tester, _handle('c'));
      await tester.tap(find.byKey(_first));
      await tester.pumpAndSettle();
      tester.takeAnnouncements();
      final finger = await _lift(tester, 'c', const Offset(0, 68));
      expect(_said(tester), [fr.playlistSending]);
      expect(_shown(tester, 3), 'cab');
      await finger.up();
      await tester.tap(_handle('a'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byKey(_first), findsNothing);
      expect(playlists.moves, hasLength(1));
      playlists.holds['move']!.complete();
      await tester.pumpAndSettle();
      expect(_shown(tester, 3), 'cab');
    });

    testWidgets('leaving the page while dragging', (tester) async {
      final playlists = _list(3);
      await _open(tester, playlists);
      final finger = await _lift(tester, 'a', const Offset(0, 68));
      GoRouter.of(tester.element(_handle('a'))).go('/rooms');
      await tester.pumpAndSettle();
      await finger.up();
      expect(tester.takeException(), isNull);
      expect(playlists.moves, isEmpty);
    });

    testWidgets('leaving the page while it is sent', (tester) async {
      final playlists = _list(3)..holds['move'] = Completer();
      await _open(tester, playlists);
      await _press(tester, _handle('c'));
      await tester.tap(find.byKey(_first));
      await tester.pump(const Duration(seconds: 1));
      GoRouter.of(tester.element(_handle('a'))).go('/rooms');
      await tester.pumpAndSettle();
      playlists.holds['move']!.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('reduced motion: at its place at once', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await _open(tester, _list(3));
    await _reach(tester, 'a');
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    final a = tester.getTopLeft(find.text('Film a')).dy;
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.getTopLeft(find.text('Film a')).dy, a);
    expect(_shown(tester, 3), 'bac');
  });

  for (final size in const [Size(320, 640), Size(1280, 800)]) {
    for (final mode in AppearanceMode.values) {
      testWidgets('$mode at ${size.width}: large text', (tester) async {
        final playlists = _list(3);
        await _open(tester, playlists, size: size, textScale: 2, mode: mode);
        await tester.ensureVisible(_handle('b'));
        expect(tester.getSize(_handle('b')).shortestSide, greaterThan(47));
        await _choose(tester, 'b', _last);
        expect(_order(playlists), 'acb');
        expect(tester.takeException(), isNull);
      });
    }
  }
}
