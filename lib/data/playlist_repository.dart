import 'data_errors.dart';

/// Where a room is with a title (#40).
enum TitleState {
  /// There is an episode to watch, or none is known yet.
  toWatch,

  /// Everything out was watched, and more may come.
  upToDate,
  finished,

  /// Not one the app knows: the title is never offered as ready to start.
  unknown,
}

/// Whether a room can start a title while [current] is the state of the one in
/// progress, or null: the server keeps that one while there is something left
/// to watch in it.
bool canStartAfter(TitleState? current) => switch (current) {
  null || TitleState.upToDate || TitleState.finished => true,
  TitleState.toWatch || TitleState.unknown => false,
};

/// The title a room is watching (#40).
class CurrentTitle {
  const CurrentTitle({
    required this.id,
    required this.workId,
    required this.state,
    required this.resume,
    this.cycleId,
  });

  /// The entry it had in the playlist.
  final String id;
  final String workId;
  final TitleState state;

  /// The next episode, or null when there is none. 1 also when the room has
  /// watched nothing yet.
  final int? resume;

  /// The viewing the sessions belong to (#47); null before the first one.
  final String? cycleId;
}

/// One proposed title in a room's ordered playlist (#38).
class PlaylistEntry {
  const PlaylistEntry({
    required this.id,
    required this.workId,
    required this.proposerName,
    required this.mine,
    required this.canWithdraw,
    required this.canStop,
    required this.state,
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

  /// The same, for a title the room has already started.
  final bool canStop;
  final TitleState state;
}

/// Why a change was not made, when trying again is no help.
enum PlaylistRefusal {
  /// Someone else proposed it first.
  alreadyProposed,

  /// The person has no display name yet.
  displayNameRequired,

  /// Not theirs, or the room has started it.
  notWithdrawable,

  /// The title above the place that was chosen has left (#39), or the frozen
  /// sequence is not what the page showed (#44).
  changed,

  /// The room is archived, the work is gone, or the playlist is not what the
  /// page showed any more.
  unavailable,
}

/// The frozen sequence of a room (#44): its first waiting titles, which no move
/// changes. Who froze it is the name they had then.
class PlaylistFreeze {
  const PlaylistFreeze({
    required this.id,
    required this.entries,
    required this.byName,
    required this.at,
  });

  /// Named when unfreezing: a late request never ends a newer freeze.
  final String id;

  /// The frozen entries that still wait, in their order.
  final List<String> entries;
  final String byName;
  final DateTime at;
}

/// The freeze in force, or the last unfreeze, or neither.
class FreezeState {
  const FreezeState({this.frozen, this.unfrozen});

  static const none = FreezeState();

  final PlaylistFreeze? frozen;

  /// Who unfroze last, and when, until the next freeze.
  final ({String byName, DateTime at})? unfrozen;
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

  /// Puts a title that waits just after [afterId], or first when it is null.
  /// Sent again, it gives the same order. Throws [PlaylistRefused].
  Future<void> move(String roomId, String entryId, {required String? afterId});

  /// Whether [groups] and [reorder] work here (#42). False where the server
  /// part is not there yet: nothing offers an action that can only fail.
  bool get canReorder;

  /// Who proposed each waiting title, as a number that means nothing outside
  /// this answer: titles with the same number have the same proposer (#42).
  Future<Map<String, int>> groups(String roomId);

  /// Puts the waiting titles in [order], all or nothing. [base] is the order
  /// they were in when it was chosen: if it has changed, nothing is done and it
  /// throws [PlaylistRefused] with [PlaylistRefusal.changed]. Already in
  /// [order], it changes nothing.
  Future<void> reorder(
    String roomId, {
    required List<String> base,
    required List<String> order,
  });

  /// Whether [freezeState], [freeze] and [unfreeze] work here (#44).
  bool get canFreeze;

  Future<FreezeState> freezeState(String roomId);

  /// Freezes the titles that wait, which [base] names as the page showed them.
  /// A freeze in force already: done, and it stays as it was. [base] not what
  /// waits now: [PlaylistRefused] with [PlaylistRefusal.changed].
  Future<void> freeze(String roomId, {required List<String> base});

  /// Ends the freeze [freezeId]. Already over: done. Another one in force:
  /// [PlaylistRefused] with [PlaylistRefusal.changed].
  Future<void> unfreeze(String roomId, String freezeId);

  /// What the room is watching, or null.
  Future<CurrentTitle?> current(String roomId);

  /// Starts a title that waits. Sent again, it changes nothing. Throws
  /// [PlaylistRefused].
  Future<void> start(String roomId, String entryId);

  /// Stops a title. [inProgress] is what the page showed. False when that was
  /// no longer so, and then nothing changes: it does not say that the title has
  /// left. Throws [PlaylistRefused].
  Future<bool> stop(String roomId, String entryId, {required bool inProgress});

  /// The rooms of the person where [workId] is proposed or in progress, each
  /// with the name of who proposed it.
  Future<Map<String, String>> proposedIn(String workId);
}
