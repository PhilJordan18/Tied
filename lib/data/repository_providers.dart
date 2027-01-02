import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;

import '../config/data_source.dart';
import '../config/playlist.dart';
import '../config/public_address.dart';
import '../config/session_start.dart';
import '../session/auth_session_gate.dart';
import '../session/session_gate.dart';
import 'archive_repository.dart';
import 'auth_client.dart';
import 'catalog_repository.dart';
import 'corrections_repository.dart';
import 'deletions_repository.dart';
import 'data_errors.dart';
import 'fixtures/fixture_auth_client.dart';
import 'fixtures/fixture_data.dart';
import 'fixtures/fixture_providers.dart';
import 'fixtures/fixture_repositories.dart';
import 'history_repository.dart';
import 'invitations_repository.dart';
import 'join_requests_repository.dart';
import 'library_repository.dart';
import 'my_list_repository.dart';
import 'notifications_repository.dart';
import 'playlist_repository.dart';
import 'profile_repository.dart';
import 'resumes_repository.dart';
import 'rewatch_repository.dart';
import 'rooms_repository.dart';
import 'sessions_repository.dart';
import 'solo_repository.dart';
import 'supabase/supabase_archive_repository.dart';
import 'supabase/supabase_auth_client.dart';
import 'supabase/supabase_corrections_repository.dart';
import 'supabase/supabase_deletions_repository.dart';
import 'supabase/supabase_history_repository.dart';
import 'supabase/supabase_invitations_repository.dart';
import 'supabase/supabase_join_requests_repository.dart';
import 'supabase/supabase_my_list_repository.dart';
import 'supabase/supabase_notifications_repository.dart';
import 'supabase/supabase_playlist_repository.dart';
import 'supabase/supabase_profile_repository.dart';
import 'supabase/supabase_resumes_repository.dart';
import 'supabase/supabase_rewatch_repository.dart';
import 'supabase/supabase_rooms_repository.dart';
import 'supabase/supabase_sessions_repository.dart';
import 'supabase/supabase_solo_repository.dart';
import 'supabase/supabase_title_import_repository.dart';
import 'supabase/supabase_title_search_repository.dart';
import 'supabase/supabase_work_repository.dart';
import 'title_import_repository.dart';
import 'title_search_repository.dart';
import 'work_repository.dart';

/// The single switch between fixtures and real sources (decision record
/// 0004). This is the only file outside `lib/data/fixtures/` allowed to
/// import a fixture: screens and feature providers read the providers below
/// and see interfaces only.

/// The data source of this build. A wrong `TIED_DATA_SOURCE` throws a
/// `DataSourceConfigurationError` here.
final dataSourceProvider = Provider<DataSource>(
  (ref) => dataSourceFromEnvironment(),
);

/// The profile (#15), the rooms and their links (#16) and the requests to
/// join (#17) have a Supabase-backed repository; [repository] has none yet.
Never _notAvailable(String repository) => throw DataSourceNotAvailableError(
  repository: repository,
  deliveredBy: '#72',
);

/// The sign-in operations of [source] (#14). On fixtures, the sample viewer
/// is signed in from the start, unless the build asks to start signed out,
/// and every address signs in as that viewer. On Supabase, the SDK must have
/// been started (`startSupabase`).
///
/// `main()` calls it once and gives the result to [authClientProvider], so
/// that the session outlives the `ProviderScope` (see `SessionBoundary`).
AuthClient createAuthClient(DataSource source) => switch (source) {
  DataSource.fixtures =>
    fixturesInBuild
        ? FixtureAuthClient(
            signedInAs: startSignedOutFromEnvironment() ? null : Fx.phil,
            memberIdOf: (_) => Fx.phil,
          )
        : noFixtures(),
  DataSource.supabase => SupabaseAuthClient(Supabase.instance.client.auth),
};

final authClientProvider = Provider<AuthClient>(
  (ref) => createAuthClient(ref.watch(dataSourceProvider)),
);

final catalogRepositoryProvider = Provider<CatalogRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures =>
      fixturesInBuild
          ? FixtureCatalogRepository(ref.watch(fixtureStoreProvider))
          : noFixtures(),
    DataSource.supabase => _notAvailable('catalog'),
  },
);

/// Title search (#33): on Supabase, through the `catalog` function (#32).
final titleSearchRepositoryProvider = Provider<TitleSearchRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures =>
      fixturesInBuild
          ? FixtureTitleSearchRepository(ref.watch(fixtureStoreProvider))
          : noFixtures(),
    DataSource.supabase => SupabaseTitleSearchRepository(
      Supabase.instance.client,
    ),
  },
);

/// Opening a search result saves its work (#32 slice 2).
final titleImportRepositoryProvider = Provider<TitleImportRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures =>
      fixturesInBuild
          ? FixtureTitleImportRepository(ref.watch(fixtureStoreProvider))
          : noFixtures(),
    DataSource.supabase => SupabaseTitleImportRepository(
      Supabase.instance.client,
    ),
  },
);

/// A work, its segments and relations, for the title page (#34).
final workRepositoryProvider = Provider<WorkRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures =>
      fixturesInBuild
          ? FixtureWorkRepository(ref.watch(fixtureStoreProvider))
          : noFixtures(),
    DataSource.supabase => SupabaseWorkRepository(Supabase.instance.client),
  },
);

final libraryRepositoryProvider = Provider<LibraryRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures =>
      fixturesInBuild
          ? FixtureLibraryRepository(ref.watch(fixtureStoreProvider))
          : noFixtures(),
    DataSource.supabase => _notAvailable('library'),
  },
);

final profileRepositoryProvider = Provider<ProfileRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures =>
      fixturesInBuild
          ? FixtureProfileRepository(ref.watch(fixtureStoreProvider))
          : noFixtures(),
    DataSource.supabase => SupabaseProfileRepository(Supabase.instance.client),
  },
);

final roomsRepositoryProvider = Provider<RoomsRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures =>
      fixturesInBuild
          ? FixtureRoomsRepository(ref.watch(fixtureStoreProvider))
          : noFixtures(),
    DataSource.supabase => SupabaseRoomsRepository(Supabase.instance.client),
  },
);

final invitationsRepositoryProvider = Provider<InvitationsRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures =>
      fixturesInBuild
          ? FixtureInvitationsRepository(ref.watch(fixtureStoreProvider))
          : noFixtures(),
    DataSource.supabase => SupabaseInvitationsRepository(
      Supabase.instance.client,
    ),
  },
);

final joinRequestsRepositoryProvider = Provider<JoinRequestsRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures =>
      fixturesInBuild
          ? FixtureJoinRequestsRepository(ref.watch(fixtureStoreProvider))
          : noFixtures(),
    DataSource.supabase => SupabaseJoinRequestsRepository(
      Supabase.instance.client,
    ),
  },
);

/// Whether what a room watches is read. Off, a room shows no title, and
/// never says that nothing is playing (#16). On with both sources since
/// `list_resumes()` (#213); tests turn it off.
final roomTitlesAvailableProvider = Provider<bool>((_) => true);

/// The start of an invitation link, or null when the build does not say.
final publicAddressProvider = Provider<Uri?>(
  (ref) => publicAddressFromEnvironment(),
);

/// Whether the playlist is shown (#38). Off, nothing of it is read either.
final playlistShownProvider = Provider<bool>((_) => playlistFromEnvironment());

final playlistRepositoryProvider = Provider<PlaylistRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures =>
      fixturesInBuild
          ? FixturePlaylistRepository(ref.watch(fixtureStoreProvider))
          : noFixtures(),
    DataSource.supabase => SupabasePlaylistRepository(Supabase.instance.client),
  },
);

final sessionsRepositoryProvider = Provider<SessionsRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures =>
      fixturesInBuild
          ? FixtureSessionsRepository(ref.watch(fixtureStoreProvider))
          : noFixtures(),
    DataSource.supabase => SupabaseSessionsRepository(Supabase.instance.client),
  },
);

/// Correcting a confirmed session (#51).
final correctionsRepositoryProvider = Provider<CorrectionsRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures =>
      fixturesInBuild
          ? FixtureCorrectionsRepository(ref.watch(fixtureStoreProvider))
          : noFixtures(),
    DataSource.supabase => SupabaseCorrectionsRepository(
      Supabase.instance.client,
    ),
  },
);

/// Deleting a session (#256).
final deletionsRepositoryProvider = Provider<DeletionsRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures =>
      fixturesInBuild
          ? FixtureDeletionsRepository(ref.watch(fixtureStoreProvider))
          : noFixtures(),
    DataSource.supabase => SupabaseDeletionsRepository(
      Supabase.instance.client,
    ),
  },
);

/// Archiving a room (#60).
final archiveRepositoryProvider = Provider<ArchiveRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures =>
      fixturesInBuild
          ? FixtureArchiveRepository(ref.watch(fixtureStoreProvider))
          : noFixtures(),
    DataSource.supabase => SupabaseArchiveRepository(Supabase.instance.client),
  },
);

/// The past sessions of a room (#48).
final historyRepositoryProvider = Provider<HistoryRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures =>
      fixturesInBuild
          ? FixtureHistoryRepository(ref.watch(fixtureStoreProvider))
          : noFixtures(),
    DataSource.supabase => SupabaseHistoryRepository(Supabase.instance.client),
  },
);

/// What the person watched alone (#49).
final soloRepositoryProvider = Provider<SoloRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures =>
      fixturesInBuild
          ? FixtureSoloRepository(ref.watch(fixtureStoreProvider))
          : noFixtures(),
    DataSource.supabase => SupabaseSoloRepository(Supabase.instance.client),
  },
);

/// The person's own list of titles (#21).
final myListRepositoryProvider = Provider<MyListRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures =>
      fixturesInBuild
          ? FixtureMyListRepository(ref.watch(fixtureStoreProvider))
          : noFixtures(),
    DataSource.supabase => SupabaseMyListRepository(Supabase.instance.client),
  },
);

/// The titles the person pinned as "À revoir" (#25).
final rewatchRepositoryProvider = Provider<RewatchRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures =>
      fixturesInBuild
          ? FixtureRewatchRepository(ref.watch(fixtureStoreProvider))
          : noFixtures(),
    DataSource.supabase => SupabaseRewatchRepository(Supabase.instance.client),
  },
);

/// What happened to the person in their rooms (#62).
final notificationsRepositoryProvider = Provider<NotificationsRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures =>
      fixturesInBuild
          ? FixtureNotificationsRepository(ref.watch(fixtureStoreProvider))
          : noFixtures(),
    DataSource.supabase => SupabaseNotificationsRepository(
      Supabase.instance.client,
    ),
  },
);

/// What Home offers to resume (#22).
final resumesRepositoryProvider = Provider<ResumesRepository>(
  (ref) => switch (ref.watch(dataSourceProvider)) {
    DataSource.fixtures =>
      fixturesInBuild
          ? FixtureResumesRepository(ref.watch(fixtureStoreProvider))
          : noFixtures(),
    DataSource.supabase => SupabaseResumesRepository(Supabase.instance.client),
  },
);

/// Who is signed in (#9): whoever [authClientProvider] says (#14).
final sessionGateProvider = Provider<SessionGate>((ref) {
  final gate = AuthSessionGate(ref.watch(authClientProvider));
  ref.onDispose(gate.dispose);
  return gate;
});
