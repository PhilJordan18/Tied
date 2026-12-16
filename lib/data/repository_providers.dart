import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/data_source.dart';
import 'catalog_repository.dart';
import 'data_errors.dart';
import 'fixtures/fixture_providers.dart';
import 'fixtures/fixture_repositories.dart';
import 'fixtures/fixture_store.dart';
import 'library_repository.dart';
import 'playlist_repository.dart';
import 'rooms_repository.dart';
import 'sessions_repository.dart';

/// The single switch between fixtures and real sources (decision record
/// 0004). This is the only file outside `lib/data/fixtures/` allowed to
/// import a fixture: screens and feature providers read the providers below
/// and see interfaces only.

/// The data source of this build. A wrong `TIED_DATA_SOURCE` throws a
/// `DataSourceConfigurationError` here.
final dataSourceProvider = Provider<DataSource>(
  (ref) => dataSourceFromEnvironment(),
);

T _select<T>(Ref ref, String repository, T Function(FixtureStore) fixtures) {
  switch (ref.watch(dataSourceProvider)) {
    case DataSource.fixtures:
      return fixtures(ref.watch(fixtureStoreProvider));
    case DataSource.supabase:
      // No Supabase-backed repository exists before the data contract (#72).
      throw DataSourceNotAvailableError(
        repository: repository,
        deliveredBy: '#72',
      );
  }
}

final catalogRepositoryProvider = Provider<CatalogRepository>(
  (ref) => _select(ref, 'catalog', FixtureCatalogRepository.new),
);

final libraryRepositoryProvider = Provider<LibraryRepository>(
  (ref) => _select(ref, 'library', FixtureLibraryRepository.new),
);

final roomsRepositoryProvider = Provider<RoomsRepository>(
  (ref) => _select(ref, 'rooms', FixtureRoomsRepository.new),
);

final playlistRepositoryProvider = Provider<PlaylistRepository>(
  (ref) => _select(ref, 'playlist', FixturePlaylistRepository.new),
);

final sessionsRepositoryProvider = Provider<SessionsRepository>(
  (ref) => _select(ref, 'sessions', FixtureSessionsRepository.new),
);
