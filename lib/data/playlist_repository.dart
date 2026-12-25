import 'data_errors.dart';

/// One proposed title in a room's ordered playlist (#38).
class PlaylistEntry {
  const PlaylistEntry({
    required this.id,
    required this.workId,
    required this.proposerName,
    required this.mine,
    required this.canWithdraw,
  });

  final String id;
  final String workId;

  /// Who proposed it, by the name they had then.
  final String proposerName;

  /// Whether the signed-in person proposed it.
  final bool mine;

  /// From the server. It decides whether the action is shown, never whether it
  /// is allowed.
  final bool canWithdraw;
}

/// Why a title was not proposed or taken out, when trying again is no help.
enum PlaylistRefusal {
  /// Someone else proposed it first.
  alreadyProposed,

  /// The person has no display name yet.
  displayNameRequired,

  /// Not theirs, or the room has started it.
  notWithdrawable,

  /// The room is archived, or the work is gone.
  unavailable,
}

class PlaylistRefused extends DataFailure {
  const PlaylistRefused(this.refusal, [Object? cause])
    : super(FailureKind.refused, cause);

  final PlaylistRefusal refusal;
}

abstract interface class PlaylistRepository {
  /// What the room has still to watch, in its order.
  Future<List<PlaylistEntry>> playlist(String roomId);

  /// Adds a work at the end. Sent again by the same person, it changes nothing.
  /// Throws [PlaylistRefused].
  Future<void> propose(String roomId, String workId);

  /// Takes an entry out. Done too when it had already left. Throws
  /// [PlaylistRefused].
  Future<void> withdraw(String roomId, String entryId);

  /// The rooms of the person where [workId] is proposed or in progress, each
  /// with the name of who proposed it.
  Future<Map<String, String>> proposedIn(String workId);
}
