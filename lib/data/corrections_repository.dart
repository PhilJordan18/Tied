/// Correcting a confirmed session, and its trace (#51).
library;

import 'data_errors.dart';

/// Why a correction was not recorded, when trying again is no help.
enum CorrectionRefusal {
  /// Someone corrected the session meanwhile: read it again.
  changed,

  /// The room is archived.
  archived,

  /// The viewing was closed meanwhile.
  cycleClosed,

  /// Someone added may not be in this session: they left the room, joined it
  /// after the session, or are not of this room.
  attendeeNotAllowed,

  /// This key went with other values.
  keyConflict,

  /// The session was deleted meanwhile (#256).
  deleted,
}

class CorrectionRefused extends DataFailure {
  const CorrectionRefused(this.refusal, {Object? cause})
    : super(FailureKind.refused, cause);

  final CorrectionRefusal refusal;
}

/// One correction of a session, as everyone in the room reads it. The `after`
/// side is always there; a `before` side is null when that side did not
/// change.
class SessionCorrection {
  const SessionCorrection({
    required this.revision,
    required this.correctedBy,
    required this.correctedAt,
    required this.episodesAfter,
    required this.attendedAfter,
    required this.othersAfter,
    this.episodesBefore,
    this.attendedBefore,
    this.othersBefore,
  });

  /// The revision this correction made: 2 for the first one.
  final int revision;

  /// Under their name of that day; never "you".
  final String correctedBy;
  final DateTime correctedAt;

  final List<int> episodesAfter;
  final bool attendedAfter;
  final List<String> othersAfter;

  final List<int>? episodesBefore;
  final bool? attendedBefore;
  final List<String>? othersBefore;

  /// Whether the people changed.
  bool get peopleChanged => attendedBefore != null;
}

/// What a correction recorded.
class CorrectedSession {
  const CorrectedSession({
    required this.id,
    required this.revision,
    required this.episodeIds,
    required this.attendeeNames,
    required this.resumeOrdinal,
    required this.alreadyRecorded,
  });

  final String id;
  final int revision;
  final List<String> episodeIds;
  final List<String> attendeeNames;

  /// Where the room resumes now; null when the title is finished.
  final int? resumeOrdinal;

  /// The same key had been recorded already: the session as it is now.
  final bool alreadyRecorded;
}

/// How one person's gap would change.
class GapChange {
  const GapChange({
    required this.membershipId,
    required this.name,
    required this.entering,
    required this.leaving,
  });

  final String membershipId;
  final String name;
  final List<int> entering;
  final List<int> leaving;
}

/// What a correction would do, as the server announces it. Something
/// confirmed in between can still change it.
class CorrectionPreview {
  const CorrectionPreview({required this.resumeOrdinal, required this.gaps});

  /// Where the room would resume; null when the title would be finished.
  final int? resumeOrdinal;

  /// Only people in the room now whose gap changes.
  final List<GapChange> gaps;
}

abstract interface class CorrectionsRepository {
  /// Replaces the episodes and the people of [sessionId]. The people who left
  /// stay by themselves: send only admissions open now. Sending the same [key]
  /// again returns the session as it is now. Throws [CorrectionRefused], or
  /// a `notFound` [DataFailure] when the person may not correct it.
  Future<CorrectedSession> correct({
    required String sessionId,
    required Set<String> episodeIds,
    required Set<String> attendeeMembershipIds,
    required int expectedRevision,
    required String key,
  });

  /// What [correct] would do with the same values, without keeping anything.
  /// The same refusals.
  Future<CorrectionPreview> preview({
    required String sessionId,
    required Set<String> episodeIds,
    required Set<String> attendeeMembershipIds,
    required int expectedRevision,
  });

  /// Every correction of [sessionId], latest first; empty when never
  /// corrected.
  Future<List<SessionCorrection>> corrections(String sessionId);
}
