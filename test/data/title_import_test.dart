import 'package:flutter_test/flutter_test.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/fixtures/fixture_repositories.dart';
import 'package:tied/data/fixtures/fixture_store.dart';

void main() {
  test(
    'a fixture search result opens as the fixture title of its key',
    () async {
      final import = FixtureTitleImportRepository(FixtureStore());
      expect(await import.open(Fx.eightySix), Fx.eightySix);
      await import.refresh(Fx.eightySix);
    },
  );

  test(
    'an unknown key fails with the typed not-found, never a title',
    () async {
      final import = FixtureTitleImportRepository(FixtureStore());
      await expectLater(
        import.open('tmdb:tv:1'),
        throwsA(isA<DataNotFoundError>()),
      );
    },
  );

  // The two lists must not drift apart silently: every search key either
  // opens a fixture title of that id, or fails as not found.
  test('every fixture search key matches a fixture title, or none', () async {
    final import = FixtureTitleImportRepository(FixtureStore());
    final titles = {for (final title in Fx.titles) title.id};
    for (final entry in Fx.searchEntries) {
      final key = entry.byLanguage.values.first.key;
      expect(entry.byLanguage.values.map((result) => result.key).toSet(), {
        key,
      }, reason: 'one key per entry, in every language');
      if (titles.contains(key)) {
        expect(await import.open(key), key);
      } else {
        await expectLater(
          import.open(key),
          throwsA(
            isA<DataFailure>().having(
              (failure) => failure.kind,
              'kind',
              FailureKind.notFound,
            ),
          ),
          reason: key,
        );
      }
    }
    expect(
      Fx.searchEntries.where(
        (entry) => titles.contains(entry.byLanguage.values.first.key),
      ),
      hasLength(greaterThanOrEqualTo(3)),
      reason: 'the animated works found by search are fixture titles',
    );
  });
}
