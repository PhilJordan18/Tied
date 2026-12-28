/// What a person watched alone (#49), and what they have seen of a title.
/// Private: nobody else ever reads it, and no room moves.
library;

/// The episodes of one title a person has seen, by id. Specials may be among
/// them: they are in no numbering.
class SoloSeen {
  const SoloSeen({this.all = const {}, this.alone = const {}});

  /// In every viewing, alone or in a room, each episode once.
  final Set<String> all;

  /// In the viewing that the next recording alone joins: the newest one, not a
  /// catch-up. Empty when that recording opens it.
  final Set<String> alone;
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
  Future<SoloSeen> seen(String workId);

  /// Records [episodeIds] as watched alone. Sent again with the same [key], it
  /// records nothing more; another selection or cycle needs another key.
  ///
  /// With [catchUpCycleId], from a gap the person opened (#24), it reduces the
  /// gap of that room's viewing only. Refused as `SessionRefused` with
  /// `SessionRefusal.cycleClosed` or `.archived`, or as
  /// `room_unavailable` (see `isRoomUnavailable`); never sent again without
  /// the cycle. What is left is read again with `SessionsRepository.catchUps`:
  /// [SoloRecording.added] does not say the gap shrank.
  Future<SoloRecording> record(
    String workId, {
    required Set<String> episodeIds,
    required String key,
    String? catchUpCycleId,
  });
}
