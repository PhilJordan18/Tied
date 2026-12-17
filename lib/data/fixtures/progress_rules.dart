import '../sessions_repository.dart';

/// The two derived values of the acceptance scenario (#1), for the fixtures
/// only. With real data they come from the server (#46, #48, #52); a screen
/// never computes them.

/// The first episode not covered by [sessions], or null when every episode
/// of the title is covered.
int? resumeEpisode({
  required Iterable<WatchSession> sessions,
  required int episodeCount,
}) {
  final seen = {for (final session in sessions) ...session.episodes};
  for (var episode = 1; episode <= episodeCount; episode++) {
    if (!seen.contains(episode)) return episode;
  }
  return null;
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
