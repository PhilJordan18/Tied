import 'dart:ui' show VoidCallback;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/data_source.dart';
import '../config/session_start.dart';
import '../session/session_gate.dart';
import 'auth_client.dart';
import 'catalog_repository.dart';
import 'data_errors.dart';
import 'fixtures/fixture_auth_client.dart';
import 'fixtures/fixture_data.dart';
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

T _select<T>(
  Ref ref,
  String repository,
  T Function(FixtureStore) fixtures, {
  String deliveredBy = '#72',
}) {
  switch (ref.watch(dataSourceProvider)) {
    case DataSource.fixtures:
      return fixtures(ref.watch(fixtureStoreProvider));
    case DataSource.supabase:
      // No Supabase-backed repository exists before the data contract (#72).
      throw DataSourceNotAvailableError(
        repository: repository,
        deliveredBy: deliveredBy,
      );
  }
}

/// Sign-in operations (#14). One client per `ProviderScope`.
final authClientProvider = Provider<AuthClient>(
  (ref) => _select(ref, 'auth', (_) => FixtureAuthClient(), deliveredBy: '#14'),
);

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

/// Who is signed in (#9). On fixtures, the sample viewer, kept in memory. On
/// Supabase nobody is signed in until #14 delivers the real gate: start-up
/// passes and the sign-in page says that sign-in is not available.
final sessionGateProvider = Provider<SessionGate>((ref) {
  final gate = switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures => MemorySessionGate(
      startSignedOutFromEnvironment() ? null : Fx.phil,
    ),
    DataSource.supabase => MemorySessionGate(),
  };
  ref.onDispose(gate.dispose);
  return gate;
});

/// Signs the sample viewer in, or null when this build has no sample
/// sign-in. Replaced by the sign-in of #14.
final sampleSignInProvider = Provider<VoidCallback?>((ref) {
  final gate = ref.watch(sessionGateProvider);
  if (ref.watch(dataSourceProvider) != DataSource.fixtures ||
      gate is! MemorySessionGate) {
    return null;
  }
  return () => gate.signIn(Fx.phil);
});
