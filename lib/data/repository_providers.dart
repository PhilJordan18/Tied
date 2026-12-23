import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;

import '../config/data_source.dart';
import '../config/public_address.dart';
import '../config/session_start.dart';
import '../session/auth_session_gate.dart';
import '../session/session_gate.dart';
import 'auth_client.dart';
import 'catalog_repository.dart';
import 'data_errors.dart';
import 'fixtures/fixture_auth_client.dart';
import 'fixtures/fixture_data.dart';
import 'fixtures/fixture_providers.dart';
import 'fixtures/fixture_repositories.dart';
import 'fixtures/fixture_store.dart';
import 'invitations_repository.dart';
import 'join_requests_repository.dart';
import 'library_repository.dart';
import 'playlist_repository.dart';
import 'profile_repository.dart';
import 'rooms_repository.dart';
import 'sessions_repository.dart';
import 'supabase/supabase_auth_client.dart';
import 'supabase/supabase_invitations_repository.dart';
import 'supabase/supabase_join_requests_repository.dart';
import 'supabase/supabase_profile_repository.dart';
import 'supabase/supabase_rooms_repository.dart';
import 'supabase/supabase_title_import_repository.dart';
import 'supabase/supabase_title_search_repository.dart';
import 'title_import_repository.dart';
import 'title_search_repository.dart';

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
      // The profile (#15), the rooms and their links (#16) and the
      // requests to join (#17) have one.
      throw DataSourceNotAvailableError(
        repository: repository,
        deliveredBy: '#72',
      );
  }
}

/// The sign-in operations of [source] (#14). On fixtures, the sample viewer
/// is signed in from the start, unless the build asks to start signed out,
/// and every address signs in as that viewer. On Supabase, the SDK must have
/// been started (`startSupabase`).
///
/// `main()` calls it once and gives the result to [authClientProvider], so
/// that the session outlives the `ProviderScope` (see `SessionBoundary`).
AuthClient createAuthClient(DataSource source) => switch (source) {
  DataSource.fixtures => FixtureAuthClient(
    signedInAs: startSignedOutFromEnvironment() ? null : Fx.phil,
    memberIdOf: (_) => Fx.phil,
  ),
  DataSource.supabase => SupabaseAuthClient(Supabase.instance.client.auth),
};

final authClientProvider = Provider<AuthClient>(
  (ref) => createAuthClient(ref.watch(dataSourceProvider)),
);

final catalogRepositoryProvider = Provider<CatalogRepository>(
  (ref) => _select(ref, 'catalog', FixtureCatalogRepository.new),
);

/// Title search (#33): on Supabase, through the `catalog` function (#32).
final titleSearchRepositoryProvider = Provider<TitleSearchRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures => FixtureTitleSearchRepository(
      ref.watch(fixtureStoreProvider),
    ),
    DataSource.supabase => SupabaseTitleSearchRepository(
      Supabase.instance.client,
    ),
  },
);

/// Opening a search result saves its work (#32 slice 2).
final titleImportRepositoryProvider = Provider<TitleImportRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures => FixtureTitleImportRepository(
      ref.watch(fixtureStoreProvider),
    ),
    DataSource.supabase => SupabaseTitleImportRepository(
      Supabase.instance.client,
    ),
  },
);

final libraryRepositoryProvider = Provider<LibraryRepository>(
  (ref) => _select(ref, 'library', FixtureLibraryRepository.new),
);

final profileRepositoryProvider = Provider<ProfileRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures => FixtureProfileRepository(
      ref.watch(fixtureStoreProvider),
    ),
    DataSource.supabase => SupabaseProfileRepository(Supabase.instance.client),
  },
);

final roomsRepositoryProvider = Provider<RoomsRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures => FixtureRoomsRepository(
      ref.watch(fixtureStoreProvider),
    ),
    DataSource.supabase => SupabaseRoomsRepository(Supabase.instance.client),
  },
);

final invitationsRepositoryProvider = Provider<InvitationsRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures => FixtureInvitationsRepository(
      ref.watch(fixtureStoreProvider),
    ),
    DataSource.supabase => SupabaseInvitationsRepository(
      Supabase.instance.client,
    ),
  },
);

final joinRequestsRepositoryProvider = Provider<JoinRequestsRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures => FixtureJoinRequestsRepository(
      ref.watch(fixtureStoreProvider),
    ),
    DataSource.supabase => SupabaseJoinRequestsRepository(
      Supabase.instance.client,
    ),
  },
);

/// Whether what a room watches can be read. Until playlists, sessions and
/// titles have a Supabase-backed repository, a room shows no title, and never
/// says that nothing is playing (#16).
final roomTitlesAvailableProvider = Provider<bool>(
  (ref) => ref.watch(dataSourceProvider) == DataSource.fixtures,
);

/// The start of an invitation link, or null when the build does not say.
final publicAddressProvider = Provider<Uri?>(
  (ref) => publicAddressFromEnvironment(),
);

final playlistRepositoryProvider = Provider<PlaylistRepository>(
  (ref) => _select(ref, 'playlist', FixturePlaylistRepository.new),
);

final sessionsRepositoryProvider = Provider<SessionsRepository>(
  (ref) => _select(ref, 'sessions', FixtureSessionsRepository.new),
);

/// Who is signed in (#9): whoever [authClientProvider] says (#14).
final sessionGateProvider = Provider<SessionGate>((ref) {
  final gate = AuthSessionGate(ref.watch(authClientProvider));
  ref.onDispose(gate.dispose);
  return gate;
});
