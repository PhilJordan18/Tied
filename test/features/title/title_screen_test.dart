import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:tied/components/poster.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/data/catalog_repository.dart' show TitleKind;
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/playlist_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/title_import_repository.dart';
import 'package:tied/data/work_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/title/title_screen.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';
import '../rooms/playlist_support.dart';
import '../rooms/support.dart' show FakeServer;

final fr = l10nOf(AppLanguage.fr);
final en = l10nOf(AppLanguage.en);

/// A work source the test shapes, counting its reads.
class _Works implements WorkRepository {
  _Works(this.onWork, {this.onNumbers});

  final Future<Work> Function(String id) onWork;
  final Future<List<int?>> Function(WorkSegment segment)? onNumbers;
  var reads = 0;

  @override
  Future<Work> work(String workId) {
    reads++;
    return onWork(workId);
  }

  @override
  Future<Map<String, WorkTitles>> titles(Set<String> workIds) =>
      throw UnimplementedError();

  @override
  Future<List<int?>> episodeNumbers(WorkSegment segment) =>
      onNumbers?.call(segment) ??
      Future.value([for (var i = 1; i <= segment.episodeCount; i++) i]);

  @override
  Future<List<WorkEpisode>> episodes(String workId) =>
      throw UnimplementedError('not read by the title page');
}

class _Imports implements TitleImportRepository {
  _Imports(this.onRefresh);

  final Future<void> Function() onRefresh;

  @override
  Future<String> open(String key) => throw UnimplementedError();

  @override
  Future<void> refresh(String workId) => onRefresh();
}

const _series = Work(
  id: 'w1',
  kind: TitleKind.series,
  titles: WorkTitles(title: 'Show'),
  segments: [
    WorkSegment(id: 's1', seasonNumber: 1, episodeCount: 12),
    WorkSegment(id: 's2', seasonNumber: 2, episodeCount: 0),
  ],
);

void main() {
  setUpAll(loadTiedFonts);

  Future<void> open(
    WidgetTester tester,
    String id, {
    AppLanguage language = AppLanguage.fr,
    WorkRepository? works,
    TitleImportRepository? imports,
    Size size = const Size(390, 844),
    double textScale = 1,
    bool playlist = false,
    List<Override> overrides = const [],
  }) => pumpApp(
    tester,
    language: language,
    location: '/titles/$id',
    size: size,
    textScale: textScale,
    overrides: [
      playlistShownProvider.overrideWithValue(playlist),
      ...overrides,
      if (works != null) workRepositoryProvider.overrideWithValue(works),
      if (imports != null)
        titleImportRepositoryProvider.overrideWithValue(imports),
    ],
  );

  Finder fold(String id) => find.byKey(ValueKey('fold-$id'));

  testWidgets('86: two parts numbered on, specials apart, sequel unknown', (
    tester,
  ) async {
    await open(tester, Fx.eightySix);
    expect(find.text(fr.titleSeasonPart(1, 1).toUpperCase()), findsOneWidget);
    expect(find.text(fr.titleSeasonPart(1, 2).toUpperCase()), findsOneWidget);
    expect(find.text('1 à 11'), findsOneWidget);
    expect(find.text('12 à 23'), findsOneWidget);
    // The five specials are never counted in a fold.
    expect(find.text(fr.titleSpecialsCount(5)), findsOneWidget);
    expect(find.text(fr.titleSeason(0).toUpperCase()), findsNothing);
    expect(find.text(fr.titleRelationSequel), findsOneWidget);
    expect(find.text(fr.titleSequelUnknown), findsOneWidget);
    expect(find.textContaining('Aucun'), findsNothing);
  });

  testWidgets('a fold opens on its numbers and says it is open', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await open(tester, Fx.eightySix);
    final part2 = fold('${Fx.eightySix}/1/2');
    expect(
      tester.getSemantics(part2).flagsCollection.isExpanded.toBoolOrNull(),
      false,
    );
    expect(
      tester.getSemantics(part2).label,
      fr.titleFoldSpoken(fr.titleSeasonPart(1, 2), '12 à 23'),
    );
    expect(find.text('17'), findsNothing, reason: 'closed by default');
    await tester.tap(part2);
    await tester.pumpAndSettle();
    for (final n in [12, 17, 23]) {
      expect(find.text('$n'), findsOneWidget);
    }
    expect(find.text('11'), findsNothing);
    expect(
      tester.getSemantics(part2).flagsCollection.isExpanded.toBoolOrNull(),
      true,
    );
    semantics.dispose();
  });

  testWidgets('a sequel opens the other work, which reads it as before; '
      'back leads to the search', (tester) async {
    await open(tester, Fx.haikyu);
    for (final season in [1, 2, 3, 4]) {
      expect(find.text(fr.titleSeason(season).toUpperCase()), findsOneWidget);
    }
    expect(find.text(fr.titleSpecialsCount(2)), findsOneWidget);
    expect(find.text(fr.titleSequelUnknown), findsNothing);
    await tester.tap(find.byKey(const ValueKey('relation-${Fx.haikyuFilm}')));
    await tester.pumpAndSettle();
    expect(location(tester), '/titles/${Fx.haikyuFilm}');
    expect(find.text(fr.searchFilm.toUpperCase()), findsOneWidget);
    expect(find.text(fr.titleRelationPrequel), findsOneWidget);
    // Only "Avant" is known: the sequel is still unknown, never "none".
    expect(find.text(fr.titleRelationSequel), findsOneWidget);
    expect(find.text(fr.titleSequelUnknown), findsOneWidget);
    expect(find.text(fr.titleSpecials), findsNothing, reason: 'a film');
    await tester.tap(find.text(fr.shellBackLink(fr.titleBack)));
    await tester.pumpAndSettle();
    expect(location(tester), '/discover');
  });

  testWidgets('Android back from a related title leads to the search', (
    tester,
  ) async {
    await open(tester, Fx.haikyu);
    await tester.tap(find.byKey(const ValueKey('relation-${Fx.haikyuFilm}')));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(location(tester), '/discover');
  });

  testWidgets('in English', (tester) async {
    await open(tester, Fx.eightySix, language: AppLanguage.en);
    expect(find.text('SEASON 1, PART 2'), findsOneWidget);
    expect(find.text(en.titleRange(12, 23)), findsOneWidget);
    expect(find.text(en.titleRelationSequel), findsOneWidget);
    expect(find.text(en.titleSpecialsCount(5)), findsOneWidget);
  });

  testWidgets('an unknown id says so and leads back to the search', (
    tester,
  ) async {
    await open(tester, 'nope');
    expect(find.text(fr.loadErrorTitle), findsOneWidget);
    expect(find.text(fr.errorNotFound), findsOneWidget);
    await tester.tap(find.text(fr.titleBackSpoken));
    await tester.pumpAndSettle();
    expect(location(tester), '/discover');
  });

  testWidgets('a failed read offers to try again', (tester) async {
    var fail = true;
    final works = _Works(
      (_) => fail
          ? Future.error(const DataFailure(FailureKind.offline))
          : Future.value(_series),
    );
    await open(tester, 'w1', works: works);
    expect(find.text(fr.errorOffline), findsOneWidget);
    fail = false;
    await tester.tap(find.text(fr.loadErrorRetry));
    await tester.pumpAndSettle();
    expect(find.text('SHOW'), findsWidgets);
  });

  testWidgets('the title page shows the poster of the work, and the tile '
      'of a purged one (#204)', (tester) async {
    for (final (path, wide) in [
      ('/show.jpg', false),
      (null, false),
      ('/show.jpg', true),
    ]) {
      final works = _Works(
        (_) async => Work(
          id: 'w1',
          kind: TitleKind.series,
          titles: const WorkTitles(title: 'Show'),
          posterPath: path,
          segments: _series.segments,
        ),
      );
      await open(
        tester,
        'w1',
        works: works,
        size: wide ? const Size(1280, 900) : const Size(390, 844),
      );
      final poster = tester.widget<Poster>(find.byType(Poster));
      expect(poster.file, path, reason: wide ? 'wide' : 'phone');
      expect(tester.getSize(find.byType(Poster)), const Size(100, 150));
    }
  });

  testWidgets('unknown values are written as unknown, never left out', (
    tester,
  ) async {
    final works = _Works(
      (_) async => const Work(
        id: 'w1',
        kind: TitleKind.series,
        titles: WorkTitles(),
        segments: [WorkSegment(id: 's1', seasonNumber: 1, episodeCount: 0)],
      ),
    );
    await open(tester, 'w1', works: works);
    expect(find.text(fr.titleUnknown.toUpperCase()), findsWidgets);
    expect(find.text(fr.titleCountUnknown), findsOneWidget);
    expect(find.text(fr.titleSpecialsUnknown), findsOneWidget);
    expect(find.text(fr.titleSequelUnknown), findsOneWidget);
  });

  testWidgets('a successful refresh reads the work again; a failed one '
      'leaves it on screen', (tester) async {
    final done = _Works((_) async => _series);
    await open(tester, 'w1', works: done, imports: _Imports(() async {}));
    expect(done.reads, 2);

    final failed = _Works((_) async => _series);
    await open(
      tester,
      'w1',
      works: failed,
      imports: _Imports(
        () => Future.error(const DataFailure(FailureKind.server)),
      ),
    );
    expect(failed.reads, 1);
    expect(find.text('SHOW'), findsWidgets);
    expect(find.text(fr.loadErrorTitle), findsNothing);
  });

  testWidgets('a fold whose numbers fail offers to try again', (tester) async {
    var calls = 0;
    final works = _Works(
      (_) async => _series,
      onNumbers: (_) {
        calls++;
        return Future.error(const DataFailure(FailureKind.timeout));
      },
    );
    await open(tester, 'w1', works: works);
    await tester.tap(fold('s1'));
    await tester.pumpAndSettle();
    expect(find.text(fr.errorTimeout), findsOneWidget);
    await tester.tap(find.text(fr.loadErrorRetry));
    await tester.pumpAndSettle();
    expect(calls, 2);
  });

  testWidgets('a long season builds its numbers only when opened', (
    tester,
  ) async {
    final works = _Works(
      (_) async => const Work(
        id: 'w1',
        kind: TitleKind.series,
        titles: WorkTitles(title: 'Long'),
        segments: [WorkSegment(id: 'big', seasonNumber: 1, episodeCount: 1219)],
      ),
    );
    await open(tester, 'w1', works: works);
    expect(find.text('1 à 1219'), findsOneWidget);
    expect(find.text('1219'), findsNothing);
    await tester.tap(fold('big'));
    await tester.pumpAndSettle();
    expect(find.text('1'), findsOneWidget);
  });

  for (final (name, size, scale) in [
    ('text at 200 %', const Size(390, 844), 2.0),
    ('a wide window', const Size(1280, 800), 1.0),
  ]) {
    testWidgets('$name lays out without overflow, a season open', (
      tester,
    ) async {
      await open(tester, Fx.eightySix, size: size, textScale: scale);
      expect(tester.takeException(), isNull);
      expect(find.text('12 à 23'), findsOneWidget);
      // The first fold of a wide window carries the band behind the tile.
      await tester.tap(fold('${Fx.eightySix}/1/1'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('11'), findsOneWidget);
    });
  }

  testWidgets('a screen reader can open a fold and a relation', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, Fx.haikyu);
    final season = fr.titleFoldSpoken(fr.titleSeason(1), '1 à 25');
    tester.semantics.tap(find.semantics.byLabel(season));
    await tester.pumpAndSettle();
    expect(find.text('17'), findsOneWidget);
    tester.semantics.tap(
      find.semantics.byLabel(
        '${fr.titleRelationSequel}, Haikyu!! The Dumpster Battle',
      ),
    );
    await tester.pumpAndSettle();
    expect(location(tester), '/titles/${Fx.haikyuFilm}');
    semantics.dispose();
  });

  testWidgets('the heading and a single fold are separate elements', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final works = _Works(
      (_) async => const Work(
        id: 'w1',
        kind: TitleKind.series,
        titles: WorkTitles(title: 'Show'),
        segments: [WorkSegment(id: 's1', seasonNumber: 1, episodeCount: 12)],
      ),
    );
    await open(tester, 'w1', works: works);
    expect(
      tester.getSemantics(fold('s1')).label,
      fr.titleFoldSpoken(fr.titleSeason(1), '1 à 12'),
    );
    // The heading is its own element, apart from the fold.
    expect(
      find.semantics.byPredicate(
        (node) =>
            node.label.startsWith('Show') && !node.label.contains('Saison'),
      ),
      findsOne,
    );
    semantics.dispose();
  });

  test('a segment read again is the same segment', () {
    const a = WorkSegment(id: 's', seasonNumber: 1, episodeCount: 3);
    const b = WorkSegment(id: 's', seasonNumber: 1, episodeCount: 3);
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(
      a == const WorkSegment(id: 's', seasonNumber: 1, episodeCount: 4),
      isFalse,
    );
  });

  // On the page, the tile is the only text that never scales.
  Iterable<Text> tiles(WidgetTester tester) => tester
      .widgetList<Text>(
        find.descendant(
          of: find.byType(TitleScreen),
          matching: find.byType(Text),
        ),
      )
      .where((t) => t.textScaler == TextScaler.noScaling);

  testWidgets('a title without spaces keeps a readable size on the tile', (
    tester,
  ) async {
    final works = _Works(
      (_) async => Work(
        id: 'w1',
        kind: TitleKind.series,
        titles: WorkTitles(title: 'ハイキュー' * 8),
        segments: const [
          WorkSegment(id: 's1', seasonNumber: 1, episodeCount: 3),
        ],
      ),
    );
    await open(tester, 'w1', works: works);
    expect(tester.takeException(), isNull);
    expect(tiles(tester).single.style!.fontSize, greaterThanOrEqualTo(14));
  });

  testWidgets('a wide window keeps the tile when no season is numbered', (
    tester,
  ) async {
    final works = _Works(
      (_) async => const Work(
        id: 'w1',
        kind: TitleKind.series,
        titles: WorkTitles(title: 'Only specials'),
        segments: [WorkSegment(id: 's0', seasonNumber: 0, episodeCount: 2)],
      ),
    );
    await open(tester, 'w1', works: works, size: const Size(1280, 800));
    expect(tester.takeException(), isNull);
    expect(tiles(tester), hasLength(1));
  });

  final propose = find.byKey(const ValueKey('propose-to-room'));
  // « J'ai regardé » (#49), after it in the same bar.
  final watched = find.byKey(const ValueKey('watched-alone'));
  final corbeaux = find.byKey(const ValueKey('propose-room-${Fx.lesCorbeaux}'));

  testWidgets('no way to propose while the playlist is off', (tester) async {
    await open(tester, Fx.eightySix);
    expect(propose, findsNothing);
  });

  testWidgets('by screen reader: proposed from its page, the title is in the '
      'room', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(
      tester,
      Fx.eightySix,
      playlist: true,
      size: const Size(390, 1400),
    );
    tester.semantics.tap(find.semantics.byLabel(fr.playlistProposeTo));
    await tester.pumpAndSettle();
    tester.semantics.tap(find.semantics.byLabel('Les Corbeaux'));
    await tester.pumpAndSettle();
    expect(find.text(fr.playlistProposedIn('Les Corbeaux')), findsOneWidget);
    GoRouter.of(tester.element(propose)).go('/rooms/${Fx.lesCorbeaux}');
    await tester.pumpAndSettle();
    expect(find.text('86 EIGHTY-SIX'), findsOneWidget);
    expect(find.text(fr.playlistByYou), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('without a display name, its page comes first and leads back', (
    tester,
  ) async {
    final playlists = FakePlaylists()
      ..failures['propose'] = const PlaylistRefused(
        PlaylistRefusal.displayNameRequired,
      );
    await open(
      tester,
      Fx.eightySix,
      playlist: true,
      overrides: [
        playlistRepositoryProvider.overrideWithValue(playlists),
        profileRepositoryProvider.overrideWithValue(FakeProfiles()),
      ],
    );
    await tester.tap(propose);
    await tester.pumpAndSettle();
    await tester.tap(corbeaux);
    await tester.pumpAndSettle();
    expect(
      GoRouter.of(tester.element(find.byType(TextField))).state.uri.toString(),
      AppPaths.nameFrom(AppPaths.title(Fx.eightySix)),
    );
  });

  testWidgets('in no room: the page that creates one', (tester) async {
    await open(
      tester,
      Fx.eightySix,
      playlist: true,
      overrides: [
        roomsRepositoryProvider.overrideWithValue(FakeServer()),
        playlistRepositoryProvider.overrideWithValue(FakePlaylists()),
      ],
    );
    await tester.tap(propose);
    await tester.pumpAndSettle();
    await tester.tap(find.text(fr.roomCreate));
    await tester.pumpAndSettle();
    expect(location(tester), '/rooms/new');
  });

  for (final (name, size, scale) in [
    ('a phone', const Size(390, 844), 1.0),
    ('a small phone, text doubled', const Size(320, 640), 2.0),
    ('a wide window', const Size(1280, 800), 1.0),
  ]) {
    testWidgets('$name: the button waits under the page, which scrolls whole '
        'above it', (tester) async {
      await open(
        tester,
        Fx.haikyu,
        playlist: true,
        size: size,
        textScale: scale,
      );
      final list = find.byType(ListView);
      final button = tester.getRect(propose);
      expect(tester.getRect(list).bottom, button.top - 14);
      final mine = tester.getRect(find.byKey(const ValueKey('my-list-button')));
      expect(mine.right, size.width - 24);
      if (scale == 1) {
        expect(tester.getRect(watched).right, mine.left - 10);
      }
      if (size.width < 720) {
        expect(button.left, 24);
      } else {
        // Under the right column only, where its text starts.
        expect(
          button.left,
          tester.getRect(find.textContaining(fr.searchSeries)).left,
        );
      }
      await tester.drag(list, const Offset(0, -5000));
      await tester.pumpAndSettle();
      expect(tester.getRect(propose), button, reason: 'it does not scroll');
      expect(
        tester.getRect(find.text(fr.titleSpecials)).bottom,
        lessThan(tester.getRect(list).bottom),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(propose);
      await tester.pumpAndSettle();
      final room = find.byKey(const ValueKey('propose-room-${Fx.nousDeux}'));
      await tester.ensureVisible(room);
      await tester.pumpAndSettle();
      await tester.tap(room);
      await tester.pumpAndSettle();
      expect(find.text(fr.playlistProposedIn('Nous deux')), findsOneWidget);
    });
  }

  testWidgets('switched off, the page goes down to the tabs', (tester) async {
    await open(tester, Fx.haikyu);
    final off = tester.getRect(find.byType(ListView)).bottom;
    await open(tester, Fx.haikyu, playlist: true);
    expect(off, tester.getRect(watched).bottom + 18);
  });

  testWidgets('a season reached with Tab is clear of the button', (
    tester,
  ) async {
    await open(tester, Fx.haikyu, playlist: true, size: const Size(390, 500));
    final last = fold('${Fx.haikyu}/4/1');
    final inside = find.descendant(of: last, matching: find.byType(Text));
    var tabs = 0;
    // Not built before it comes near.
    while (inside.evaluate().isEmpty ||
        !Focus.of(tester.element(inside.first)).hasFocus) {
      expect(tabs++, lessThan(20));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    expect(
      tester.getRect(last).bottom,
      lessThanOrEqualTo(tester.getRect(find.byType(ListView)).bottom),
    );
  });

  testWidgets('turning a tablet keeps what the button says', (tester) async {
    await open(
      tester,
      Fx.eightySix,
      playlist: true,
      size: const Size(820, 1180),
    );
    await tester.tap(propose);
    await tester.pumpAndSettle();
    await tester.tap(corbeaux);
    await tester.pumpAndSettle();
    tester.view.physicalSize =
        const Size(1180, 820) * tester.view.devicePixelRatio;
    await tester.pumpAndSettle();
    expect(find.text(fr.playlistProposedIn('Les Corbeaux')), findsOneWidget);
  });

  testWidgets('320 px, text doubled: no word of the button is cut', (
    tester,
  ) async {
    await open(
      tester,
      Fx.eightySix,
      playlist: true,
      size: const Size(320, 900),
      textScale: 2,
    );
    void whole(String text) {
      final words = tester.renderObject<RenderParagraph>(find.text(text));
      expect(
        words.getMinIntrinsicWidth(double.infinity),
        lessThanOrEqualTo(words.size.width),
      );
    }

    await tester.ensureVisible(propose);
    await tester.pumpAndSettle();
    whole(fr.playlistProposeTo);
    await tester.tap(propose);
    await tester.pumpAndSettle();
    await tester.tap(corbeaux);
    await tester.pumpAndSettle();
    whole(fr.playlistProposedIn('Les Corbeaux'));
  });

  testWidgets('320 px, text doubled, the longest room name: two lines and the '
      'mark, read out whole', (tester) async {
    final semantics = tester.ensureSemantics();
    final name = ('Les cinéphiles du samedi soir à la maison ' * 3).substring(
      0,
      120,
    );
    await open(
      tester,
      Fx.eightySix,
      playlist: true,
      size: const Size(320, 640),
      textScale: 2,
      overrides: [
        roomsRepositoryProvider.overrideWithValue(
          FakeServer()..addRoom('r', name, others: 1),
        ),
        playlistRepositoryProvider.overrideWithValue(FakePlaylists()),
      ],
    );
    await tester.tap(propose);
    await tester.pumpAndSettle();
    final room = find.byKey(const ValueKey('propose-room-r'));
    await tester.ensureVisible(room);
    await tester.pumpAndSettle();
    await tester.tap(room);
    await tester.pumpAndSettle();
    final said = fr.playlistProposedIn(name);
    final words = tester.renderObject<RenderParagraph>(find.text(said));
    expect(words.didExceedMaxLines, isTrue);
    expect(
      words.size.height,
      2 * words.getFullHeightForCaret(const TextPosition(offset: 0)),
    );
    final button = tester.getRect(propose);
    final mark = tester.getRect(
      find.descendant(of: propose, matching: find.byIcon(Icons.check)),
    );
    expect(button.contains(mark.topLeft), isTrue);
    expect(button.contains(mark.bottomRight), isTrue);
    expect(find.semantics.byLabel(said), findsOne);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('a long word is written smaller on the tile, never cut', (
    tester,
  ) async {
    await open(tester, Fx.haikyuFilm);
    final tile = tiles(tester).single;
    final base = Theme.of(tester.element(find.byWidget(tile)))
        .textTheme
        .headlineSmall!
        .fontSize!;
    // "DUMPSTER" does not fit at the base size.
    expect(tile.style!.fontSize, lessThan(base));
    expect(tile.style!.fontSize, greaterThanOrEqualTo(14));
  });
}
