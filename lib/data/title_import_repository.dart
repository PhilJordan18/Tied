/// Turns a search result into a Tied work (#32 slice 2), and keeps an airing
/// work current when it is opened from Tied.
abstract interface class TitleImportRepository {
  /// The Tied work id for a search result's opaque [key]
  /// (`TitleSearchResult.key`). The work is saved on first opening; opening
  /// it again gives the same id. Throws only a `DataFailure`.
  Future<String> open(String key);

  /// Reads [workId] again from the source when it is still airing and was
  /// read more than a day ago; otherwise does nothing. On failure the stored
  /// work is still there to show. Throws only a `DataFailure`.
  Future<void> refresh(String workId);
}
