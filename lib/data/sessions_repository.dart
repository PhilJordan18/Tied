import 'data_errors.dart';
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
    required this.cycleId,
    required this.episodeIds,
    this.dropped = false,
  });

  final String memberId;
  final String roomId;
  final String titleId;

  /// The room's viewing the gap belongs to. A catch-up is recorded against
  /// this one, never against the title read again later (#24).
  final String cycleId;

  /// Each missed episode's number, with the id a recording sends.
  final Map<int, String> episodeIds;

  /// The person dropped the title: no reminder on Home or in the list of rooms.
  /// The page of the room still offers it (#26).
  final bool dropped;

  /// A set, not a range: after 6 and 8, the episodes 7 and 9 remain.
  Set<int> get episodes => episodeIds.keys.toSet();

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
  /// entries are left out. Only viewings still open, in rooms the person is
  /// in and that are not archived.
  Future<List<CatchUp>> catchUps(String memberId);

  /// Confirms one session of the title [workId] in progress (#46, #47): the
  /// shared session and a viewing for each attendee, as one action.
  ///
  /// [cycleId] and [resumeOrdinal] are what the screen showed: the cycle as
  /// read (null before the first session), and the resume point, which is the
  /// first ordinal when nothing was watched and 0 when the title is finished.
  /// Sending the same [key] again returns the session already recorded and
  /// creates nothing. Throws [SessionRefused] when trying again is no help.
  Future<ConfirmedSession> confirmSession({
    required String roomId,
    required String workId,
    required String? cycleId,
    required int resumeOrdinal,
    required Set<String> episodeIds,
    required Set<String> attendeeMembershipIds,
    required String key,
  });

  /// The session recorded under [key] in [roomId] when the viewer confirmed
  /// it, else null (#50, `get_confirmation`). Null means "not there now": a
  /// request still on its way may arrive later. Throws a [DataFailure] of
  /// [FailureKind.notFound] when the viewer is no longer in the room, and
  /// [SessionRefused] with [SessionRefusal.deleted] when that session was
  /// deleted since (#256).
  Future<String?> confirmation({required String roomId, required String key});

  /// The admissions, open now, of the people of the room's latest session,
  /// whatever its title. Empty before the first session, or when they all
  /// left.
  Future<Set<String>> lastAttendees(String roomId);

  /// What the room and each person in it have seen of [cycleId]. Empty when
  /// [cycleId] is null: nothing was watched yet.
  Future<CycleProgress> cycleProgress(String? cycleId);
}

/// What a confirmation recorded, as the server answered it.
class ConfirmedSession {
  const ConfirmedSession({
    required this.id,
    required this.cycleId,
    required this.confirmedAt,
    required this.episodeIds,
    required this.attendeeNames,
    required this.resumeOrdinal,
    required this.alreadyRecorded,
  });

  final String id;
  final String cycleId;
  final DateTime confirmedAt;
  final List<String> episodeIds;

  /// As stored with the session.
  final List<String> attendeeNames;

  /// Where the room resumes now; null when the title is finished.
  final int? resumeOrdinal;

  /// The same key had been recorded already: nothing new was written.
  final bool alreadyRecorded;
}

/// What a room and the people in it have seen of one cycle.
class CycleProgress {
  const CycleProgress({this.roomSeen = const {}, this.coveredBy = const {}});

  /// Episodes confirmed in a session of the cycle.
  final Set<String> roomSeen;

  /// Episodes each person in the room now has seen, by admission.
  final Map<String, Set<String>> coveredBy;
}

/// Why a confirmation was not recorded, when trying again is no help.
enum SessionRefusal {
  /// Someone confirmed meanwhile: the room's resume point moved.
  progressChanged,

  /// This key was recorded already, with another selection: the first one is
  /// what is saved.
  alreadySaved,

  /// The room is archived.
  archived,

  /// The viewing was closed meanwhile.
  cycleClosed,

  /// An attendee left the room meanwhile.
  attendeeLeft,

  /// The session this key saved was deleted since (#256): it is not saved
  /// again.
  deleted,
}

class SessionRefused extends DataFailure {
  const SessionRefused(this.refusal, {this.savedSessionId, Object? cause})
    : super(FailureKind.refused, cause);

  final SessionRefusal refusal;

  /// For [SessionRefusal.alreadySaved], when the server says which.
  final String? savedSessionId;
}
