import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/components/bookmark.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/readable.dart';
import '../my_list/my_list_support.dart';
import 'solo_support.dart';

Finder key(String name) => find.byKey(ValueKey(name));
final confirm = key('solo-confirm');
const again = '/titles/w1/watched?again=1';

Iterable<int> to(int last) => [for (var n = 1; n <= last; n++) n];

/// "Recommencer" (#53): the sheet before the end, the recording that opens a
/// new viewing, and what becomes of the pin.
void main() {
  setUpAll(loadTiedFonts);

  late FakeList server;
  late FakePins pins;
  setUp(() {
    server = FakeList();
    pins = FakePins(server);
  });

  Future<void> open(
    WidgetTester tester,
    FakeSolo solo, {
    FakeWorks? works,
    String at = '/titles/w1',
    AppLanguage language = AppLanguage.fr,
    Size size = const Size(390, 844),
    double textScale = 1,
    MemorySessionGate? gate,
  }) async {
    // A test may open several: none keeps what the one before had read.
    await tester.pumpWidget(const SizedBox());
    await pumpApp(
      tester,
      language: language,
      location: at,
      size: size,
      textScale: textScale,
      session: gate,
      overrides: [
        playlistShownProvider.overrideWithValue(true),
        workRepositoryProvider.overrideWithValue(works ?? FakeWorks([23])),
        soloRepositoryProvider.overrideWithValue(solo),
        rewatchRepositoryProvider.overrideWithValue(pins),
      ],
    );
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.pumpAndSettle();
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  testWidgets('finished: "Recommencer" takes the place of "J’ai regardé", '
      'without a question', (tester) async {
    final solo = FakeSolo.of([viewing(1, to(23))]);
    await open(tester, solo);
    expect(find.text('23 sur 23'), findsOneWidget);
    expect(find.text('J’ai regardé'), findsNothing);
    await tap(tester, find.text('Recommencer'));
    expect(location(tester), again);
    expect(key('start-again-go'), findsNothing);
    expect(find.text('Visionnage 2 · saison 1'), findsOneWidget);
    expect(find.text('Confirmer l’épisode 1'), findsOneWidget);
    expect(solo.sent, isEmpty, reason: 'nothing before Confirm');
    await tap(tester, confirm);
    expect(solo.sent.single.episodes, {'1'});
    expect(solo.afters, ['v1']);
    expect(solo.cycles, [null]);
    expect(find.text('C’EST NOTÉ'), findsOneWidget);
    expect(find.text('ENSUITE · ÉPISODE 2'), findsOneWidget);
    await tap(tester, confirm);
    expect(location(tester), '/titles/w1');
    expect(find.text('Visionnage 2'), findsOneWidget);
    expect(find.text('1 sur 23'), findsOneWidget);
    expect(find.text('J’ai regardé'), findsOneWidget);
  });

  testWidgets('finished in a room only: no viewing to follow', (tester) async {
    final solo = FakeSolo.of([viewing(1, to(23), room: 'Les Corbeaux')]);
    await open(tester, solo);
    await tap(tester, find.text('Recommencer'));
    expect(find.text('Visionnage 2 · saison 1'), findsOneWidget);
    await tap(tester, confirm);
    expect(solo.afters, [null]);
    await tap(tester, confirm);
    expect(find.text('1 sur 23'), findsOneWidget);
  });

  group('before the end', () {
    FakeSolo twelve() => FakeSolo.of([viewing(1, to(12))]);
    Future<void> ask(WidgetTester tester, FakeSolo solo) async {
      await open(tester, solo, at: '/titles/w1/viewings');
      await tap(tester, key('start-again'));
    }

    testWidgets('it says what stops; starting again is asked once', (
      tester,
    ) async {
      final solo = twelve();
      await ask(tester, solo);
      expect(find.text('Ton visionnage 1 reste à 12 sur 23.'), findsOneWidget);
      expect(find.text('Tu ne pourras plus le continuer.'), findsOneWidget);
      await tap(tester, key('start-again-go'));
      expect(location(tester), again);
      expect(key('start-again-go'), findsNothing, reason: 'never twice');
      await tap(tester, confirm);
      expect(solo.afters, ['v1']);
      expect(solo.list.first.number, 2);
    });

    testWidgets('resume goes on with the viewing', (tester) async {
      final solo = twelve();
      await ask(tester, solo);
      expect(find.text('Reprendre à l’épisode 13'), findsOneWidget);
      await tap(tester, key('start-again-resume'));
      expect(location(tester), '/titles/w1/watched');
      await tap(tester, confirm);
      expect(solo.afters, [null]);
      expect(solo.sent.single.episodes, {'13'});
      expect(solo.list, hasLength(1));
    });

    testWidgets('closed: still on the list', (tester) async {
      final solo = twelve();
      await ask(tester, solo);
      await tester.tapAt(const Offset(195, 5));
      await tester.pumpAndSettle();
      expect(location(tester), '/titles/w1/viewings');
      expect(key('start-again-go'), findsNothing);
      expect(solo.sent, isEmpty);
    });

    testWidgets('opened from its address: asked first; each answer', (
      tester,
    ) async {
      final solo = twelve();
      await open(tester, solo, at: again);
      expect(key('start-again-go'), findsOneWidget);
      await tap(tester, key('start-again-go'));
      expect(location(tester), again);
      expect(find.text('Visionnage 2 · saison 1'), findsOneWidget);

      await open(tester, solo, at: again);
      await tap(tester, key('start-again-resume'));
      expect(location(tester), '/titles/w1/watched');
      expect(find.text('Confirmer l’épisode 13'), findsOneWidget);

      await open(tester, solo, at: again);
      await tester.tapAt(const Offset(195, 5));
      await tester.pumpAndSettle();
      expect(location(tester), '/titles/w1');
      expect(solo.sent, isEmpty);
    });

    testWidgets('only in a room: nothing stops, so nothing is asked', (
      tester,
    ) async {
      await ask(tester, FakeSolo.of([viewing(1, to(5), room: 'Les Corbeaux')]));
      expect(location(tester), again);
      expect(key('start-again-go'), findsNothing);
    });
  });

  testWidgets('the answer is lost: sent again, it is the same viewing', (
    tester,
  ) async {
    final solo = FakeSolo.of([viewing(1, to(23))])
      ..failure = offline
      ..lost = true;
    await open(tester, solo, at: again);
    await tap(tester, confirm);
    expect(solo.list, hasLength(2));
    solo.failure = null;
    await tap(tester, confirm);
    expect(solo.list, hasLength(2));
    expect(solo.afters, ['v1', 'v1'], reason: 'fixed when the page opened');
    expect({for (final s in solo.sent) s.key}, hasLength(1));
    expect(find.text('C’EST NOTÉ'), findsOneWidget);
  });

  testWidgets('the answer is lost and the page opened again: asked', (
    tester,
  ) async {
    final solo = FakeSolo.of([
      viewing(2, [1]),
      viewing(1, to(23)),
    ]);
    await open(tester, solo, at: again);
    expect(find.text('Ton visionnage 2 reste à 1 sur 23.'), findsOneWidget);
  });

  testWidgets('the viewings cannot be read: nothing can be recorded', (
    tester,
  ) async {
    final solo = FakeSolo.of([viewing(1, to(23))])..readFailure = offline;
    await open(tester, solo, at: again);
    expect(find.text('Visionnages indisponibles'), findsOneWidget);
    expect(confirm, findsNothing);
    solo.readFailure = null;
    await tap(tester, find.text('Réessayer'));
    expect(find.text('Visionnage 2 · saison 1'), findsOneWidget);
  });

  testWidgets('signed out meanwhile: back to starting again', (tester) async {
    final gate = MemorySessionGate();
    await open(
      tester,
      FakeSolo.of([viewing(1, to(23))]),
      at: again,
      gate: gate,
    );
    expect(location(tester), startsWith('/sign-in'));
    gate.signIn('phil');
    await tester.pumpAndSettle();
    expect(location(tester), again);
  });

  group('the pin', () {
    Future<FakeSolo> restart(WidgetTester tester) async {
      final solo = FakeSolo.of([viewing(1, to(23))]);
      await open(tester, solo, at: again);
      await tap(tester, confirm);
      return solo;
    }

    bool filled(WidgetTester tester) => tester
        .widget<Bookmark>(
          find.descendant(of: key('keep-pin'), matching: find.byType(Bookmark)),
        )
        .filled;

    testWidgets('not pinned: no question', (tester) async {
      await restart(tester);
      expect(find.text('C’EST NOTÉ'), findsOneWidget);
      expect(key('keep-pin'), findsNothing);
    });

    testWidgets('an ordinary recording never asks', (tester) async {
      pins.held.add('w1');
      await open(tester, FakeSolo(alone: to(3)), at: '/titles/w1/watched');
      await tap(tester, confirm);
      expect(key('keep-pin'), findsNothing);
    });

    testWidgets('no answer: it stays pinned', (tester) async {
      pins.held.add('w1');
      await restart(tester);
      expect(find.text('Garder «\u202fÀ revoir\u202f»\u202f?'), findsOneWidget);
      expect(filled(tester), isTrue);
      await tap(tester, confirm);
      expect(pins.held, {'w1'});
      expect(server.count('unpin'), 0);
    });

    testWidgets('taken off, then undone', (tester) async {
      pins.held.add('w1');
      await restart(tester);
      await tap(tester, key('keep-pin-action'));
      expect(pins.held, isEmpty);
      expect(find.text('Retiré de «\u202fÀ revoir\u202f»'), findsOneWidget);
      expect(filled(tester), isFalse);
      await tap(tester, find.text('Annuler'));
      expect(pins.held, {'w1'});
      expect(filled(tester), isTrue);
    });

    testWidgets('not taken off: said, then tried again', (tester) async {
      pins.held.add('w1');
      final solo = await restart(tester);
      server.failures['unpin'] = offline;
      await tap(tester, key('keep-pin-action'));
      expect(find.text('Toujours épinglé'), findsOneWidget);
      expect(filled(tester), isTrue);
      expect(find.text('C’EST NOTÉ'), findsOneWidget);
      server.failures.clear();
      await tap(tester, find.text('Réessayer'));
      expect(pins.held, isEmpty);
      expect(solo.sent, hasLength(1), reason: 'nothing recorded again');
    });

    testWidgets('pressed twice: sent once', (tester) async {
      pins.held.add('w1');
      await restart(tester);
      final hold = server.holds['unpin'] = Completer();
      await tester.ensureVisible(key('keep-pin-action'));
      await tester.pump();
      await tester.tap(key('keep-pin-action'));
      await tester.pump();
      expect(filled(tester), isTrue, reason: 'not before it is done');
      expect(find.text('Enregistrement…'), findsOneWidget);
      await tester.tap(key('keep-pin-action'));
      hold.complete();
      await tester.pumpAndSettle();
      expect(server.count('unpin'), 1);
      expect(server.count('pin'), 0);
    });
  });

  testWidgets('the keyboard: the safe answer has the focus', (tester) async {
    await open(tester, FakeSolo.of([viewing(1, to(12))]), at: again);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(location(tester), '/titles/w1/watched');
  });

  for (final language in AppLanguage.values) {
    for (final (size, scale) in const [
      (Size(320, 640), 1.0),
      (Size(320, 640), 2.0),
      (Size(1280, 800), 1.0),
    ]) {
      testWidgets('everything fits and reads, ${language.name} '
          '${size.width} × $scale', (tester) async {
        pins.held.add('w1');
        Future<void> check() async {
          expect(tester.takeException(), isNull);
          expect(await readingProblems(tester), isEmpty);
        }

        await open(
          tester,
          FakeSolo.of([viewing(1, to(12))]),
          works: FakeWorks([12, 11]),
          at: again,
          language: language,
          size: size,
          textScale: scale,
        );
        await check();
        await tap(tester, key('start-again-go'));
        await check();
        await tap(tester, confirm);
        await tester.ensureVisible(key('keep-pin-action'));
        await tester.pumpAndSettle();
        await check();
      });
    }
  }
}
