/// A person's own list of titles (#21). Private: nobody else ever reads it,
/// room members included.
library;

/// In the order of the page.
enum ListStatus { watching, planned, onHold, completed, dropped }

/// A title of the list. [seen] is counted by the server from the person's
/// viewings, alone and in rooms, never written by the app.
typedef ListEntry = ({
  String workId,
  ListStatus status,
  int seen,

  /// The episodes in its numbering; null when it is not known.
  int? total,
});

abstract interface class MyListRepository {
  /// All of it, in no order that means something.
  Future<List<ListEntry>> entries();

  /// One title, or null when it is not in the list.
  Future<ListEntry?> entry(String workId);

  /// Puts a title in the list with [status], unless it is there already: its
  /// status is then left as it is. Gives the status it has now. Nothing is
  /// written when that cannot be read. Two devices at the same instant: the
  /// last one wins.
  Future<ListStatus> add(String workId, ListStatus status);

  /// Changes the status. The last call wins.
  Future<void> change(String workId, ListStatus status);

  /// Takes a title out; no viewing is touched. Fine when it is not there.
  Future<void> remove(String workId);
}
