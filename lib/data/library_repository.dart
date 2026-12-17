/// Where a viewing happens. A rewatch is a new viewing with its own context,
/// progress and rating; the earlier viewing is kept.
sealed class ViewingContext {
  const ViewingContext();
}

class SoloContext extends ViewingContext {
  const SoloContext();
}

class RoomContext extends ViewingContext {
  const RoomContext(this.roomId);

  final String roomId;
}

/// One member's viewing of one title in one context. Provisional model (#72).
class Viewing {
  const Viewing({
    required this.id,
    required this.memberId,
    required this.titleId,
    required this.context,
    required this.startedOn,
    required this.watched,
    this.watchedSolo = const {},
    this.rating,
  });

  final String id;
  final String memberId;
  final String titleId;
  final ViewingContext context;
  final DateTime startedOn;

  /// The episodes this viewing covers.
  final Set<int> watched;

  /// In a room context, the part of [watched] the member recorded alone, not
  /// in a room session. Whether a solo catch-up is stored here or as a linked
  /// solo viewing is decided by #49 and #52.
  final Set<int> watchedSolo;

  /// From 1 to 10; null while not rated. Individual and per viewing.
  final int? rating;
}

/// *Rewatch reminder* (« À revoir »): a private pin a member sets on one
/// episode. It creates no viewing and is never a [CatchUp].
class RewatchReminder {
  const RewatchReminder({
    required this.memberId,
    required this.titleId,
    required this.episode,
  });

  final String memberId;
  final String titleId;
  final int episode;
}

abstract interface class LibraryRepository {
  /// The member's own viewings, oldest first.
  Future<List<Viewing>> viewings(String memberId, {String? titleId});

  Future<List<RewatchReminder>> rewatchReminders(String memberId);

  /// Records episodes the member watched alone for a title their room is
  /// watching. It is the person's own fact: no room session is created or
  /// changed, and nobody else confirms it. Replaying it with the same
  /// [idempotencyKey] changes nothing.
  Future<Viewing> recordSoloViewing({
    required String memberId,
    required String roomId,
    required String titleId,
    required Set<int> episodes,
    required String idempotencyKey,
  });
}
