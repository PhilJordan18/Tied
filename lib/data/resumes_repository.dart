import 'playlist_repository.dart' show TitleState;

/// One thing Home offers to resume (#22): a room of the person, or a title
/// they watch alone.
class Resume {
  const Resume({
    required this.room,
    required this.workId,
    required this.state,
    required this.resume,
    this.missed = const [],
    this.next,
  });

  /// Null when it is watched alone.
  final ({String id, String name, int memberCount})? room;

  /// Null for a room that watches nothing now.
  final String? workId;

  /// Null with [workId].
  final TitleState? state;

  /// The next episode, by its place in the whole title. In a room it is the
  /// room's, never the person's own. Null when there is none.
  final int? resume;

  /// What the person missed in the room and can still catch up, ascending.
  final List<int> missed;

  /// The first title of the playlist that is ready to start.
  final ({String entryId, String workId})? next;
}

abstract interface class ResumesRepository {
  /// Already in the order to show: it is never sorted again.
  Future<List<Resume>> resumes();

  /// Whether the person has ever recorded a viewing, alone or in a room.
  Future<bool> everWatched();
}
