import '../catalog_repository.dart';
import '../library_repository.dart';
import '../playlist_repository.dart';
import '../profile_repository.dart';
import '../rooms_repository.dart';
import '../sessions_repository.dart';
import 'fixture_data.dart';
import 'fixture_store.dart';
import 'progress_rules.dart' as rules;

class FixtureCatalogRepository implements CatalogRepository {
  const FixtureCatalogRepository(this._store);

  final FixtureStore _store;

  @override
  Future<List<CatalogTitle>> titles() => _store.answer(() => Fx.titles);

  @override
  Future<CatalogTitle> title(String titleId) =>
      _store.answer(() => _store.title(titleId));

  @override
  Future<List<CatalogTitle>> relatedTitles(String titleId) => _store.answer(
    () => [
      for (final title in Fx.titles)
        if (title.relation?.toTitleId == _store.title(titleId).id) title,
    ],
  );

  /// No offer is known in the fixtures: the catalog source is not chosen.
  @override
  Future<OfferAvailability> offerAvailability(
    String titleId, {
    required String countryCode,
  }) => _store.answer(() {
    _store.title(titleId);
    return OfferAvailability.unknown;
  });
}

class FixtureLibraryRepository implements LibraryRepository {
  const FixtureLibraryRepository(this._store);

  final FixtureStore _store;

  @override
  Future<List<Viewing>> viewings(String memberId, {String? titleId}) =>
      _store.answer(
        () => [
          for (final viewing in _store.viewings)
            if (viewing.memberId == memberId &&
                (titleId == null || viewing.titleId == titleId))
              viewing,
        ]..sort((a, b) => a.startedOn.compareTo(b.startedOn)),
      );

  @override
  Future<List<RewatchReminder>> rewatchReminders(String memberId) =>
      _store.answer(
        () => [
          for (final reminder in Fx.rewatchReminders)
            if (reminder.memberId == memberId) reminder,
        ],
      );

  @override
  Future<Viewing> recordSoloViewing({
    required String memberId,
    required String roomId,
    required String titleId,
    required Set<int> episodes,
    required String idempotencyKey,
  }) => _store.answer(
    () => _store.recordSoloViewing(
      memberId: memberId,
      roomId: roomId,
      titleId: titleId,
      episodes: episodes,
      idempotencyKey: idempotencyKey,
    ),
  );
}

class FixtureProfileRepository implements ProfileRepository {
  const FixtureProfileRepository(this._store);

  final FixtureStore _store;

  @override
  Future<String?> displayName() => _store.answer(() => _store.viewerName);

  @override
  Future<String> setDisplayName(String name) =>
      _store.answer(() => _store.viewerName = name);
}

class FixtureRoomsRepository implements RoomsRepository {
  const FixtureRoomsRepository(this._store);

  final FixtureStore _store;

  @override
  Future<List<Room>> rooms(String memberId) => _store.answer(
    () => [
      for (final room in Fx.rooms)
        if (room.memberIds.contains(memberId)) room,
    ],
  );

  @override
  Future<Room> room(String roomId) => _store.answer(() => _store.room(roomId));

  @override
  Future<List<Member>> members(String roomId) => _store.answer(() {
    final ids = _store.room(roomId).memberIds;
    return [for (final id in ids) _store.member(id)];
  });
}

class FixturePlaylistRepository implements PlaylistRepository {
  const FixturePlaylistRepository(this._store);

  final FixtureStore _store;

  @override
  Future<List<PlaylistEntry>> playlist(String roomId) => _store.answer(() {
    _store.room(roomId);
    return [
      for (final entry in Fx.playlist)
        if (entry.roomId == roomId) entry,
    ];
  });
}

class FixtureSessionsRepository implements SessionsRepository {
  const FixtureSessionsRepository(this._store);

  final FixtureStore _store;

  @override
  Future<List<WatchSession>> sessions(String roomId, {String? titleId}) =>
      _store.answer(() {
        _store.room(roomId);
        return [
          for (final session in _store.sessions)
            if (session.roomId == roomId &&
                (titleId == null || session.titleId == titleId))
              session,
        ];
      });

  @override
  Future<int?> resumeEpisode({
    required String roomId,
    required String titleId,
  }) => _store.answer(() {
    _store.room(roomId);
    return rules.resumeEpisode(
      sessions: _store.sessionsOf(roomId, titleId),
      episodeCount: _store.title(titleId).episodeCount,
    );
  });

  @override
  Future<List<CatchUp>> catchUps(String memberId) => _store.answer(() {
    final found = <CatchUp>[];
    for (final room in Fx.rooms) {
      if (!room.memberIds.contains(memberId)) continue;
      final titleIds = {
        for (final session in _store.sessions)
          if (session.roomId == room.id) session.titleId,
      };
      for (final titleId in titleIds) {
        final episodes = rules.catchUpEpisodes(
          sessions: _store.sessionsOf(room.id, titleId),
          memberId: memberId,
          watched:
              _store.roomViewing(memberId, room.id, titleId)?.watched ??
              const {},
        );
        if (episodes.isNotEmpty) {
          found.add(
            CatchUp(
              memberId: memberId,
              roomId: room.id,
              titleId: titleId,
              episodes: Set.unmodifiable(episodes),
            ),
          );
        }
      }
    }
    return found;
  });

  @override
  Future<WatchSession> confirmSession({
    required String roomId,
    required String titleId,
    required Set<int> episodes,
    required Set<String> attendeeIds,
    required String idempotencyKey,
  }) => _store.answer(
    () => _store.confirmSession(
      roomId: roomId,
      titleId: titleId,
      episodes: episodes,
      attendeeIds: attendeeIds,
      idempotencyKey: idempotencyKey,
    ),
  );
}
