import 'package:flutter_test/flutter_test.dart';
import 'package:tied/data/catalog_repository.dart' show TitleKind;
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/fixtures/fixture_repositories.dart';
import 'package:tied/data/fixtures/fixture_store.dart';
import 'package:tied/data/work_repository.dart';

void main() {
  group('the title shown (QA condition 2)', () {
    const both = WorkTitles(
      title: '86 EIGHTY-SIX',
      titleFr: '86 : version fr',
      originalTitle: '86―エイティシックス―',
    );

    test('French when there is a French title, else the main one', () {
      expect(both.shown('fr'), '86 : version fr');
      expect(both.shown('en'), '86 EIGHTY-SIX');
      expect(const WorkTitles(title: 'Haikyu!!').shown('fr'), 'Haikyu!!');
    });

    test('the original only when it differs from the one shown', () {
      expect(both.original('fr'), '86―エイティシックス―');
      expect(
        const WorkTitles(title: 'K', originalTitle: 'K').original('en'),
        isNull,
      );
      expect(
        const WorkTitles(
          title: 'A',
          titleFr: 'B',
          originalTitle: 'A',
        ).original('en'),
        isNull,
      );
    });

    test('a purged work has no title: unknown, never an empty name', () {
      expect(const WorkTitles().shown('fr'), isNull);
      expect(const WorkTitles().original('fr'), isNull);
    });
  });

  group('fixtures', () {
    late FixtureWorkRepository works;
    setUp(() => works = FixtureWorkRepository(FixtureStore()));

    test('86: specials apart, season 1 in two parts, numbers run on', () async {
      final work = await works.work(Fx.eightySix);
      expect(work.kind, TitleKind.series);
      expect(
        [for (final s in work.segments) (s.seasonNumber, s.partNumber)],
        [(0, null), (1, 1), (1, 2)],
      );
      expect(work.segments.first.isSpecials, isTrue);
      expect(await works.episodeNumbers(work.segments[1]), [
        for (var n = 1; n <= 11; n++) n,
      ]);
      expect(await works.episodeNumbers(work.segments[2]), [
        for (var n = 12; n <= 23; n++) n,
      ]);
      expect(work.numberedEpisodes, 23, reason: 'specials are not counted');
    });

    test('Haikyu!!: four seasons, each numbered from 1, and its specials '
        'as season 0, not a work', () async {
      final work = await works.work(Fx.haikyu);
      expect(
        [for (final s in work.segments) (s.seasonNumber, s.partNumber)],
        [(0, null), (1, null), (2, null), (3, null), (4, null)],
      );
      expect((await works.episodeNumbers(work.segments[2])).first, 1);
      expect(work.numberedEpisodes, 85);
      await expectLater(
        works.work(Fx.haikyuSpecial),
        throwsA(isA<DataNotFoundError>()),
      );
    });

    test('a film has no segment', () async {
      final work = await works.work(Fx.pancreas);
      expect(work.kind, TitleKind.film);
      expect(work.segments, isEmpty);
      expect(work.relations, isEmpty, reason: 'empty means unknown');
    });

    test('a sequel reads from both ends', () async {
      final series = await works.work(Fx.haikyu);
      final film = await works.work(Fx.haikyuFilm);
      expect(series.relations.single.type, RelationType.sequel);
      expect(series.relations.single.fromThisWork, isTrue);
      expect(series.relations.single.workId, Fx.haikyuFilm);
      expect(film.relations.single.fromThisWork, isFalse);
      expect(film.relations.single.workId, Fx.haikyu);
    });

    test('an unknown id is not found', () async {
      await expectLater(
        works.work('fx-title-nope'),
        throwsA(isA<DataNotFoundError>()),
      );
    });
  });
}
