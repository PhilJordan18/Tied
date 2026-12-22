import '../catalog_repository.dart';
import '../data_errors.dart';
import '../library_repository.dart';
import '../rooms_repository.dart';
import '../sessions_repository.dart';
import 'fixture_controls.dart';
import 'fixture_data.dart';

/// The in-memory state shared by the five fixture repositories, so that a
/// confirmed session is seen at once by the library and the catch-ups.
///
/// One object in memory cannot fail halfway, has one caller and checks no
/// permission: it proves nothing about atomicity, concurrency or access
/// rights (#46, #72, #73).
class FixtureStore {
  FixtureStore({
    this.controls = const FixtureControls(),
    this.viewerName,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final FixtureControls controls;
  final DateTime Function() _clock;

  /// The display name of the sample viewer; null until they choose one.
  String? viewerName;

  final List<WatchSession> sessions = [...Fx.sessions];
  final List<Viewing> viewings = [...Fx.viewings];
  final Map<String, WatchSession> _sessionsByKey = {};
  final Map<String, String> _soloViewingsByKey = {};

  /// Every repository answer goes through here: the delay and the failure of
  /// [controls] apply to all of them alike, and only a [DataFailure] gets out.
  Future<T> answer<T>(T Function() compute) async {
    if (controls.delay > Duration.zero) {
      await Future<void>.delayed(controls.delay);
    }
    try {
      final failure = controls.failure;
      if (failure != null) throw failure;
      return compute();
    } on Object catch (error, stackTrace) {
      Error.throwWithStackTrace(failureFrom(error), stackTrace);
    }
  }

  Member member(String id) {
    final name = id == Fx.phil ? viewerName : null;
    return name == null
        ? Fx.members.firstWhere((member) => member.id == id)
        : Member(id: id, displayName: name);
  }

  CatalogTitle title(String id) => Fx.titles.firstWhere(
    (title) => title.id == id,
    orElse: () => throw DataNotFoundError('title', id),
  );

  Room room(String id) => Fx.rooms.firstWhere(
    (room) => room.id == id,
    orElse: () => throw DataNotFoundError('room', id),
  );

  Iterable<WatchSession> sessionsOf(String roomId, String titleId) =>
      sessions.where(
        (session) => session.roomId == roomId && session.titleId == titleId,
      );

  /// The member's viewing of [titleId] in [roomId], or null.
  Viewing? roomViewing(String memberId, String roomId, String titleId) {
    for (final viewing in viewings) {
      final context = viewing.context;
      if (viewing.memberId == memberId &&
          viewing.titleId == titleId &&
          context is RoomContext &&
          context.roomId == roomId) {
        return viewing;
      }
    }
    return null;
  }

  WatchSession confirmSession({
    required String roomId,
    required String titleId,
    required Set<int> episodes,
    required Set<String> attendeeIds,
    required String idempotencyKey,
  }) {
    final recorded = _sessionsByKey[idempotencyKey];
    if (recorded != null) return recorded;
    final members = room(roomId).memberIds;
    _checkEpisodes(titleId, episodes);
    if (attendeeIds.isEmpty) {
      throw const InvalidDataRequestError('A session needs an attendee.');
    }
    final strangers = attendeeIds.where((id) => !members.contains(id));
    if (strangers.isNotEmpty) {
      throw InvalidDataRequestError(
        'Not members of the room: ${strangers.join(', ')}.',
      );
    }
    final session = WatchSession(
      id: 'fx-session-${sessions.length + 1}',
      roomId: roomId,
      titleId: titleId,
      episodes: Set.unmodifiable(episodes),
      attendeeIds: Set.unmodifiable(attendeeIds),
      confirmedAt: _clock(),
    );
    sessions.add(session);
    for (final attendee in attendeeIds) {
      _addToRoomViewing(attendee, roomId, titleId, episodes, solo: false);
    }
    _sessionsByKey[idempotencyKey] = session;
    return session;
  }

  Viewing recordSoloViewing({
    required String memberId,
    required String roomId,
    required String titleId,
    required Set<int> episodes,
    required String idempotencyKey,
  }) {
    final recorded = _soloViewingsByKey[idempotencyKey];
    if (recorded != null) {
      return viewings.firstWhere((viewing) => viewing.id == recorded);
    }
    if (!room(roomId).memberIds.contains(memberId)) {
      throw InvalidDataRequestError('$memberId is not a member of the room.');
    }
    _checkEpisodes(titleId, episodes);
    final viewing = _addToRoomViewing(
      memberId,
      roomId,
      titleId,
      episodes,
      solo: true,
    );
    _soloViewingsByKey[idempotencyKey] = viewing.id;
    return viewing;
  }

  void _checkEpisodes(String titleId, Set<int> episodes) {
    final count = title(titleId).episodeCount;
    if (episodes.isEmpty) {
      throw const InvalidDataRequestError('No episode given.');
    }
    final outside = episodes.where((episode) => episode < 1 || episode > count);
    if (outside.isNotEmpty) {
      throw InvalidDataRequestError(
        'Not episodes of $titleId (1–$count): ${outside.join(', ')}.',
      );
    }
  }

  Viewing _addToRoomViewing(
    String memberId,
    String roomId,
    String titleId,
    Set<int> episodes, {
    required bool solo,
  }) {
    final current = roomViewing(memberId, roomId, titleId);
    final updated = Viewing(
      id: current?.id ?? 'fx-viewing-${viewings.length + 1}',
      memberId: memberId,
      titleId: titleId,
      context: RoomContext(roomId),
      startedOn: current?.startedOn ?? _clock(),
      watched: Set.unmodifiable({...?current?.watched, ...episodes}),
      watchedSolo: Set.unmodifiable({
        ...?current?.watchedSolo,
        if (solo) ...episodes,
      }),
      rating: current?.rating,
    );
    if (current == null) {
      viewings.add(updated);
    } else {
      viewings[viewings.indexOf(current)] = updated;
    }
    return updated;
  }
}
