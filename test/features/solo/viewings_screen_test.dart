import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/solo_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/readable.dart';
import '../../support/touch.dart';
import 'solo_support.dart';

Finder key(String name) => find.byKey(ValueKey(name));
final _page = AppPaths.viewings('w1');

Iterable<int> to(int last) => [for (var n = 1; n <= last; n++) n];

void main() {
  setUpAll(loadTiedFonts);

  Future<void> open(
    WidgetTester tester,
    FakeSolo solo, {
    FakeWorks? works,
    String? at,
    AppLanguage language = AppLanguage.fr,
    Size size = const Size(390, 844),
    double textScale = 1,
    bool playlist = true,
    bool settle = true,
    MemorySessionGate? gate,
  }) async {
    // A test may open several: none keeps what the one before had read.
    await tester.pumpWidget(const SizedBox());
    await pumpApp(
      tester,
      language: language,
      location: at ?? _page,
      size: size,
      textScale: textScale,
      settle: settle,
      session: gate,
      overrides: [
        playlistShownProvider.overrideWithValue(playlist),
        workRepositoryProvider.overrideWithValue(works ?? FakeWorks([23])),
        soloRepositoryProvider.overrideWithValue(solo),
      ],
    );
  }

  final three = <OwnViewing>[
    viewing(3, to(12), day: 28),
    viewing(2, to(23), alone: false, day: 2, to: 9),
    viewing(1, to(5), room: 'Les Corbeaux', day: 1, missed: [3, 4]),
  ];

  testWidgets('from the page of the title and back; the latest on top', (
    tester,
  ) async {
    await open(tester, FakeSolo.of(three), at: '/titles/w1');
    expect(find.text('Visionnage 3'), findsOneWidget);
    await tester.tap(key('viewings'));
    await tester.pumpAndSettle();
    expect(location(tester), _page);
    expect(find.text('MES VISIONNAGES'), findsOneWidget);
    final tops = [
      for (final n in [3, 2, 1]) tester.getTopLeft(key('viewing-$n')).dy,
    ];
    expect(tops, [...tops]..sort());
    expect(find.text('12 sur 23'), findsOneWidget);
    expect(find.text('23 sur 23'), findsOneWidget);
    expect(find.text('En solo'), findsOneWidget);
    expect(find.text('Un salon que tu as quitté'), findsOneWidget);
    expect(find.text('Les Corbeaux'), findsOneWidget);
    expect(find.textContaining('Depuis le 28 déc.'), findsOneWidget);
    expect(find.text('2 déc. au 9 déc. 2026'), findsOneWidget);
    expect(find.text('1 déc. 2026'), findsOneWidget);
    expect(find.text('Épisodes 3 à 4 à rattraper'), findsOneWidget);
    await tester.tap(find.text('‹ Show'));
    await tester.pumpAndSettle();
    expect(location(tester), '/titles/w1');
  });

  testWidgets('a row is heard in one go', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, FakeSolo.of(three), language: AppLanguage.en);
    expect(
      tester.getSemantics(key('viewing-1')).label,
      'Viewing 1\n5 of 23\nLes Corbeaux\nDec 1, 2026\n'
      'Episodes 3 to 4 to catch up',
    );
    semantics.dispose();
  });

  testWidgets('"since" is for what can go on, wherever it is', (tester) async {
    Finder since(int n) => find.descendant(
      of: key('viewing-$n'),
      matching: find.textContaining('Depuis'),
    );
    await open(
      tester,
      FakeSolo.of([
        viewing(2, to(5), room: 'Les Corbeaux', missed: [6, 7, 8]),
        viewing(1, to(23)),
      ]),
    );
    expect(since(2), findsOneWidget, reason: 'the room goes on');
    expect(since(1), findsNothing);
    expect(
      tester.getSemantics(key('viewing-2')).label,
      contains('Épisodes 6 à 8 à rattraper'),
    );
    await open(
      tester,
      FakeSolo.of([viewing(2, to(23), room: 'B'), viewing(1, to(12))]),
    );
    expect(since(2), findsNothing);
    expect(since(1), findsOneWidget, reason: 'it can be resumed');
    await open(tester, FakeSolo.of([viewing(1, to(5), alone: false)]));
    expect(since(1), findsNothing, reason: 'a room left');
  });

  testWidgets('no word of the heading is cut, 320 × 2', (tester) async {
    await open(
      tester,
      FakeSolo.of(three),
      size: const Size(320, 640),
      textScale: 2,
    );
    expect(tester.getSize(find.text('MES VISIONNAGES')).width, lessThan(210));
    final lines = tester
        .renderObject<RenderParagraph>(
          find.descendant(
            of: find.text('MES VISIONNAGES'),
            matching: find.byType(RichText),
          ),
        )
        .getBoxesForSelection(
          const TextSelection(baseOffset: 4, extentOffset: 15),
        );
    expect(lines, hasLength(1));
  });

  testWidgets('a wide window: the keys reach the oldest', (tester) async {
    await open(
      tester,
      FakeSolo.of([for (var n = 9; n > 0; n--) viewing(n, to(23))]),
      size: const Size(1280, 800),
    );
    expect(find.text('VISIONNAGE 9').hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(find.text('VISIONNAGE 9').hitTestable(), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

  testWidgets('a film is watched, not counted', (tester) async {
    await open(
      tester,
      FakeSolo.of([
        viewing(1, [1]),
      ]),
      works: FakeWorks([]),
    );
    expect(find.text('Vu'), findsOneWidget);
    expect(find.textContaining(' sur '), findsNothing);
    expect(find.textContaining('Depuis'), findsNothing);
    await tester.tap(key('start-again'));
    await tester.pumpAndSettle();
    expect(location(tester), '/titles/w1/watched?again=1');
    expect(find.text('Visionnage 2'), findsOneWidget);
  });

  testWidgets('it cannot be read: said, then read again', (tester) async {
    final solo = FakeSolo.of(three)..readFailure = offline;
    await open(tester, solo);
    expect(find.text('Visionnages indisponibles'), findsOneWidget);
    expect(key('start-again'), findsNothing);
    solo.readFailure = null;
    await tester.tap(find.text('Réessayer'));
    await tester.pumpAndSettle();
    expect(key('viewing-3'), findsOneWidget);
  });

  testWidgets('no viewing: said, and nothing to start again', (tester) async {
    await open(tester, FakeSolo());
    expect(find.text('Aucun visionnage'), findsOneWidget);
    expect(key('start-again'), findsNothing);
  });

  testWidgets('never seen, or not read: the title has no link', (tester) async {
    await open(tester, FakeSolo(), at: '/titles/w1');
    expect(key('viewings').hitTestable(), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Visionnage')), findsNothing);
    await open(
      tester,
      FakeSolo.of(three)..readFailure = offline,
      at: '/titles/w1',
    );
    expect(key('viewings').hitTestable(), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Visionnage')), findsNothing);
    expect(find.text('J’ai regardé'), findsOneWidget);
  });

  testWidgets('the playlist is off: no such page, and nothing is read', (
    tester,
  ) async {
    final solo = FakeSolo.of(three);
    await open(tester, solo, playlist: false);
    expect(find.text('MES VISIONNAGES'), findsNothing);
    expect(solo.reads, 0);
  });

  testWidgets('signed out: the sign-in, then this page', (tester) async {
    final gate = MemorySessionGate();
    await open(tester, FakeSolo.of(three), gate: gate);
    expect(location(tester), startsWith('/sign-in'));
    gate.signIn('phil');
    await tester.pumpAndSettle();
    expect(location(tester), _page);
  });

  testWidgets('another person never sees them', (tester) async {
    final gate = MemorySessionGate('phil');
    final solo = FakeSolo.of(three);
    await open(tester, solo, gate: gate);
    gate.signOut();
    await tester.pumpAndSettle();
    solo
      ..list = []
      ..holdRead = Completer();
    gate.signIn('lina');
    await tester.pumpAndSettle();
    expect(location(tester), _page);
    expect(key('viewing-3'), findsNothing);
    solo.holdRead!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Aucun visionnage'), findsOneWidget);
  });

  testWidgets('Android: back leads to the title', (tester) async {
    await open(tester, FakeSolo.of(three), at: '/titles/w1');
    await tester.tap(key('viewings'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(location(tester), '/titles/w1');
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  for (final language in AppLanguage.values) {
    for (final (size, scale) in const [
      (Size(320, 640), 1.0),
      (Size(320, 640), 2.0),
      (Size(390, 844), 1.0),
      (Size(1280, 800), 1.0),
    ]) {
      testWidgets('everything fits and reads, ${language.name} '
          '${size.width} × $scale', (tester) async {
        await open(
          tester,
          FakeSolo.of(three),
          language: language,
          size: size,
          textScale: scale,
        );
        expect(tester.takeException(), isNull);
        expect(await readingProblems(tester), isEmpty);
        for (final area in touchAreas(tester)) {
          expect(
            area.rect.height,
            greaterThanOrEqualTo(44),
            reason: area.label,
          );
        }
        await tester.scrollUntilVisible(
          key('viewing-1'),
          200,
          scrollable: find
              .ancestor(of: key('viewing-3'), matching: find.byType(Scrollable))
              .first,
        );
        expect(tester.takeException(), isNull);
      });
    }
  }
}
