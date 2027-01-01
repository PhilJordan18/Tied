/// The titles a person pins as "À revoir" (#25). A pin is a note to oneself:
/// no viewing, no status, and nobody else ever reads it.
abstract interface class RewatchRepository {
  /// All of them, in no order that means something.
  Future<Set<String>> pins();

  /// Any title, in the list or not. Sent twice, one pin.
  Future<void> pin(String workId);

  /// Fine when it was not pinned.
  Future<void> unpin(String workId);
}
