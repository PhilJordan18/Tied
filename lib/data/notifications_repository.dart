/// What happened to the signed-in person in a room while they were away (#62).
/// Nobody else reads it.
library;

enum NotificationKind {
  becameCreator,
  removedFromRoom,

  /// Someone asks to archive the room (#60).
  archiveRequested,
  roomArchived,

  /// For whoever asked. It never says who refused.
  archiveRefused,
}

typedef RoomNotification = ({
  String id,
  NotificationKind kind,

  /// The name the room had then.
  String roomName,

  /// Null when there is nothing to open.
  String? roomId,
  DateTime at,
  bool read,
});

abstract interface class NotificationsRepository {
  /// The newest ones, newest first. One of a kind this version of the app does
  /// not know is left out, so it is never counted nor marked.
  Future<List<RoomNotification>> list();

  /// Marks them as read; done twice, the first reading keeps its date.
  Future<void> markRead(Set<String> ids);
}
