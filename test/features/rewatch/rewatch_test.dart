import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/my_list_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/rewatch/rewatch_provider.dart';
import 'package:tied/data/work_repository.dart' show WorkTitles;
import 'package:tied/session/session_gate.dart';
import 'package:tied/theme/tied_tokens.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';
import '../../support/readable.dart';
import '../../support/touch.dart';
import '../my_list/my_list_support.dart';

final _fr = l10nOf(AppLanguage.fr);
final _title = AppPaths.title(Fx.haikyu);
final _pin = find.byKey(const ValueKey('rewatch-pin'));
final _tab = find.byKey(const ValueKey('list-pins'));
const _offline = DataFailure(FailureKind.offline);

Finder _key(String name) => find.byKey(ValueKey(name));

/// Whether the pin says it is on, as a screen reader hears it.
bool _on(WidgetTester tester) =>
    tester.getSemantics(_pin).flagsCollection.isToggled == Tristate.isTrue;

List<String> _rows(WidgetTester tester) {
  final found = find.byWidgetPredicate(
    (w) => switch (w.key) {
      ValueKey<String>(:final value) => value.startsWith('pin-row-'),
      _ => false,
    },
  );
  final all = [
    for (final e in found.evaluate())
      (
        at: tester.getTopLeft(find.byWidget(e.widget)).dy,
        id: (e.widget.key! as ValueKey<String>).value.substring(8),
      ),
  ]..sort((a, b) => a.at.compareTo(b.at));
  return [for (final row in all) row.id];
}

List<String> said(WidgetTester tester) => [
  for (final one in tester.takeAnnouncements()) one.message,
];

String? _focused() => FocusManager.instance.primaryFocus?.debugLabel;

void main() {
  setUpAll(loadTiedFonts);

  late FakeList server;
  late FakePins pins;
  setUp(() {
    server = FakeList();
    pins = FakePins(server);
  });

  Future<void> open(
    WidgetTester tester, {
    String? at,
    bool shown = true,
    Size size = const Size(390, 844),
    double textScale = 1,
    AppLanguage language = AppLanguage.fr,
    MemorySessionGate? gate,
  }) => pumpApp(
    tester,
    language: language,
    location: at ?? _title,
    size: size,
    textScale: textScale,
    destinations: null,
    session: gate ?? MemorySessionGate(Fx.phil),
    overrides: [
      playlistShownProvider.overrideWithValue(shown),
      myListRepositoryProvider.overrideWithValue(server),
      historyRepositoryProvider.overrideWithValue(FakeNames(server)),
      rewatchRepositoryProvider.overrideWithValue(pins),
    ],
  );

  Future<void> press(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.pumpAndSettle();
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  group('on the page of a title', () {
    for (final status in [null, ...ListStatus.values]) {
      testWidgets('pins and unpins, ${status?.name ?? 'not in the list'}', (
        tester,
      ) async {
        if (status != null) server.put(Fx.haikyu, 'Haikyu!!', status);
        final before = {...server.rows};
        await open(tester);
        expect(find.text('À revoir').hitTestable(), findsOneWidget);
        expect(_on(tester), isFalse);
        await press(tester, _pin);
        expect(pins.held, {Fx.haikyu});
        expect(_on(tester), isTrue);
        await press(tester, _pin);
        expect(pins.held, isEmpty);
        expect(_on(tester), isFalse);
        expect(server.rows, before);
      });
    }

    testWidgets('pinned already: it is filled', (tester) async {
      pins.held.add(Fx.haikyu);
      await open(tester);
      expect(_on(tester), isTrue);
      expect(tester.getSemantics(_pin).label, 'À revoir');
    });

    testWidgets('not pinned: the page says so, and another press pins it', (
      tester,
    ) async {
      await open(tester);
      server.failures['pin'] = _offline;
      await press(tester, _pin);
      expect(find.text(_fr.rewatchNotPinned).hitTestable(), findsOneWidget);
      expect(_on(tester), isFalse);
      server.failures.clear();
      await press(tester, _pin);
      expect(find.text(_fr.rewatchNotPinned), findsNothing);
      expect(_on(tester), isTrue);
    });

    testWidgets('not unpinned: it stays filled', (tester) async {
      pins.held.add(Fx.haikyu);
      await open(tester);
      server.failures['unpin'] = _offline;
      await press(tester, _pin);
      expect(find.text(_fr.rewatchStillPinned), findsOneWidget);
      expect(_on(tester), isTrue);
    });

    testWidgets('only the answer is lost: it is pinned, and sent once', (
      tester,
    ) async {
      await open(tester);
      server
        ..failures['pin'] = _offline
        ..lost.add('pin');
      await press(tester, _pin);
      expect(server.count('pin'), 1);
      expect(_on(tester), isTrue);
      expect(find.text(_fr.rewatchNotPinned), findsNothing);
    });

    testWidgets('pressed twice in a row: ends on the last thing asked', (
      tester,
    ) async {
      await open(tester);
      final hold = server.holds['pin'] = Completer();
      await tester.tap(_pin);
      await tester.pump();
      expect(_on(tester), isTrue);
      await tester.tap(_pin);
      await tester.pump();
      expect(_on(tester), isFalse);
      // One at a time.
      expect(server.count('unpin'), 0);
      hold.complete();
      await tester.pumpAndSettle();
      expect(pins.held, isEmpty);
      expect(_on(tester), isFalse);
    });

    testWidgets('pressed twice, the first fails: only the last one counts', (
      tester,
    ) async {
      await open(tester);
      server.failures['pin'] = _offline;
      final hold = server.holds['pin'] = Completer();
      final second = server.holds['unpin'] = Completer();
      await tester.tap(_pin);
      await tester.pump();
      await tester.tap(_pin);
      await tester.pump();
      hold.complete();
      await tester.pumpAndSettle();
      // The second one is under way: the first says nothing.
      expect(server.count('unpin'), 1);
      expect(find.text(_fr.rewatchNotPinned), findsNothing);
      second.complete();
      await tester.pumpAndSettle();
      expect(_on(tester), isFalse);
      expect(find.text(_fr.rewatchNotPinned), findsNothing);
    });

    testWidgets('the pins cannot be read: the page is there, a press pins', (
      tester,
    ) async {
      server.failures['pins'] = _offline;
      await open(tester);
      expect(_on(tester), isFalse);
      await press(tester, _pin);
      expect(pins.held, {Fx.haikyu});
      expect(_on(tester), isTrue);
    });

    testWidgets('the session has ended: the pin leads to the sign-in', (
      tester,
    ) async {
      await open(tester);
      server.failures['pin'] = const DataFailure(FailureKind.authExpired);
      await press(tester, _pin);
      expect(
        find.descendant(of: _pin, matching: find.text(_fr.errorSignInAgain)),
        findsOneWidget,
      );
    });

    testWidgets('a failure is told after the pin has scrolled away', (
      tester,
    ) async {
      await open(tester, size: const Size(320, 844), textScale: 2);
      server.failures['pin'] = _offline;
      final hold = server.holds['pin'] = Completer();
      await tester.tap(_pin);
      await tester.pump();
      final page = tester.state<ScrollableState>(
        find.ancestor(of: _pin, matching: find.byType(Scrollable)).first,
      );
      // Its length is known little by little.
      for (var i = 0; i < 3; i++) {
        page.position.jumpTo(page.position.maxScrollExtent);
        await tester.pumpAndSettle();
      }
      // Further than what the list keeps built.
      expect(page.position.pixels, greaterThan(650));
      hold.complete();
      await tester.pumpAndSettle();
      expect(find.text(_fr.rewatchNotPinned), findsOneWidget);
    });

    testWidgets('pinned on another device: seen on the way back to the app', (
      tester,
    ) async {
      await open(tester);
      pins.held.add(Fx.haikyu);
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(_on(tester), isTrue);
    });

    testWidgets('not known yet: neither on nor off', (tester) async {
      server.failures['pins'] = _offline;
      await open(tester);
      expect(
        tester.getSemantics(_pin).flagsCollection.isToggled,
        Tristate.none,
      );
    });

    testWidgets('with the keyboard', (tester) async {
      await open(tester);
      for (var i = 0; i < 12; i++) {
        final at = FocusManager.instance.primaryFocus?.context;
        if (at != null &&
            find
                .ancestor(of: find.byWidget(at.widget), matching: _pin)
                .evaluate()
                .isNotEmpty) {
          break;
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(pins.held, {Fx.haikyu});
    });
  });

  group('another person', () {
    testWidgets('never sees the pin of the one before, during a read', (
      tester,
    ) async {
      pins.held.add(Fx.haikyu);
      final gate = MemorySessionGate(Fx.phil);
      final hold = server.holds['pins'] = Completer();
      await open(tester, gate: gate);
      gate.signOut();
      await tester.pumpAndSettle();
      pins.held.clear();
      server.holds.clear();
      gate.signIn(Fx.lina);
      await tester.pumpAndSettle();
      // The answer meant for Phil comes now.
      pins.held.add(Fx.haikyu);
      hold.complete();
      await tester.pumpAndSettle();
      expect(location(tester), _title);
      expect(_on(tester), isFalse);
    });

    testWidgets('a write that waits is never sent for them', (tester) async {
      final gate = MemorySessionGate(Fx.phil);
      await open(tester, gate: gate);
      final hold = server.holds['pin'] = Completer();
      await tester.tap(_pin);
      await tester.pump();
      await tester.tap(_pin);
      await tester.pump();
      // At once, before any page is rebuilt.
      gate.signIn(Fx.lina);
      hold.complete();
      await tester.pumpAndSettle();
      expect(server.count('unpin'), 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the pins read after a lost answer are not shown to them', (
      tester,
    ) async {
      final gate = MemorySessionGate(Fx.phil);
      await open(tester, gate: gate);
      server
        ..failures['pin'] = _offline
        ..lost.add('pin');
      final hold = server.holds['pin'] = Completer();
      await tester.tap(_pin);
      await tester.pump();
      final read = server.count('pins');
      gate.signIn(Fx.lina);
      hold.complete();
      await tester.idle();
      // Nothing is read in the name of the next person to settle it.
      expect(server.count('pins'), read);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  test('the person changes while the pins are read after a failure: what was '
      'read is not kept (#53)', () async {
    final gate = MemorySessionGate(Fx.phil);
    final container = ProviderContainer(
      overrides: [
        sessionGateProvider.overrideWithValue(gate),
        rewatchRepositoryProvider.overrideWithValue(pins),
      ],
    );
    addTearDown(container.dispose);
    container.listen(rewatchProvider, (_, _) {});
    expect(await container.read(rewatchProvider.future), isEmpty);
    server
      ..failures['pin'] = _offline
      ..lost.add('pin');
    final hold = server.holds['pins'] = Completer();
    final outcome = expectLater(
      container.read(rewatchProvider.notifier).set(Fx.haikyu, pinned: true),
      throwsA(_offline),
    );
    await pumpEventQueue();
    expect(server.count('pins'), 2, reason: 'being read again');
    gate.signIn(Fx.lina);
    hold.complete();
    await outcome;
    expect(container.read(rewatchProvider).value, isEmpty);
  });

  group('in "Ma liste"', () {
    setUp(() {
      server
        ..put(Fx.haikyu, 'Haikyu!!', ListStatus.watching, seen: 6)
        ..put('film', 'Your Name.', ListStatus.completed, film: true);
      server.names['elite'] = (
        titles: const WorkTitles(title: 'Élite'),
        film: false,
        airing: false,
      );
      pins.held.addAll([Fx.haikyu, 'gone', 'film', 'elite']);
    });
    Future<void> list(
      WidgetTester tester, {
      Size size = const Size(390, 844),
      double textScale = 1,
      AppLanguage language = AppLanguage.fr,
    }) => open(
      tester,
      at: AppPaths.myList,
      size: size,
      textScale: textScale,
      language: language,
    );

    testWidgets('opens on a status; the tab has its count, then the titles '
        'by name, without progress', (tester) async {
      await list(tester);
      expect(_rows(tester), isEmpty);
      expect(find.bySemanticsLabel('À revoir, 4'), findsOneWidget);
      // On its own line, under the statuses.
      expect(
        tester.getTopLeft(_tab).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(_key('list-dropped')).dy),
      );
      await press(tester, _tab);
      expect(_rows(tester), ['elite', Fx.haikyu, 'film', 'gone']);
      expect(find.text('Titre indisponible'), findsOneWidget);
      expect(find.textContaining(' sur '), findsNothing);
      expect(_key('list-row-${Fx.haikyu}'), findsNothing);
      // What Tied erased opens nothing.
      expect(_key('pin-open-gone'), findsNothing);
      expect(_key('pin-open-elite'), findsOneWidget);
      await press(tester, _key('list-watching'));
      expect(_rows(tester), isEmpty);
      expect(_key('list-row-${Fx.haikyu}'), findsOneWidget);
    });

    testWidgets('a title opens its page', (tester) async {
      await list(tester);
      await press(tester, _tab);
      await press(tester, _key('pin-open-${Fx.haikyu}'));
      expect(location(tester), _title);
      expect(_on(tester), isTrue);
    });

    testWidgets('unpinned on its page: gone on the way back', (tester) async {
      await list(tester);
      await press(tester, _tab);
      await press(tester, _key('pin-open-${Fx.haikyu}'));
      await press(tester, _pin);
      await press(tester, nav('myList'));
      expect(_rows(tester), ['elite', 'film', 'gone']);
    });

    testWidgets('taken out, then undone', (tester) async {
      await list(tester);
      await press(tester, _tab);
      await press(tester, _key('pin-remove-${Fx.haikyu}'));
      expect(pins.held, isNot(contains(Fx.haikyu)));
      expect(_rows(tester), ['elite', 'film', 'gone']);
      expect(find.text(_fr.rewatchRemoved('Haikyu!!')), findsOneWidget);
      // Its status is another matter.
      expect(server.rows[Fx.haikyu]?.status, ListStatus.watching);
      // The next title has the focus.
      expect(_focused(), 'list-row');
      await press(tester, _key('list-message-action'));
      expect(server.count('pin'), 1);
      expect(_rows(tester), ['elite', Fx.haikyu, 'film', 'gone']);
      expect(_key('list-message'), findsNothing);
    });

    for (final (size, scale) in [
      (const Size(390, 844), 1.0),
      (const Size(320, 1100), 2.0),
    ]) {
      testWidgets('the words and the button of the bar, text × $scale', (
        tester,
      ) async {
        await list(tester, size: size, textScale: scale);
        await press(tester, _tab);
        await press(tester, _key('pin-remove-elite'));
        Finder inBar(Finder matching) =>
            find.descendant(of: _key('list-message'), matching: matching);
        final bar = tester.getRect(_key('list-message'));
        final words = tester.getRect(inBar(find.byType(Text)).first);
        final button = tester.getRect(inBar(find.text(_fr.listUndo)));
        if (scale == 1) {
          // Beside the words, even when they take two lines.
          expect(button.left, greaterThan(words.right));
          expect(
            button.center.dy,
            moreOrLessEquals(words.center.dy, epsilon: 1),
          );
        } else {
          expect(button.top, greaterThanOrEqualTo(words.bottom));
          expect(button.left, words.left);
        }
        expect(
          words.top - bar.top,
          greaterThanOrEqualTo(TiedSpacing.sm),
          reason: 'not against the edge',
        );
      });
    }

    testWidgets('taken out: the page stays still when the next one is already '
        'on screen, and goes to it when it is not', (tester) async {
      for (var i = 0; i < 12; i++) {
        server.names['z$i'] = (
          titles: WorkTitles(title: 'Z${10 + i}'),
          film: false,
          airing: false,
        );
        pins.held.add('z$i');
      }
      await list(tester);
      await press(tester, _tab);
      final page = tester
          .state<ScrollableState>(
            find.ancestor(of: _tab, matching: find.byType(Scrollable)).first,
          )
          .position;
      // Something to keep: neither end of the page.
      page.jumpTo(60);
      await tester.pumpAndSettle();
      await tester.tap(_key('pin-remove-elite'));
      await tester.pumpAndSettle();
      expect(pins.held, isNot(contains('elite')));
      expect(_focused(), 'list-row');
      expect(page.pixels, 60);

      // Under the edge of the list once the bar is there.
      await tester.tap(_key('list-message-action'));
      await tester.pumpAndSettle();
      expect(page.pixels, 60);
      page.jumpTo(700);
      await tester.pumpAndSettle();
      final last = find
          .byWidgetPredicate(
            (w) => switch (w.key) {
              ValueKey<String>(:final value) => value.startsWith('pin-remove-'),
              _ => false,
            },
          )
          .hitTestable()
          .last;
      await tester.tap(last);
      await tester.pumpAndSettle();
      final row = FocusManager.instance.primaryFocus!.rect;
      final bar = tester.getRect(_key('list-message'));
      expect(row.bottom, lessThanOrEqualTo(bar.top));
      expect(page.pixels, greaterThan(700));
    });

    testWidgets('what Tied erased can be taken out', (tester) async {
      await list(tester);
      await press(tester, _tab);
      await press(tester, _key('pin-remove-gone'));
      expect(_rows(tester), ['elite', Fx.haikyu, 'film']);
      expect(
        find.text(_fr.rewatchRemoved('Titre indisponible')),
        findsOneWidget,
      );
    });

    testWidgets('not taken out: it stays, with the way to try again', (
      tester,
    ) async {
      await list(tester);
      await press(tester, _tab);
      server.failures['unpin'] = _offline;
      await press(tester, _key('pin-remove-film'));
      expect(find.text(_fr.listNotRemoved), findsOneWidget);
      expect(_rows(tester), contains('film'));
      server.failures.clear();
      await press(tester, _key('list-message-action'));
      expect(_rows(tester), isNot(contains('film')));
      expect(find.text(_fr.rewatchRemoved('Your Name.')), findsOneWidget);
    });

    testWidgets('it says that it works, sends once, and the button to try '
        'again keeps the focus', (tester) async {
      await list(tester);
      await press(tester, _tab);
      server.failures['unpin'] = _offline;
      final hold = server.holds['unpin'] = Completer();
      await tester.tap(_key('pin-remove-film'));
      await tester.pump();
      expect(find.text(_fr.sessionSaving), findsOneWidget);
      await tester.tap(_key('pin-remove-film'));
      await tester.pump();
      hold.complete();
      await tester.pumpAndSettle();
      expect(server.count('unpin'), 1);
      final again = find.descendant(
        of: _key('list-message-action'),
        matching: find.text(_fr.loadErrorRetry),
      );
      Focus.of(tester.element(again)).requestFocus();
      await tester.pump();
      final held = FocusManager.instance.primaryFocus;
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(server.count('unpin'), 2);
      expect(FocusManager.instance.primaryFocus, same(held));
    });

    testWidgets('an undo whose answer is lost is done all the same', (
      tester,
    ) async {
      await list(tester);
      await press(tester, _tab);
      await press(tester, _key('pin-remove-film'));
      server
        ..failures['pin'] = _offline
        ..lost.add('pin');
      await press(tester, _key('list-message-action'));
      expect(_rows(tester), contains('film'));
      expect(_key('list-message'), findsNothing);
    });

    testWidgets('an undo that failed can be tried again', (tester) async {
      await list(tester);
      await press(tester, _tab);
      await press(tester, _key('pin-remove-film'));
      server.failures['pin'] = _offline;
      await press(tester, _key('list-message-action'));
      expect(find.text(_fr.listNotPutBack), findsOneWidget);
      server.failures.clear();
      await press(tester, _key('list-message-action'));
      expect(_rows(tester), contains('film'));
    });

    testWidgets('the last one taken out: nothing to rewatch', (tester) async {
      pins.held
        ..clear()
        ..add('film');
      await list(tester);
      await press(tester, _tab);
      await press(tester, _key('pin-remove-film'));
      expect(find.bySemanticsLabel(_fr.rewatchNone), findsOneWidget);
      expect(find.bySemanticsLabel('À revoir, 0'), findsOneWidget);
      expect(_focused(), 'list-head');
    });

    testWidgets('the pins cannot be read: the rest of the list is there', (
      tester,
    ) async {
      server.failures['pins'] = _offline;
      await list(tester);
      expect(_key('list-row-${Fx.haikyu}'), findsOneWidget);
      expect(find.bySemanticsLabel('À revoir'), findsOneWidget);
      tester.takeAnnouncements();
      await press(tester, _tab);
      expect(find.bySemanticsLabel(_fr.rewatchUnavailable), findsOneWidget);
      expect(said(tester), [_fr.rewatchUnavailable]);
      server.failures.clear();
      await press(tester, _key('list-main'));
      expect(_rows(tester), hasLength(4));
      expect(find.bySemanticsLabel('À revoir, 4'), findsOneWidget);
    });

    testWidgets('read before, not any more: the titles stay, and it says so', (
      tester,
    ) async {
      await list(tester);
      await press(tester, _tab);
      server.failures['pins'] = server.failures['entries'] = _offline;
      await press(tester, nav('rooms'));
      tester.takeAnnouncements();
      await press(tester, nav('myList'));
      // The last one is under the edge of the window.
      expect(_rows(tester), containsAll(['elite', Fx.haikyu, 'film']));
      expect(said(tester), [_fr.homeStale]);
      expect(_key('list-stale-action'), findsOneWidget);
    });

    testWidgets('no title in the list: opens on the pins', (tester) async {
      server.rows.clear();
      await list(tester);
      expect(_rows(tester), ['elite', Fx.haikyu, 'film', 'gone']);
    });

    testWidgets('no title and no pin: the empty list', (tester) async {
      server.rows.clear();
      pins.held.clear();
      await list(tester);
      expect(find.bySemanticsLabel(_fr.listEmpty), findsOneWidget);
      expect(_tab, findsNothing);
    });

    testWidgets('no title, and pins that cannot be read: not an empty list', (
      tester,
    ) async {
      server.rows.clear();
      server.failures['pins'] = _offline;
      await list(tester);
      expect(find.bySemanticsLabel(_fr.listEmpty), findsNothing);
      expect(find.bySemanticsLabel(_fr.rewatchUnavailable), findsOneWidget);
      expect(said(tester), [_fr.rewatchUnavailable]);
    });

    testWidgets('pinned elsewhere, then the names fail: no endless wait', (
      tester,
    ) async {
      pins.held.clear();
      await list(tester);
      await press(tester, _tab);
      pins.held.add('film');
      server.failures['works'] = _offline;
      await press(tester, nav('rooms'));
      await press(tester, nav('myList'));
      expect(find.bySemanticsLabel(_fr.rewatchUnavailable), findsOneWidget);
      expect(find.text(_fr.loadingLabel), findsNothing);
    });

    testWidgets('the tab is in the same stop as the statuses', (tester) async {
      await list(tester);
      await press(tester, _tab);
      await tester.tap(_key('list-completed'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      while (!(_focused() ?? '').startsWith('choice-')) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(_focused(), 'choice-3');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(_focused(), 'choice-5');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(_rows(tester), hasLength(4));
    });

    for (final language in AppLanguage.values) {
      for (final (width, scale) in [
        (320.0, 1.0),
        (320.0, 2.0),
        (390.0, 1.0),
        (1280.0, 1.0),
        (1280.0, 2.0),
      ]) {
        testWidgets('everything fits, ${language.name} $width × $scale', (
          tester,
        ) async {
          final l10n = l10nOf(language);
          // The rows near the screen only are built.
          final size = Size(width, scale == 2 ? 1800 : 844);
          await list(tester, language: language, size: size, textScale: scale);
          await press(tester, _tab);
          await press(tester, _key('pin-remove-film'));
          expect(
            find.text(l10n.rewatchRemoved('Your Name.')).hitTestable(),
            findsOneWidget,
          );
          expect(touchProblems(tester), isEmpty);
          expect(await readingProblems(tester), isEmpty);
          await press(tester, _key('pin-open-${Fx.haikyu}'));
          server.failures['unpin'] = _offline;
          await press(tester, _pin);
          expect(find.text(l10n.rewatchStillPinned), findsOneWidget);
          // Tall: a season cut by the edge of the list cannot be measured.
          tester.view.physicalSize = Size(width, 3000);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(touchProblems(tester), isEmpty);
          expect(await readingProblems(tester), isEmpty);
        });
      }
    }
  });

  testWidgets('the playlist is off: no pin, and nothing is read', (
    tester,
  ) async {
    await open(tester, shown: false);
    expect(_pin, findsNothing);
    expect(server.calls, isEmpty);
  });

  test('"Tes données" names the pins, kept and erased', () {
    final en = l10nOf(AppLanguage.en);
    for (final text in [_fr.privacyKeep, _fr.privacyLeave]) {
      expect(text.replaceAll('\u00a0', ' '), contains('« À revoir »'));
    }
    for (final text in [en.privacyKeep, en.privacyLeave]) {
      expect(text.replaceAll('\u00a0', ' '), contains('“To rewatch”'));
    }
  });
}
