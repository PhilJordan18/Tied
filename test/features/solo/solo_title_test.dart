import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/language/app_language.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import 'solo_support.dart';

Finder key(String name) => find.byKey(ValueKey(name));

/// The page of a title, with what the person watched (#49).
void main() {
  setUpAll(loadTiedFonts);

  Future<void> open(
    WidgetTester tester,
    FakeSolo solo, {
    FakeWorks? works,
    AppLanguage language = AppLanguage.fr,
    Size size = const Size(390, 844),
    double textScale = 1,
    bool playlist = true,
    bool settle = true,
  }) => pumpApp(
    tester,
    language: language,
    location: '/titles/w1',
    size: size,
    textScale: textScale,
    settle: settle,
    overrides: [
      playlistShownProvider.overrideWithValue(playlist),
      workRepositoryProvider.overrideWithValue(works ?? FakeWorks()),
      soloRepositoryProvider.overrideWithValue(solo),
    ],
  );

  testWidgets('each season says how much was seen, anywhere', (tester) async {
    final semantics = tester.ensureSemantics();
    // 99 is a special: in no season, and in no count.
    await open(tester, FakeSolo(all: [1, 2, 3, 13, 99], alone: [3, 4]));
    expect(find.text('4 sur 12'), findsOneWidget);
    expect(find.text('1 sur 12'), findsOneWidget);
    expect(
      tester.getSemantics(key('fold-s1')).label,
      contains('Saison 1, 4 sur 12 vus'),
    );
    expect(
      tester.getSemantics(key('fold-s2')).label,
      contains('Saison 2, 1 sur 12 vu'),
    );
    expect(tester.getSemantics(key('fold-s2')).label, isNot(contains('vus')));
    await tester.tap(key('fold-s1'));
    await tester.pumpAndSettle();
    final four = tester.getSemantics(key('number-1-4'));
    expect(four.label, 'Épisode 4, saison 1, vu');
    expect(four.hint, 'Ouvre «\u202fJ’ai regardé\u202f»');
    expect(tester.getSemantics(key('number-1-5')).label, 'Épisode 5, saison 1');
    semantics.dispose();
  });

  testWidgets('nothing seen: the numbers of the season stay', (tester) async {
    await open(tester, FakeSolo());
    expect(find.text('1 à 12'), findsNWidgets(2));
    expect(find.textContaining('0 sur'), findsNothing);
  });

  testWidgets('the page never waits for the marks, and nothing moves', (
    tester,
  ) async {
    final solo = FakeSolo(all: [1])..holdRead = Completer();
    await open(tester, solo, size: const Size(390, 1000), settle: false);
    await tester.pump();
    await tester.pump();
    expect(find.text('SHOW'), findsWidgets);
    await tester.tap(key('fold-s1'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    final before = tester.getRect(key('number-1-9'));
    final second = tester.getRect(key('fold-s2'));
    solo.holdRead!.complete();
    await tester.pumpAndSettle();
    expect(find.text('1 sur 12'), findsOneWidget);
    expect(tester.getRect(key('number-1-9')), before);
    expect(tester.getRect(key('fold-s2')), second);
  });

  testWidgets('the read fails: no marks, never a zero, all still works', (
    tester,
  ) async {
    final solo = FakeSolo(all: [1])..readFailure = offline;
    await open(tester, solo);
    expect(find.text('1 à 12'), findsNWidgets(2));
    expect(find.textContaining(' sur '), findsNothing);
    solo.readFailure = null;
    await tester.tap(key('watched-alone'));
    await tester.pumpAndSettle();
    expect(location(tester), '/titles/w1/watched');
    expect(key('solo-confirm'), findsOneWidget);
  });

  testWidgets('the numbers are no stops of the Tab key: the button does it', (
    tester,
  ) async {
    await open(tester, FakeSolo());
    await tester.tap(key('fold-s1'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 12; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      if (Focus.of(tester.element(find.text('J’ai regardé'))).hasFocus) return;
    }
    fail('the button is behind the numbers');
  });

  testWidgets('a number opens the recording, and records nothing', (
    tester,
  ) async {
    final solo = FakeSolo(alone: [1, 2, 3, 4, 5]);
    await open(tester, solo);
    await tester.tap(key('fold-s1'));
    await tester.pumpAndSettle();
    await tester.tap(key('number-1-9'));
    await tester.pumpAndSettle();
    expect(find.text('Confirmer 6 à 9'), findsOneWidget);
    expect(solo.sent, isEmpty);
    await tester.tap(key('solo-confirm'));
    await tester.pumpAndSettle();
    await tester.tap(key('solo-confirm'));
    await tester.pumpAndSettle();
    expect(location(tester), '/titles/w1');
    expect(find.text('9 sur 12'), findsOneWidget, reason: 'read again');
  });

  testWidgets('a film: seen or not', (tester) async {
    final solo = FakeSolo();
    await open(tester, solo, works: FakeWorks([]));
    expect(find.text('Vu'), findsNothing);
    for (final name in ['watched-alone', 'solo-confirm', 'solo-confirm']) {
      await tester.tap(key(name));
      await tester.pumpAndSettle();
    }
    expect(find.text('Vu'), findsOneWidget);
  });

  testWidgets('no known episode: no button', (tester) async {
    await open(tester, FakeSolo(), works: FakeWorks([0]));
    expect(key('watched-alone'), findsNothing);
    expect(key('propose-to-room'), findsOneWidget);
  });

  testWidgets('without the playlist: nothing of it, and nothing read', (
    tester,
  ) async {
    final solo = FakeSolo(all: [1]);
    await open(tester, solo, playlist: false);
    await tester.tap(key('fold-s1'));
    await tester.pumpAndSettle();
    expect(key('watched-alone'), findsNothing);
    expect(key('number-1-1'), findsNothing);
    expect(find.text('1 à 12'), findsNWidgets(2));
    expect(solo.reads, 0);
  });

  testWidgets('the bar: one per row, side by side when wide', (tester) async {
    await open(tester, FakeSolo(), size: const Size(1280, 800));
    final wide = [key('propose-to-room'), key('watched-alone')];
    expect(
      tester.getCenter(wide[0]).dy,
      moreOrLessEquals(tester.getCenter(wide[1]).dy),
    );
    setWindow(tester, const Size(320, 640), textScale: 2);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(wide[1]).dy,
      greaterThan(tester.getBottomLeft(wide[0]).dy),
    );
  });
}
