import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_repositories.dart';
import 'package:tied/data/repository_providers.dart';

import 'support.dart';

void main() {
  final providers = <String, ProviderListenable<Object>>{
    'catalog': catalogRepositoryProvider,
    'library': libraryRepositoryProvider,
    'playlist': playlistRepositoryProvider,
    'sessions': sessionsRepositoryProvider,
  };

  test('fixtures: each provider gives the fixture class', () {
    final container = containerOn(DataSource.fixtures);
    expect(
      container.read(catalogRepositoryProvider),
      isA<FixtureCatalogRepository>(),
    );
    expect(
      container.read(libraryRepositoryProvider),
      isA<FixtureLibraryRepository>(),
    );
    expect(
      container.read(roomsRepositoryProvider),
      isA<FixtureRoomsRepository>(),
    );
    expect(
      container.read(playlistRepositoryProvider),
      isA<FixturePlaylistRepository>(),
    );
    expect(
      container.read(sessionsRepositoryProvider),
      isA<FixtureSessionsRepository>(),
    );
    expect(
      container.read(workRepositoryProvider),
      isA<FixtureWorkRepository>(),
    );
  });

  test('supabase: each provider throws the typed error and names the '
      'repository; no fixture is returned instead', () {
    final container = containerOn(DataSource.supabase);
    for (final entry in providers.entries) {
      Object? thrown;
      try {
        container.read(entry.value);
      } on Object catch (error) {
        thrown = error;
      }
      expect(
        '$thrown',
        allOf(
          contains('DataSourceNotAvailableError'),
          contains('the ${entry.key} repository'),
          contains('#72'),
        ),
        reason: entry.key,
      );
    }
  });

  test('without an override the data source is the one of the build', () {
    final container = ProviderContainer.test();
    const raw = String.fromEnvironment(dataSourceVariable);
    if (raw.isEmpty || raw == 'fixtures') {
      expect(container.read(dataSourceProvider), DataSource.fixtures);
    }
  });

  test('the error says what to do', () {
    expect(
      const DataSourceNotAvailableError(
        repository: 'rooms',
        deliveredBy: '#72',
      ).toString(),
      contains('TIED_DATA_SOURCE=fixtures'),
    );
  });
}
