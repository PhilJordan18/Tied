/// One proposed title in a room's ordered playlist, with its author.
class PlaylistEntry {
  const PlaylistEntry({
    required this.roomId,
    required this.titleId,
    required this.proposedBy,
  });

  final String roomId;
  final String titleId;

  /// The member who proposed the title.
  final String proposedBy;
}

abstract interface class PlaylistRepository {
  /// The room's playlist, in its order.
  Future<List<PlaylistEntry>> playlist(String roomId);
}
