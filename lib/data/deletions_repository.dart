/// Deleting a confirmed session, and the list of deleted ones (#256).
library;

import 'data_errors.dart';
import 'playlist_repository.dart';

/// Why a deletion was not made, when trying again is no help.
enum DeletionRefusal {
  /// Someone corrected the session meanwhile: read it again.
  changed,

  /// The room is archived.
  archived,

  /// The viewing was closed meanwhile.
  cycleClosed,

  /// Someone else deleted it meanwhile. Only the preview says so: deleting it
  /// again answers [DeletedSessionResult.alreadyDeleted].
  deleted,
}

class DeletionRefused extends DataFailure {
  const DeletionRefused(this.refusal, {Object? cause})
    : super(FailureKind.refused, cause);

  final DeletionRefusal refusal;
}

/// How one person's progress would change.
class DeletionChange {
  const DeletionChange({
    required this.membershipId,
    required this.name,
    required this.removed,
    required this.entering,
    required this.leaving,
  });

  final String membershipId;

  /// Their name now.
  final String name;

  /// No longer seen with the room.
  final List<int> removed;

  /// What enters, and what leaves, what they have to catch up.
  final List<int> entering;
  final List<int> leaving;
}

/// What a deletion would do, as the server announces it.
class DeletionPreview {
  const DeletionPreview({
    required this.resumeBefore,
    required this.resumeAfter,
    required this.stateBefore,
    required this.stateAfter,
    required this.isCurrentTitle,
    required this.wasOnlySession,
    required this.people,
  });

  /// The room's resume point in this viewing; null when nothing is left.
  final int? resumeBefore;
  final int? resumeAfter;

  final TitleState stateBefore;
  final TitleState stateAfter;

  /// Whether it is the room's title in progress. A deletion never changes it.
  final bool isCurrentTitle;

  /// No other session is left in this viewing.
  final bool wasOnlySession;

  /// Only people in the room now whose progress changes.
  final List<DeletionChange> people;
}

/// What a deletion did.
class DeletedSessionResult {
  const DeletedSessionResult({
    required this.sessionId,
    required this.resumeOrdinal,
    required this.alreadyDeleted,
  });

  final String sessionId;

  /// Where the room resumes now; null when nothing is left to watch.
  final int? resumeOrdinal;

  /// It was deleted already, by this call sent before or by someone else.
  final bool alreadyDeleted;
}

/// A deleted session as everyone in the room reads it, the evening as it was.
class DeletedSession {
  const DeletedSession({
    required this.id,
    required this.workId,
    required this.cycleNumber,
    required this.confirmedAt,
    required this.deletedBy,
    required this.deletedAt,
    required this.episodes,
    required this.attended,
    required this.others,
    required this.former,
  });

  final String id;
  final String workId;
  final int cycleNumber;
  final DateTime confirmedAt;

  /// Under their name of that day; never "you".
  final String deletedBy;
  final DateTime deletedAt;

  /// Ascending. A film is episode 1.
  final List<int> episodes;

  /// Whether the person reading was there.
  final bool attended;

  /// The others who were there, under their name of that day, sorted: those
  /// who left since are among them.
  final List<String> others;

  /// Those of [others] who have left the room since.
  final List<String> former;
}

abstract interface class DeletionsRepository {
  /// What [delete] would do, without keeping anything. The same refusals, and
  /// [DeletionRefusal.deleted] when someone deleted it meanwhile.
  Future<DeletionPreview> preview({
    required String sessionId,
    required int expectedRevision,
  });

  /// Deletes [sessionId] for good. Sent again, it answers
  /// [DeletedSessionResult.alreadyDeleted]. Throws [DeletionRefused], or a
  /// `notFound` [DataFailure] when the person may not delete it: outside the
  /// room, or no longer allowed to.
  Future<DeletedSessionResult> delete({
    required String sessionId,
    required int expectedRevision,
  });

  /// The deleted sessions of [roomId], latest deletion first.
  Future<List<DeletedSession>> deleted(String roomId);
}
