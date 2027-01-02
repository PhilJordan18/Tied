/// What a person watched alone (#49), and what they have seen of a title.
/// Private: nobody else ever reads it, and no room moves.
library;

/// One of the person's own viewings of a title (#53). What they caught up alone
/// is part of the viewing of its room.
class OwnViewing {
  const OwnViewing({
    required this.id,
    required this.number,
    required this.alone,
    required this.first,
    required this.last,
    required this.episodes,
    this.room,
    this.missed = const {},
  });

  final String id;

  /// 1 for their first viewing of the title, whatever the place.
  final int number;
  final bool alone;

  /// When its first and its last episodes were recorded.
  final DateTime first;
  final DateTime last;

  /// By id. Specials may be among them: they are in no numbering.
  final Set<String> episodes;

  /// The name of its room; null alone, and for a room they are no longer in.
  final String? room;

  /// What they can still catch up in it.
  final Set<String> missed;
}

/// What the server holds after a recording.
class SoloRecording {
  const SoloRecording({required this.covered, required this.added});

  /// Everything in the viewing it joined.
  final Set<String> covered;

  /// What this recording added to it; empty when all of it was there.
  final Set<String> added;
}

abstract interface class SoloRepository {
  /// The person's own viewings of a title, the latest first.
  Future<List<OwnViewing>> viewings(String workId);

  /// Records [episodeIds] as watched alone. Sent again with the same [key], it
  /// records nothing more; another selection or cycle needs another key.
  ///
  /// With [catchUpCycleId], from a gap the person opened (#24), it reduces the
  /// gap of that room's viewing only. Refused as `SessionRefused` with
  /// `SessionRefusal.cycleClosed` or `.archived`, or as
  /// `room_unavailable` (see `isRoomUnavailable`); never sent again without
  /// the cycle. What is left is read again with `SessionsRepository.catchUps`:
  /// [SoloRecording.added] does not say the gap shrank.
  ///
  /// With [after], their latest viewing alone, it opens the next one (#53). If
  /// another device already did, it joins that one. Never with a cycle.
  Future<SoloRecording> record(
    String workId, {
    required Set<String> episodeIds,
    required String key,
    String? catchUpCycleId,
    String? after,
  });
}
