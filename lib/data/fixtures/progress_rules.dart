import '../sessions_repository.dart';

/// The two derived values of the acceptance scenario (#1), for the fixtures
/// only. With real data they come from the server (#46, #48, #52); a screen
/// never computes them.

/// The episode after the highest one [sessions] cover, or null when that is
/// the last episode of the title. After 1–5 then 7 the room resumes at 8:
/// a skipped episode does not hold the room back (`docs/catalog/model.md`,
/// section 4, rule 3).
int? resumeEpisode({
  required Iterable<WatchSession> sessions,
  required int episodeCount,
}) {
  var highest = 0;
  for (final session in sessions) {
    for (final episode in session.episodes) {
      if (episode > highest) highest = episode;
    }
  }
  return highest >= episodeCount ? null : highest + 1;
}

/// The episodes of [sessions] that [memberId] did not attend, minus
/// [watched], what the member's viewing in that room already covers.
///
/// A set difference and nothing else: attending a later session, or an
/// earlier viewing in another context, closes nothing.
Set<int> catchUpEpisodes({
  required Iterable<WatchSession> sessions,
  required String memberId,
  required Set<int> watched,
}) {
  final missed = {
    for (final session in sessions)
      if (!session.attendeeIds.contains(memberId)) ...session.episodes,
  };
  return missed.difference(watched);
}
