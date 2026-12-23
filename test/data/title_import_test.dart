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
      await expectLater(
        import.open('tmdb:tv:1'),
        throwsA(isA<DataNotFoundError>()),
      );
    },
  );
}
