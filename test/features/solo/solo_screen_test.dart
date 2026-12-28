import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/components/tied_knot.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/theme/tied_focus_ring.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import 'solo_support.dart';

Finder key(String name) => find.byKey(ValueKey(name));
final confirm = key('solo-confirm');

/// Episode [n] of the season on screen.
Finder cell(int n) => key('episode-$n');

void main() {
  setUpAll(loadTiedFonts);

  Future<void> open(
    WidgetTester tester,
    FakeSolo solo, {
    FakeWorks? works,
    String query = '',
    AppLanguage language = AppLanguage.fr,
    Size size = const Size(390, 844),
    double textScale = 1,
    bool playlist = true,
    bool settle = true,
  }) => pumpApp(
    tester,
    language: language,
    location: '/titles/w1/watched$query',
    size: size,
    textScale: textScale,
    settle: settle,
    overrides: [
      playlistShownProvider.overrideWithValue(playlist),
      workRepositoryProvider.overrideWithValue(works ?? FakeWorks([25])),
      soloRepositoryProvider.overrideWithValue(solo),
    ],
  );

  /// Words of a button, whatever is around them.
  Finder says(Finder button, String words) =>
      find.descendant(of: button, matching: find.text(words));

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  String? onRibbon(WidgetTester tester) =>
      tester.widget<TiedKnot>(find.byType(TiedKnot)).pose.value.word;

  testWidgets('the next episode, then up to the one touched', (tester) async {
    final solo = FakeSolo(alone: [1, 2, 3, 4, 5]);
    await open(tester, solo);
    expect(find.text('Pour toi seulement'), findsOneWidget);
    expect(find.text('Saison 1'), findsOneWidget);
    expect(key('solo-previous'), findsNothing, reason: 'one season');
    expect(says(confirm, 'Confirmer l’épisode 6'), findsOneWidget);
    expect(solo.sent, isEmpty, reason: 'nothing before Confirm');
    await tap(tester, cell(9));
    expect(says(key('solo-from'), 'Du 6'), findsOneWidget);
    expect(says(key('solo-to'), 'Au 9'), findsOneWidget);
    expect(onRibbon(tester), '6 À 9');
    await tap(tester, confirm);
    expect(solo.sent.single.episodes, {'6', '7', '8', '9'});
    expect(solo.cycles, [null], reason: 'from a title, no room gap (#24)');
    expect(find.text('C’EST NOTÉ'), findsOneWidget);
    expect(find.text('Show 6 à 9'), findsOneWidget);
    expect(find.text('ENSUITE · ÉPISODE 10'), findsOneWidget);
    expect(find.text('Pour toi seulement'), findsOneWidget);
    await tap(tester, confirm);
    expect(location(tester), '/titles/w1');
  });

  testWidgets('the start moves too, once asked for', (tester) async {
    await open(tester, FakeSolo(alone: [1, 2, 3, 4, 5]));
    await tap(tester, cell(9));
    await tap(tester, key('solo-from'));
    await tap(tester, cell(8));
    expect(says(confirm, 'Confirmer 8 à 9'), findsOneWidget);
    await tap(tester, cell(10));
    expect(says(confirm, 'Confirmer 8 à 10'), findsOneWidget);
  });

  testWidgets('only what was added is told, hole included', (tester) async {
    final solo = FakeSolo(alone: [7]);
    await open(tester, solo);
    await tap(tester, key('solo-from'));
    await tester.drag(cell(8), const Offset(300, 0));
    await tester.pumpAndSettle();
    await tap(tester, cell(5));
    await tester.drag(cell(5), const Offset(-150, 0));
    await tester.pumpAndSettle();
    await tap(tester, cell(9));
    await tap(tester, confirm);
    expect(find.text('Show 5, 6, 8 et 9'), findsOneWidget);
  });

  testWidgets('already saved: only when nothing was added', (tester) async {
    await open(tester, FakeSolo(alone: [for (var i = 1; i <= 25; i++) i]));
    await tap(tester, confirm);
    expect(find.text('DÉJÀ NOTÉ'), findsOneWidget);
    expect(find.text('C’EST NOTÉ'), findsNothing);
    expect(find.text('Show 25'), findsOneWidget);
    expect(find.textContaining('ENSUITE'), findsNothing, reason: 'the last');
  });

  testWidgets('seen in a room only: it is recorded alone all the same', (
    tester,
  ) async {
    final solo = FakeSolo(all: [1, 2, 3]);
    await open(tester, solo);
    expect(says(confirm, 'Confirmer l’épisode 4'), findsOneWidget);
    await tap(tester, cell(3));
    await tap(tester, confirm);
    expect(find.text('C’EST NOTÉ'), findsOneWidget);
    expect(find.text('ENSUITE · ÉPISODE 4'), findsOneWidget);
  });

  testWidgets('a failure keeps the choice; trying again keeps the key', (
    tester,
  ) async {
    final solo = FakeSolo()..failure = offline;
    await open(tester, solo);
    await tap(tester, cell(3));
    await tap(tester, confirm);
    expect(find.text('Pas encore enregistré'), findsOneWidget);
    await tester.tap(cell(5));
    await tester.pump();
    expect(says(key('solo-to'), 'Au 3'), findsOneWidget, reason: 'locked');
    solo.failure = null;
    expect(says(confirm, 'Réessayer'), findsOneWidget);
    await tap(tester, confirm);
    expect(solo.sent[0].key, solo.sent[1].key);
    expect(find.text('C’EST NOTÉ'), findsOneWidget);
  });

  testWidgets('a lost answer, then another choice: a new key, all is there', (
    tester,
  ) async {
    final solo = FakeSolo()
      ..failure = offline
      ..lost = true;
    await open(tester, solo);
    await tap(tester, cell(3));
    await tap(tester, confirm);
    await tap(tester, key('solo-change'));
    expect(key('solo-change'), findsNothing);
    solo.failure = null;
    await tap(tester, cell(5));
    await tap(tester, confirm);
    expect(solo.sent[1].key, isNot(solo.sent[0].key));
    expect(solo.sent[1].episodes, {'1', '2', '3', '4', '5'});
    expect(find.text('Show 4 et 5'), findsOneWidget);
    expect(solo.alone, {'1', '2', '3', '4', '5'});
  });

  testWidgets('a lost answer, then fewer: what the server kept is marked', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final solo = FakeSolo()
      ..failure = offline
      ..lost = true;
    await open(tester, solo);
    await tap(tester, cell(5));
    await tap(tester, confirm);
    solo.failure = null;
    await tap(tester, key('solo-change'));
    expect(tester.getSemantics(cell(5)).label, 'Épisode 5, vu');
    expect(says(key('solo-to'), 'Au 5'), findsOneWidget, reason: 'as chosen');
    semantics.dispose();
  });

  testWidgets('a lost answer: back, and the server says what it holds', (
    tester,
  ) async {
    final solo = FakeSolo()
      ..failure = offline
      ..lost = true;
    await open(tester, solo);
    await tap(tester, confirm);
    solo.failure = null;
    await tap(tester, find.text('‹ Show'));
    expect(location(tester), '/titles/w1');
    await tap(tester, key('watched-alone'));
    expect(says(confirm, 'Confirmer l’épisode 2'), findsOneWidget);
  });

  testWidgets('refused: not tried again as it is', (tester) async {
    final solo = FakeSolo()..failure = const DataFailure(FailureKind.refused);
    await open(tester, solo);
    await tap(tester, confirm);
    expect(find.textContaining('Pas encore enregistré'), findsOneWidget);
    expect(find.text('Réessayer'), findsNothing);
    expect(find.text('DÉJÀ NOTÉ'), findsNothing);
    await tap(tester, find.text('Modifier'));
    solo.failure = null;
    await tap(tester, confirm);
    expect(solo.sent[1].key, isNot(solo.sent[0].key));
    expect(find.text('C’EST NOTÉ'), findsOneWidget);
  });

  testWidgets('signed out meanwhile: the way to sign in', (tester) async {
    final solo = FakeSolo()
      ..failure = const DataFailure(FailureKind.authExpired);
    await open(tester, solo);
    await tap(tester, confirm);
    await tap(tester, find.text('Se reconnecter'));
    expect(location(tester), startsWith('/sign-in'));
  });

  testWidgets('two taps send once', (tester) async {
    final solo = FakeSolo()..hold = Completer();
    await open(tester, solo);
    await tester.tap(confirm);
    await tester.pump();
    expect(find.text('Enregistrement…'), findsOneWidget);
    await tester.tap(confirm, warnIfMissed: false);
    await tester.pump();
    solo.hold!.complete();
    await tester.pumpAndSettle();
    expect(solo.sent, hasLength(1));
  });

  testWidgets('left while it is sent: the title page reads again', (
    tester,
  ) async {
    final solo = FakeSolo()..hold = Completer();
    await open(tester, solo);
    await tester.tap(confirm);
    await tester.pump();
    await tester.tap(find.text('‹ Show'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final before = solo.reads;
    solo.hold!.complete();
    await tester.pumpAndSettle();
    expect(solo.reads, greaterThan(before));
    expect(find.text('1 sur 25'), findsOneWidget);
  });

  testWidgets('a film: one button, no episode anywhere', (tester) async {
    final solo = FakeSolo();
    await open(tester, solo, works: FakeWorks([]));
    expect(key('solo-from'), findsNothing);
    expect(find.textContaining('pisode'), findsNothing);
    expect(onRibbon(tester), isNull);
    expect(says(confirm, 'Confirmer'), findsOneWidget);
    await tap(tester, confirm);
    expect(find.text('C’EST NOTÉ'), findsOneWidget);
    expect(find.text('Show'), findsOneWidget);
    expect(find.textContaining('ENSUITE'), findsNothing);
  });

  testWidgets('several seasons: one at a time, and a range over two', (
    tester,
  ) async {
    final solo = FakeSolo(alone: [for (var i = 1; i <= 10; i++) i]);
    await open(tester, solo, works: FakeWorks());
    expect(says(confirm, 'Confirmer l’épisode 11'), findsOneWidget);
    await tap(tester, key('solo-next-season'));
    expect(find.text('Saison 2'), findsOneWidget);
    // The choice is in the season that is not on screen: it names it.
    expect(
      says(confirm, 'Confirmer l’épisode 11 de la saison 1'),
      findsOneWidget,
    );
    await tap(tester, cell(3));
    expect(
      says(confirm, 'Confirmer du 11 de la saison 1 au 3 de la saison 2'),
      findsOneWidget,
    );
    expect(onRibbon(tester), 'S1 11 À S2 3');
    await tap(tester, confirm);
    expect(solo.sent.single.episodes, {'11', '12', '13', '14', '15'});
    expect(
      find.text('Show 11 et 12 de la saison 1 et 1 à 3 de la saison 2'),
      findsOneWidget,
    );
    expect(find.text('ENSUITE · SAISON 2, ÉPISODE 4'), findsOneWidget);
  });

  testWidgets('an end that is asked for shows its season', (tester) async {
    await open(
      tester,
      FakeSolo(alone: [for (var i = 1; i <= 10; i++) i]),
      works: FakeWorks(),
    );
    await tap(tester, key('solo-next-season'));
    await tap(tester, cell(3));
    await tap(tester, key('solo-from'));
    expect(find.text('Saison 1'), findsOneWidget);
    await tap(tester, key('solo-to'));
    expect(find.text('Saison 2'), findsOneWidget);
  });

  testWidgets('from a number of the title page', (tester) async {
    await open(
      tester,
      FakeSolo(alone: [1, 2, 3, 4, 5]),
      query: '?season=1&episode=9',
    );
    expect(says(confirm, 'Confirmer 6 à 9'), findsOneWidget);
  });

  testWidgets('a strange address opens at the next episode', (tester) async {
    await open(tester, FakeSolo(), query: '?season=x&episode=-3');
    expect(says(confirm, 'Confirmer l’épisode 1'), findsOneWidget);
  });

  testWidgets('a long title opens at its place, near its end included', (
    tester,
  ) async {
    await open(
      tester,
      FakeSolo(alone: [for (var i = 1; i <= 998; i++) i]),
      works: FakeWorks([1000]),
    );
    expect(cell(999).hitTestable(), findsOneWidget);
    expect(cell(1000).hitTestable(), findsOneWidget);
    expect(cell(1), findsNothing, reason: 'not built');
  });

  testWidgets('arrow keys go along the row, beyond the screen', (tester) async {
    await open(tester, FakeSolo());
    // In the row: one stop of the Tab key.
    for (var i = 0; i < 30; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      if (_focusedIn(cell(1))) break;
    }
    expect(_focusedIn(cell(1)), isTrue);
    for (var i = 0; i < 14; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
    }
    expect(_focusedIn(cell(15)), isTrue);
    expect(cell(15).hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(_focusedIn(cell(14)), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(says(confirm, 'Confirmer 1 à 14'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_focusedIn(confirm), isTrue);
  });

  testWidgets('scrolled away by hand, the row is still one stop', (
    tester,
  ) async {
    await open(tester, FakeSolo());
    await tester.drag(cell(4), const Offset(-700, 0));
    await tester.pumpAndSettle();
    expect(cell(1), findsNothing);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    var found = false;
    for (var i = 0; i < 30 && !found; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      found = [for (var n = 1; n <= 25; n++) cell(n)].any(_focusedIn);
    }
    expect(found, isTrue);
  });

  testWidgets('the focus stays on the main button to the end', (tester) async {
    final solo = FakeSolo()
      ..failure = offline
      ..hold = Completer();
    await open(tester, solo);
    for (var i = 0; i < 40 && !_focusedIn(confirm); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    // A frame without the answer: a button switched off here loses the focus.
    await tester.pump();
    await tester.pump();
    expect(_focusedIn(confirm), isTrue, reason: 'while it is sent');
    solo.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Pas encore enregistré'), findsOneWidget);
    expect(_focusedIn(confirm), isTrue);
    expect(_ringOn(tester, confirm), isTrue);
    solo.failure = null;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('C’EST NOTÉ'), findsOneWidget);
    expect(_focusedIn(confirm), isTrue);
    expect(_ringOn(tester, confirm), isTrue);
  });

  testWidgets('after "Modifier" the focus is seen on the main button', (
    tester,
  ) async {
    await open(tester, FakeSolo()..failure = offline);
    await tap(tester, confirm);
    for (var i = 0; i < 40 && !_focusedIn(key('solo-change')); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_focusedIn(confirm), isTrue);
    expect(_ringOn(tester, confirm), isTrue);
  });

  testWidgets('the last season: the focus goes to the other arrow', (
    tester,
  ) async {
    await open(tester, FakeSolo(), works: FakeWorks());
    for (var i = 0; i < 40 && !_focusedIn(key('solo-next-season')); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Saison 2'), findsOneWidget);
    expect(_focusedIn(key('solo-previous')), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_focusedIn(key('solo-next-season')), isTrue);
  });

  testWidgets('a long season is crossed in a few keys, or with a mouse', (
    tester,
  ) async {
    await open(tester, FakeSolo(), works: FakeWorks([800]));
    for (var i = 0; i < 40 && !_focusedIn(cell(1)); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    for (final (pressed, at) in [
      (LogicalKeyboardKey.pageDown, 11),
      (LogicalKeyboardKey.end, 800),
      (LogicalKeyboardKey.pageUp, 790),
      (LogicalKeyboardKey.home, 1),
      (LogicalKeyboardKey.pageUp, 1),
    ]) {
      await tester.sendKeyEvent(pressed);
      await tester.pumpAndSettle();
      expect(_focusedIn(cell(at)), isTrue, reason: '$at');
    }
    await tester.drag(
      cell(4),
      const Offset(-700, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(cell(1), findsNothing);
  });

  for (final (size, scale, written) in const [
    (Size(390, 844), 1.0, true),
    (Size(320, 640), 2.0, false),
    (Size(320, 568), 2.0, false),
    (Size(844, 390), 1.0, false),
  ]) {
    testWidgets('$size ×$scale: the ribbon stays clear of the way back', (
      tester,
    ) async {
      await open(tester, FakeSolo(), size: size, textScale: scale);
      final knot = tester.getRect(find.byType(TiedKnot));
      final widget = tester.widget<TiedKnot>(find.byType(TiedKnot));
      final height = knot.height - widget.topInset;
      final unit = min(knot.width / 720, height / 800);
      // The top edge of the ribbon on the board of the knot: 400 - 96 / 2.
      final ribbon =
          knot.top + widget.topInset + height * 590 / 900 - (590 - 352) * unit;
      expect(
        ribbon - tester.getRect(find.text('‹ Show')).bottom,
        greaterThanOrEqualTo(4),
      );
      expect(widget.pose.value.word, written ? '1' : isNull);
    });
  }

  testWidgets('small screen, large text: the outcome is in view', (
    tester,
  ) async {
    await open(tester, FakeSolo(), size: const Size(320, 640), textScale: 2);
    await tester.ensureVisible(confirm);
    await tester.pumpAndSettle();
    await tap(tester, confirm);
    expect(find.text('C’EST NOTÉ').hitTestable(), findsOneWidget);
  });

  testWidgets('what a screen reader hears', (tester) async {
    final semantics = tester.ensureSemantics();
    final said = <String>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      (message) async {
        final map = message! as Map;
        if (map['type'] == 'announce') {
          said.add((map['data'] as Map)['message'] as String);
        }
        return null;
      },
    );
    await open(tester, FakeSolo(alone: [1, 2, 3, 4, 5]), works: FakeWorks());
    final five = tester.getSemantics(cell(5));
    expect(five.label, 'Épisode 5, saison 1, vu');
    expect(five.flagsCollection.isButton, isTrue);
    expect(five.flagsCollection.isSelected.toBoolOrNull(), isFalse);
    final six = tester.getSemantics(cell(6));
    expect(six.label, 'Épisode 6, saison 1');
    expect(six.flagsCollection.isSelected.toBoolOrNull(), isTrue);
    await tap(tester, cell(9));
    expect(said.last, 'Épisodes regardés\u202f: 6 à 9 de la saison 1');
    await tap(tester, confirm);
    expect(said.last, contains('C’est noté'));
    expect(said.last, contains('6 à 9 de la saison 1'));
    semantics.dispose();
  });

  testWidgets('the read fails: a way to try again', (tester) async {
    final solo = FakeSolo()..readFailure = offline;
    await open(tester, solo);
    expect(confirm, findsNothing);
    solo.readFailure = null;
    await tap(tester, find.text('Réessayer'));
    expect(confirm, findsOneWidget);
  });

  testWidgets('no known episode: nothing to confirm', (tester) async {
    await open(tester, FakeSolo(), works: FakeWorks([0]));
    expect(confirm, findsNothing);
    expect(find.text('AUCUN ÉPISODE À CONFIRMER'), findsOneWidget);
  });

  testWidgets('without the playlist the page does not exist', (tester) async {
    final solo = FakeSolo();
    await open(tester, solo, playlist: false);
    expect(confirm, findsNothing);
    expect(solo.reads, 0);
  });

  for (final language in AppLanguage.values) {
    for (final (size, scale) in const [
      (Size(320, 568), 2.0),
      (Size(390, 844), 1.0),
      (Size(844, 390), 1.0),
      (Size(1280, 800), 1.0),
      (Size(1280, 800), 2.0),
    ]) {
      testWidgets('${language.name} $size ×$scale: all can be reached', (
        tester,
      ) async {
        final solo = FakeSolo(alone: [for (var i = 1; i <= 10; i++) i])
          ..failure = offline;
        await open(
          tester,
          solo,
          works: FakeWorks(),
          language: language,
          size: size,
          textScale: scale,
        );
        await tester.ensureVisible(key('solo-next-season'));
        await tap(tester, key('solo-next-season'));
        await tester.ensureVisible(cell(3));
        await tap(tester, cell(3));
        final target = tester.getSize(cell(3));
        expect(target.width, greaterThanOrEqualTo(48));
        expect(target.height, greaterThanOrEqualTo(48));
        await tester.ensureVisible(confirm);
        await tap(tester, confirm);
        await tester.ensureVisible(key('solo-change'));
        await tester.pumpAndSettle();
        solo.failure = null;
        await tester.ensureVisible(confirm);
        await tester.pumpAndSettle();
        await tap(tester, confirm);
        await tester.ensureVisible(confirm);
        await tester.pumpAndSettle();
        await tap(tester, confirm);
        expect(location(tester), '/titles/w1');
      });
    }
  }
}

/// Whether the ring around [what] is drawn.
bool _ringOn(WidgetTester tester, Finder what) => tester
    .widget<TiedFocusRingBox>(
      find.ancestor(of: what, matching: find.byType(TiedFocusRingBox)).first,
    )
    .visible;

/// Whether the keyboard is on something inside [what].
bool _focusedIn(Finder what) {
  final at = FocusManager.instance.primaryFocus?.context;
  if (at == null) return false;
  final targets = what.evaluate().toSet();
  if (targets.contains(at)) return true;
  var found = false;
  at.visitAncestorElements((e) {
    if (targets.contains(e)) found = true;
    return !found;
  });
  return found;
}
