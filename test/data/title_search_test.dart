import 'package:flutter_test/flutter_test.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/data/catalog_repository.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/title_search_repository.dart';

import 'support.dart';

/// Slice 1 of #33 on fixtures: the three investigation titles of the issue,
/// a one-letter title, the homonyms and the interface language.
void main() {
  late TitleSearchRepository search;

  setUp(() {
    search = containerOn(DataSource.fixtures)
        .read(titleSearchRepositoryProvider);
  });

  Future<List<String>> keys(
    String query, {
    String languageCode = 'en',
  }) async => [
    for (final result in await search.search(query, languageCode: languageCode))
      result.key,
  ];

  for (final query in [
    'Je veux manger ton pancréas',
    'Kimi no Suizō o Tabetai',
    'kimi no suizo o tabetai',
    'I Want to Eat Your Pancreas',
    '君の膵臓',
  ]) {
    test('"$query" finds the animated Pancreas film', () async {
      expect(await keys(query), contains(Fx.pancreas));
    });
  }

  test('the animated and the live-action films are both kept, '
      'told apart by year and the animation flag', () async {
    final results = await search.search('pancreas', languageCode: 'en');
    final films = {for (final result in results) result.key: result};
    expect(films[Fx.pancreas]!.animation, isTrue);
    expect(films[Fx.pancreas]!.year, 2018);
    expect(films[Fx.pancreas]!.kind, TitleKind.film);
    expect(films['fx-title-pancreas-live-action']!.animation, isFalse);
    expect(films['fx-title-pancreas-live-action']!.year, 2017);
  });

  test('a one-letter title can be found', () async {
    expect(await keys('K'), contains('fx-title-k'));
  });

  test('titles follow the interface language', () async {
    final [fr, ...] = await search.search('pancreas', languageCode: 'fr');
    expect(fr.title, 'Je veux manger ton pancréas');
    final [en, ...] = await search.search('pancreas', languageCode: 'en');
    expect(en.title, 'I Want to Eat Your Pancreas');
  });

  test('a blank query finds nothing', () async {
    expect(await keys('   '), isEmpty);
  });

  test('folding ignores case, accents, macrons and extra spaces', () {
    expect(foldForSearch('  Kimi no  SUIZŌ '), 'kimi no suizo');
    expect(foldForSearch('Pancréas'), 'pancreas');
    expect(foldForSearch('君の膵臓'), '君の膵臓');
  });
}
