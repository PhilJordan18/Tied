import 'playlist_repository.dart' show TitleState;

/// A room's line of `list_resumes()` (#22, #213): what the room is watching,
/// or the next title it would start.
typedef RoomResume = ({
  String roomId,

  /// The title in progress, as `get_current_title` gives it, or null.
  String? workId,
  TitleState? state,
  int? resume,

  /// The viewer's own gap in [workId], while it can still be caught up.
  Set<int> missed,

  /// The first ready title of the playlist, when there is nothing to resume.
  String? nextWorkId,
});

/// What each room of the signed-in member offers to resume, in one call.
abstract interface class ResumesRepository {
  /// One line per room the viewer is in now, archived ones apart, never cut
  /// by a limit. Titles watched alone are left out here.
  Future<List<RoomResume>> roomResumes();
}
