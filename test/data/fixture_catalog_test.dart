import 'package:flutter_test/flutter_test.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/data/catalog_repository.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/repository_providers.dart';

import 'support.dart';

/// First acceptance criterion of #7: the fixtures cover a film, a
/// multi-season series, a special and a sequel.
void main() {
  late CatalogRepository catalog;

  setUp(() {
    catalog = containerOn(DataSource.fixtures).read(catalogRepositoryProvider);
  });

  test('a film is one unit without seasons', () async {
    final film = await catalog.title(Fx.pancreas);
    expect(film.kind, TitleKind.film);
    expect(film.episodeCount, 1);
    expect(film.seasons, isEmpty);
    expect(film.relation, isNull);
  });

  test('a multi-season series numbers its episodes across seasons', () async {
    final series = await catalog.title(Fx.haikyu);
    expect(series.kind, TitleKind.series);
    expect(series.seasons.length, greaterThan(1));
    var next = 1;
    for (final season in series.seasons) {
      expect(season.firstEpisode, next);
      next = season.lastEpisode + 1;
    }
    expect(next - 1, series.episodeCount);
  });

  test('a special and a sequel are attached to their series', () async {
    final related = await catalog.relatedTitles(Fx.haikyu);
    expect(
      {for (final title in related) title.id: title.relation!.kind},
      {
        Fx.haikyuSpecial: TitleRelationKind.special,
        Fx.haikyuFilm: TitleRelationKind.sequel,
      },
    );
    expect((await catalog.title(Fx.haikyuSpecial)).kind, TitleKind.special);
    expect(await catalog.relatedTitles(Fx.eightySix), isEmpty);
  });

  test(
    'every title is listed once, with an opaque fixture identifier',
    () async {
      final titles = await catalog.titles();
      expect(titles.map((title) => title.id).toSet().length, titles.length);
      expect(titles.every((title) => title.id.startsWith('fx-')), isTrue);
      expect(titles.map((title) => title.name), contains('86'));
    },
  );

  test('an offer is unknown, which is not "confirmed unavailable"', () async {
    expect(
      await catalog.offerAvailability(Fx.eightySix, countryCode: 'CA'),
      OfferAvailability.unknown,
    );
  });

  test('an unknown title is an error, not an empty answer', () async {
    await expectLater(
      catalog.title('fx-title-none'),
      throwsA(isA<DataNotFoundError>()),
    );
    await expectLater(
      catalog.relatedTitles('fx-title-none'),
      throwsA(isA<DataNotFoundError>()),
    );
    expect(
      const DataNotFoundError('title', 'x').toString(),
      'DataNotFoundError: no title "x".',
    );
  });
}
