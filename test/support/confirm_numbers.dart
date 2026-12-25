import 'package:tied/data/fixtures/fixture_store.dart';
import 'package:tied/data/sessions_repository.dart';

/// The scenario of #1 writes sessions with episode numbers and people; the
/// repository takes episode and admission ids, with the resume point the
/// screen showed (#47). This sends what a screen would have sent.
extension ConfirmNumbers on SessionsRepository {
  Future<WatchSession> confirmNumbers({
    required String roomId,
    required String titleId,
    required Set<int> episodes,
    required Set<String> attendeeIds,
    required String idempotencyKey,
  }) async {
    final resume = await resumeEpisode(roomId: roomId, titleId: titleId);
    final recorded = await confirmSession(
      roomId: roomId,
      workId: titleId,
      cycleId: null,
      resumeOrdinal: resume ?? 0,
      episodeIds: {for (final n in episodes) fixtureEpisodeId(titleId, n)},
      // Nobody in these scenarios left a room and came back.
      attendeeMembershipIds: {
        for (final id in attendeeIds) 'fx-membership-$roomId-$id-0',
      },
      key: idempotencyKey,
    );
    return (await sessions(roomId)).firstWhere((s) => s.id == recorded.id);
  }
}
