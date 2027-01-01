import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/sessions_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/solo/catch_up_provider.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../solo/solo_support.dart';
import 'home_support.dart';

Finder _key(String name) => find.byKey(ValueKey(name));
final _catchUp = _key('home-catch-up');

/// Rattraper beside the main button of the first card, and the section of the
/// other gaps (#24).
void main() {
  setUpAll(loadTiedFonts);

  late FakeHome server;
  late FakeGaps gaps;
  setUp(() {
    server = FakeHome()..names = {'haikyu': named('Haikyu')};
    gaps = FakeGaps([
      gap('room-Corbeaux', [6, 7], work: 'haikyu'),
      gap('room-Autres', [3], work: 'haikyu'),
    ]);
  });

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

  testWidgets('the viewing of the room of the card goes with the tap', (
    tester,
  ) async {
    server.cards = [
      inRoom('Corbeaux', work: 'haikyu', resume: 8, missed: [6, 7]),
    ];
    await open(tester);
    expect(_catchUp, findsOneWidget);
    await tester.tap(_catchUp);
    await tester.pumpAndSettle();
    expect(
      location(tester),
      '/rooms/room-Corbeaux/catch-up/cycle-room-Corbeaux?from=%2F',
    );
  });

  testWidgets('no gap on the server, or no list: no button, Home stands', (
    tester,
  ) async {
    server.cards = [
      inRoom('Corbeaux', work: 'haikyu', resume: 8, missed: [6, 7]),
    ];
    gaps.laterFailure = const DataFailure(FailureKind.offline);
    gaps.reads = 1;
    await open(tester);
    expect(_catchUp, findsNothing);
    expect(_key('home-main'), findsOneWidget);
    // The card itself, not a page of error that has the same button.
    expect(find.text('HAIKYU'), findsOneWidget);
    expect(find.text('REPRISE · ÉPISODE 8'), findsOneWidget);
  });

  testWidgets('large text: one under the other, and it fits', (tester) async {
    server.cards = [
      inRoom('Corbeaux', work: 'haikyu', resume: 8, missed: [6, 7]),
    ];
    await open(tester, textScale: 2);
    expect(tester.takeException(), isNull);
    expect(
      tester.getTopLeft(_catchUp).dy,
      greaterThan(tester.getBottomLeft(_key('home-main')).dy),
    );
  });

  group('the section', () {
    Finder row(String room, String cycle) => _key('home-gap-$room-$cycle');

    CatchUp of(
      String room,
      String work,
      String cycle,
      List<int> episodes, {
      bool dropped = false,
    }) => CatchUp(
      memberId: 'me',
      roomId: 'room-$room',
      titleId: work,
      cycleId: cycle,
      episodeIds: {for (final n in episodes) n: '$n'},
      dropped: dropped,
    );

    setUp(() {
      server
        ..names = {'haikyu': named('Haikyu'), 'vinland': named('Vinland Saga')}
        ..cards = [
          inRoom('Corbeaux', work: 'haikyu', resume: 8, missed: [6, 7]),
          inRoom('Autres', work: 'haikyu', resume: 4),
        ];
      gaps.gaps = [
        of('Corbeaux', 'haikyu', 'c-h', [6, 7]),
        of('Autres', 'haikyu', 'a-h', [3]),
        of('Corbeaux', 'vinland', 'c-v', [7, 9]),
      ];
    });

    testWidgets('every gap but the first card\'s, by room and viewing', (
      tester,
    ) async {
      await open(tester);
      expect(find.text('À RATTRAPER'), findsOneWidget);
      expect(
        tester.getSemantics(find.text('À RATTRAPER')),
        matchesSemantics(label: 'À rattraper', isHeader: true),
      );
      expect(find.text('Effacé si le salon revoit le titre'), findsOneWidget);
      expect(row('room-Corbeaux', 'c-h'), findsNothing);
      expect(row('room-Autres', 'a-h'), findsOneWidget);
      expect(
        find.descendant(
          of: row('room-Autres', 'a-h'),
          matching: find.bySemanticsLabel(
            'Rattraper, Haikyu, épisode 3, Autres',
          ),
        ),
        findsOneWidget,
      );
      expect(row('room-Corbeaux', 'c-v'), findsOneWidget);
      expect(
        find.descendant(
          of: row('room-Corbeaux', 'c-v'),
          matching: find.bySemanticsLabel(
            'Rattraper, Vinland Saga, épisodes 7 et 9, Corbeaux',
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a title dropped: neither its button nor its row (#26)', (
      tester,
    ) async {
      server.cards.first = inRoom('Corbeaux', work: 'haikyu', resume: 8);
      gaps.gaps = [
        of('Corbeaux', 'haikyu', 'c-h', [6, 7], dropped: true),
        of('Autres', 'haikyu', 'a-h', [3], dropped: true),
        of('Corbeaux', 'vinland', 'c-v', [7, 9]),
      ];
      await open(tester);
      expect(_catchUp, findsNothing);
      expect(row('room-Corbeaux', 'c-h'), findsNothing);
      expect(row('room-Autres', 'a-h'), findsNothing);
      expect(row('room-Corbeaux', 'c-v'), findsOneWidget);

      gaps.gaps.removeLast();
      ProviderScope.containerOf(tester.element(_key('home-main')))
          .invalidate(catchUpsProvider);
      await tester.pumpAndSettle();
      expect(find.text('À RATTRAPER'), findsNothing);
    });

    testWidgets('the title keeps the rest of the row', (tester) async {
      await open(tester);
      final title = find.descendant(
        of: row('room-Corbeaux', 'c-v'),
        matching: find.text('Vinland Saga'),
      );
      // Right after the short mark, not at half the row.
      expect(tester.getTopLeft(title).dx, lessThan(160));
    });

    testWidgets('a long gap and a long title: the title keeps most of it', (
      tester,
    ) async {
      const long =
          'Vinland Saga : une saga très longue qui ne tient pas sur deux lignes';
      server.names['vinland'] = named(long);
      gaps.gaps = [
        of('Corbeaux', 'vinland', 'c-v', [1, 3, 5, 7, 9, 11, 13, 15, 17]),
      ];
      await open(tester);
      final line = row('room-Corbeaux', 'c-v');
      final title = find.descendant(of: line, matching: find.text(long));
      final mark = find.descendant(
        of: line,
        matching: find.textContaining('17'),
      );
      final width = tester.getSize(line).width;
      // The number is capped at 45 % of the row; the title has the rest.
      expect(tester.getSize(mark).width, lessThanOrEqualTo(width * .45));
      // Of the space the two share, the title has more than half.
      expect(
        tester.getSize(title).width,
        greaterThan(tester.getSize(mark).width),
      );
      // Shown whole: never cut after two lines.
      final paragraph = tester.renderObject<RenderParagraph>(title);
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(paragraph.maxLines, isNull);
    });

    testWidgets('a row opens the catch-up of its own viewing', (tester) async {
      await open(tester);
      // The second row: not simply the first one opened.
      await tester.ensureVisible(row('room-Corbeaux', 'c-v'));
      await tester.tap(row('room-Corbeaux', 'c-v'));
      await tester.pumpAndSettle();
      expect(location(tester), '/rooms/room-Corbeaux/catch-up/c-v?from=%2F');
    });

    testWidgets('a name that cannot be read: the row stays', (tester) async {
      server.names = {'haikyu': named('Haikyu')};
      await open(tester);
      expect(
        find.descendant(
          of: row('room-Corbeaux', 'c-v'),
          matching: find.text('Titre inconnu'),
        ),
        findsOneWidget,
      );
      expect(find.text('HAIKYU'), findsWidgets);
    });

    testWidgets('no list: no section, Home stands', (tester) async {
      gaps.laterFailure = const DataFailure(FailureKind.offline);
      gaps.reads = 1;
      await open(tester);
      expect(find.text('À RATTRAPER'), findsNothing);
      expect(_key('home-main'), findsOneWidget);
      // The card itself, not a page of error that has the same button.
      expect(find.text('HAIKYU'), findsOneWidget);
      expect(find.text('REPRISE · ÉPISODE 8'), findsOneWidget);
    });

    testWidgets('read again on return to the app', (tester) async {
      await open(tester);
      gaps.gaps = [
        of('Corbeaux', 'haikyu', 'c-h', [6, 7]),
      ];
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('À RATTRAPER'), findsNothing);
    });

    testWidgets('read again when the gaps are (after a catch-up)', (
      tester,
    ) async {
      await open(tester);
      gaps.gaps = gaps.gaps.take(2).toList();
      ProviderScope.containerOf(tester.element(_key('home-main')))
          .invalidate(catchUpsProvider);
      await tester.pumpAndSettle();
      expect(row('room-Corbeaux', 'c-v'), findsNothing);
      expect(row('room-Autres', 'a-h'), findsOneWidget);
    });

    for (final (language, size, scale) in [
      (AppLanguage.fr, const Size(320, 2400), 2.0),
      (AppLanguage.en, const Size(320, 1600), 1.0),
    ]) {
      testWidgets('${language.name} at ${size.width}, x$scale: it fits', (
        tester,
      ) async {
        gaps.gaps.add(of('Autres', 'vinland', 'a-v', [1, 2, 3, 5, 7, 8, 9]));
        server.names['vinland'] = named(
          'Vinland Saga : la très longue saison deux',
        );
        await open(tester, language: language, size: size, textScale: scale);
        expect(tester.takeException(), isNull);
        final words = tester.widget<Text>(
          find.descendant(
            of: row('room-Autres', 'a-v'),
            matching: find.textContaining('1'),
          ),
        );
        // A range never breaks inside: its spaces do not wrap.
        expect(
          words.data,
          contains(language == AppLanguage.fr ? '7\u00a0À\u00a09' : '7–9'),
        );
      });
    }
  });
}
