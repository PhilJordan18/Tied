import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/language/app_language.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../solo/solo_support.dart';
import 'home_support.dart';

Finder _key(String name) => find.byKey(ValueKey(name));
Finder _row(String id) => _key('home-row-$id');
Finder _in(Finder what, String words) =>
    find.descendant(of: what, matching: find.text(words));

/// Why to come back to a title, on the cards of Home (#23).
void main() {
  setUpAll(loadTiedFonts);

  late FakeHome server;
  late FakeGaps gaps;
  setUp(() {
    server = FakeHome()
      ..names = {
        'haikyu': named('Haikyu'),
        'dan': named('Dan Da Dan'),
        'frieren': named('Frieren'),
      };
    gaps = FakeGaps([]);
  });

  DateTime ago(int days) =>
      DateTime.now().toUtc().subtract(Duration(days: days, minutes: 5));

  Future<void> open(
    WidgetTester tester, {
    double textScale = 1,
    AppLanguage language = AppLanguage.fr,
    Size size = const Size(390, 1600),
  }) => pumpApp(
    tester,
    language: language,
    textScale: textScale,
    size: size,
    destinations: null,
    overrides: [
      playlistShownProvider.overrideWithValue(true),
      resumesRepositoryProvider.overrideWithValue(HomeResumes(server)),
      historyRepositoryProvider.overrideWithValue(HomeHistory(server)),
      roomsRepositoryProvider.overrideWithValue(HomeRooms(server)),
      joinRequestsRepositoryProvider.overrideWithValue(HomeRequests(server)),
      playlistRepositoryProvider.overrideWithValue(HomePlaylist(server)),
      sessionsRepositoryProvider.overrideWithValue(gaps),
    ],
  );

  /// Leaves the app and returns: Home reads again.
  Future<void> comeBack(WidgetTester tester) async {
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
      ..handleAppLifecycleStateChanged(AppLifecycleState.paused)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
  }

  /// The rows on screen, from the top.
  List<String> order() => [
    for (final e
        in find
            .byWidgetPredicate(
              (w) => switch (w.key) {
                ValueKey(value: final String v) => v.startsWith('home-row-'),
                _ => false,
              },
            )
            .evaluate())
      (e.widget.key! as ValueKey<String>).value.substring('home-row-'.length),
  ];

  for (final (language, one, two, weeks, spoken, since) in [
    (
      AppLanguage.fr,
      'Nouvel épisode',
      '2 nouveaux épisodes',
      'Il y a 3 semaines',
      'Dan Da Dan, Épisode 4, salon Duo, 2 nouveaux épisodes',
      'regardé il y a 3 semaines',
    ),
    (
      AppLanguage.en,
      'New episode',
      '2 new episodes',
      '3 weeks ago',
      'Dan Da Dan, Episode 4, room Duo, 2 new episodes',
      'watched 3 weeks ago',
    ),
  ]) {
    testWidgets('the words, on the first card and on a row '
        '(${language.name})', (tester) async {
      server.cards = [
        inRoom('Corbeaux', work: 'haikyu', resume: 24, newEpisodes: 1),
        inRoom('Duo', work: 'dan', resume: 4, newEpisodes: 2),
        alone('frieren', resume: 13, quietSince: ago(21)),
      ];
      await open(tester, language: language);
      expect(find.text(one), findsOneWidget);
      expect(_in(_row('room-Duo/dan'), two), findsOneWidget);
      expect(_in(_row('null/frieren'), weeks), findsOneWidget);
      // At the end of the name of the row; the ribbon says nothing.
      expect(find.bySemanticsLabel(spoken), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('^Frieren, .*, Solo, $since\$')),
        findsOneWidget,
      );

      server.cards = [alone('frieren', resume: 13, quietSince: ago(21))];
      await tester.pumpWidget(const SizedBox());
      await open(tester, language: language);
      expect(find.text(weeks), findsOneWidget);
      expect(find.bySemanticsLabel(since), findsOneWidget);
    });
  }

  testWidgets('no reason, no word', (tester) async {
    server.cards = [
      inRoom('Corbeaux', work: 'haikyu', resume: 24),
      alone('frieren', resume: 13),
    ];
    await open(tester);
    expect(
      find.textContaining(RegExp('semaine|[Nn]ouve', caseSensitive: false)),
      findsNothing,
    );
    expect(find.bySemanticsLabel('Frieren, Épisode 13, Solo'), findsOneWidget);
  });

  testWidgets('whole weeks; never less than three, whatever the clock', (
    tester,
  ) async {
    for (final (days, weeks) in [(0, 3), (27, 3), (28, 4), (70, 10)]) {
      server.cards = [alone('frieren', resume: 13, quietSince: ago(days))];
      await open(tester);
      expect(find.text('Il y a $weeks semaines'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('rows with new episodes first, the first card stays', (
    tester,
  ) async {
    server.cards = [
      inRoom('A', work: 'w0'),
      inRoom('B', work: 'w1', quietSince: ago(30)),
      inRoom('C', work: 'w2'),
      inRoom('D', work: 'w3'),
      inRoom('E', work: 'w4', newEpisodes: 2),
      inRoom('F', work: 'w5', newEpisodes: 1),
    ];
    await open(tester);
    expect(find.text('A'), findsOneWidget);
    expect(order(), ['room-E/w4', 'room-F/w5', 'room-B/w1']);
    await tester.tap(_key('home-all'));
    await tester.pumpAndSettle();
    expect(order(), [
      'room-E/w4',
      'room-F/w5',
      'room-B/w1',
      'room-C/w2',
      'room-D/w3',
    ]);
  });

  testWidgets('the first card was of a title now dropped: the next takes its '
      'place, new episodes stay before the others (#26)', (tester) async {
    server.cards = [
      alone('haikyu', resume: 3),
      for (var i = 0; i < 4; i++) inRoom('R$i', work: 'w$i'),
      inRoom('N', work: 'dan', newEpisodes: 1),
    ];
    await open(tester);
    expect(find.text('HAIKYU'), findsOneWidget);
    expect(_key('home-all'), findsOneWidget);
    Focus.of(tester.element(find.text('HAIKYU'))).requestFocus();
    await tester.pumpAndSettle();

    server.cards = server.cards.sublist(1);
    await comeBack(tester);
    expect(find.text('HAIKYU'), findsNothing);
    expect(find.text('R0'), findsOneWidget);
    expect(order(), ['room-N/dan', 'room-R1/w1', 'room-R2/w2']);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'home-main');
    await tester.tap(_key('home-all'));
    await tester.pumpAndSettle();
    expect(order(), hasLength(4));

    // All is dropped: not the words for someone who never watched anything.
    server.cards = [];
    await comeBack(tester);
    expect(find.text('RIEN EN COURS'), findsOneWidget);
    expect(find.text('QU’EST-CE QU’ON REGARDE ?'), findsNothing);
    expect(_key('home-main'), findsOneWidget);
  });

  testWidgets('after a session, the reason goes', (tester) async {
    server.cards = [
      inRoom('A', work: 'haikyu', resume: 24, newEpisodes: 2),
      inRoom('B', work: 'dan', resume: 4),
    ];
    await open(tester);
    expect(find.text('2 nouveaux épisodes'), findsOneWidget);
    server.cards = [
      inRoom('A', work: 'haikyu', resume: 26),
      inRoom('B', work: 'dan', resume: 4),
    ];
    await comeBack(tester);
    expect(find.text('REPRISE · ÉPISODE 26'), findsOneWidget);
    expect(find.text('2 nouveaux épisodes'), findsNothing);
  });

  testWidgets('a session missed with the room is said once, beside the '
      'reason, and leads to its episodes', (tester) async {
    server.cards = [
      inRoom(
        'Corbeaux',
        work: 'haikyu',
        resume: 10,
        missed: [6, 7, 8, 9],
        newEpisodes: 1,
      ),
      inRoom('Duo', work: 'dan', resume: 4, missed: [3], newEpisodes: 2),
    ];
    gaps.gaps = [
      gap('room-Corbeaux', [6, 7, 8, 9], work: 'haikyu'),
      gap('room-Duo', [3], work: 'dan'),
    ];
    await open(tester);
    final missed = find.textContaining('6 à 9');
    expect(missed, findsOneWidget);
    // As drawn: where it resumes, the reason, the gap, then the buttons.
    final tops = [
      for (final what in [
        find.text('REPRISE · ÉPISODE 10'),
        find.text('Nouvel épisode'),
        missed,
        _key('home-main'),
      ])
        tester.getTopLeft(what).dy,
    ];
    expect(tops, [...tops]..sort());
    // The gap of the other room is in its section, not on its row.
    expect(_in(_row('room-Duo/dan'), '2 nouveaux épisodes'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Rattraper, ')), findsOneWidget);

    await tester.tap(_key('home-catch-up'));
    await tester.pumpAndSettle();
    expect(
      location(tester),
      '/rooms/room-Corbeaux/catch-up/cycle-room-Corbeaux?from=%2F',
    );
  });

  group('the keyboard focus, when Home reads again', () {
    List<String> focused() => [
      for (final e
          in find
              .byWidgetPredicate((w) => w.key is ValueKey<String>)
              .evaluate())
        if (Focus.maybeOf(e, scopeOk: true) != null &&
            find
                .descendant(
                  of: find.byWidget(e.widget),
                  matching: find.byElementPredicate(
                    (x) => x == FocusManager.instance.primaryFocus?.context,
                  ),
                )
                .evaluate()
                .isNotEmpty)
          (e.widget.key! as ValueKey<String>).value,
    ];

    testWidgets('stays on the title shown by "Tout voir"', (tester) async {
      server.cards = [for (var i = 0; i < 6; i++) inRoom('R$i', work: 'w$i')];
      await open(tester);
      await tester.tap(_key('home-all'));
      await tester.pumpAndSettle();
      expect(focused(), contains('home-row-room-R4/w4'));
      // It goes down one place, then up to the first.
      for (final news in [5, 4]) {
        server.cards = [
          for (var i = 0; i < 6; i++)
            inRoom('R$i', work: 'w$i', newEpisodes: i == news ? 1 : null),
        ];
        await comeBack(tester);
        expect(order().first, 'room-R$news/w$news');
        expect(focused(), contains('home-row-room-R4/w4'));
      }
    });

    testWidgets('goes to the main button when its row leaves', (tester) async {
      server.cards = [for (var i = 0; i < 6; i++) inRoom('R$i', work: 'w$i')];
      await open(tester);
      Focus.of(tester.element(find.text('R3'))).requestFocus();
      await tester.pumpAndSettle();
      expect(focused(), contains('home-row-room-R3/w3'));
      server.cards = [
        for (var i = 0; i < 6; i++)
          inRoom('R$i', work: 'w$i', newEpisodes: i == 5 ? 1 : null),
      ];
      await comeBack(tester);
      expect(order(), isNot(contains('room-R3/w3')));
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'home-main');
    });

    testWidgets('goes to the main button when "Rattraper" leaves before the '
        'names are read (#26)', (tester) async {
      gaps.gaps = [
        gap('room-Corbeaux', [6], work: 'haikyu'),
      ];
      server.cards = [
        inRoom('Corbeaux', work: 'haikyu', resume: 7, missed: [6]),
      ];
      await open(tester);
      Focus.of(tester.element(find.text('Rattraper'))).requestFocus();
      await tester.pumpAndSettle();
      expect(focused(), contains('home-catch-up'));
      gaps.gaps = [];
      server.cards = [inRoom('Corbeaux', work: 'haikyu', resume: 7)];
      final names = server.holds['works'] = Completer();
      await comeBack(tester);
      expect(_key('home-catch-up'), findsNothing);
      names.complete();
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'home-main');
    });

    testWidgets('stays on "Rattraper" when a reason comes above it', (
      tester,
    ) async {
      gaps.gaps = [
        gap('room-Corbeaux', [6], work: 'haikyu'),
      ];
      for (final news in [null, 1]) {
        server.cards = [
          inRoom(
            'Corbeaux',
            work: 'haikyu',
            resume: 7,
            missed: [6],
            newEpisodes: news,
          ),
        ];
        if (news == null) {
          await open(tester);
          Focus.of(tester.element(find.text('Rattraper'))).requestFocus();
          await tester.pumpAndSettle();
        } else {
          await comeBack(tester);
          expect(find.text('Nouvel épisode'), findsOneWidget);
        }
        expect(focused(), contains('home-catch-up'));
      }
    });
  });

  for (final language in AppLanguage.values) {
    for (final size in const [Size(320, 640), Size(1280, 800)]) {
      testWidgets('${language.name} at ${size.width}, text x2: whole', (
        tester,
      ) async {
        server.cards = [
          inRoom('Corbeaux', work: 'haikyu', resume: 24, newEpisodes: 12),
          inRoom('Duo', work: 'dan', resume: 4, newEpisodes: 12),
          alone('frieren', resume: 13, quietSince: ago(400)),
        ];
        await open(tester, language: language, size: size, textScale: 2);
        expect(tester.takeException(), isNull);
        for (final words in switch (language) {
          AppLanguage.fr => ['12 nouveaux épisodes', 'Il y a 57 semaines'],
          AppLanguage.en => ['12 new episodes', '57 weeks ago'],
        }) {
          final all = find.text(words, skipOffstage: false);
          expect(all, findsWidgets);
          for (final text in all.evaluate()) {
            final box = text.findRenderObject()! as RenderBox;
            final right = box.localToGlobal(Offset(box.size.width, 0)).dx;
            expect(right, lessThanOrEqualTo(size.width));
          }
        }
      });
    }
  }
}
