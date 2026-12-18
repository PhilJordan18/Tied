import 'episode_ranges.dart';

/// One confirmed viewing by the room, with its attendees.
/// Provisional model (#72).
class WatchSession {
  const WatchSession({
    required this.id,
    required this.roomId,
    required this.titleId,
    required this.episodes,
    required this.attendeeIds,
    required this.confirmedAt,
  });

  final String id;
  final String roomId;
  final String titleId;
  final Set<int> episodes;
  final Set<String> attendeeIds;
  final DateTime confirmedAt;
}

/// *Catch up* (« À rattraper »): the episodes a room watched in sessions the
/// member did not attend and has not recorded since. Derived from data,
/// never set by hand, and never a rewatch reminder.
class CatchUp {
  const CatchUp({
    required this.memberId,
    required this.roomId,
    required this.titleId,
    required this.episodes,
  });

  final String memberId;
  final String roomId;
  final String titleId;

  /// A set, not a range: after 6 and 8, the episodes 7 and 9 remain.
  final Set<int> episodes;

  /// [episodes] as it is shown.
  List<EpisodeRange> get ranges => contiguousRanges(episodes);
}

abstract interface class SessionsRepository {
  /// The room's sessions, oldest first.
  Future<List<WatchSession>> sessions(String roomId, {String? titleId});

  /// The episode after the highest one the room watched in a session, or
  /// null when that is the last one. A skipped episode does not hold the room
  /// back: after 1–5 then 7 it is 8. Follows room sessions only, never a
  /// member's own viewings.
  Future<int?> resumeEpisode({required String roomId, required String titleId});

  /// What [memberId] has to catch up, one entry per room and title. Empty
  /// entries are left out.
  Future<List<CatchUp>> catchUps(String memberId);

  /// Confirms one session: the shared session and a viewing for each
  /// attendee, as one action. Replaying it with the same [idempotencyKey]
  /// returns the session already recorded and creates nothing.
  Future<WatchSession> confirmSession({
    required String roomId,
    required String titleId,
    required Set<int> episodes,
    required Set<String> attendeeIds,
    required String idempotencyKey,
  });
}
