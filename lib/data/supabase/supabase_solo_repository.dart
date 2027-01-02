import 'package:supabase_flutter/supabase_flutter.dart';

import '../retry.dart';
import '../sessions_repository.dart';
import '../solo_repository.dart';
import 'rows.dart';

/// Watching alone on Supabase (#49). The policies give a person their own
/// viewings only.
class SupabaseSoloRepository implements SoloRepository {
  const SupabaseSoloRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<List<OwnViewing>> viewings(String workId) => withRetry(() async {
    final answer = await _client
        .rpc<List<dynamic>>(
          'list_viewings',
          params: {'p_work_id': checkedUuid(workId)},
        )
        .retry(enabled: false);
    return rowsOf(
      answer,
      (row) => switch (row) {
        {
          'viewing_id': final String id,
          'viewing_number': final int number,
          'kind': final String kind,
          'room_name': final String? room,
          'first_recorded_at': final String first,
          'last_recorded_at': final String last,
          'episode_ids': final List<dynamic> episodes,
          'missed_episode_ids': final List<dynamic>? missed,
        }
            when episodes.every((id) => id is String) &&
                (missed ?? const []).every((id) => id is String) =>
          OwnViewing(
            id: id,
            number: number,
            alone: kind == 'solo',
            room: room,
            first: DateTime.parse(first),
            last: DateTime.parse(last),
            episodes: {...episodes.cast<String>()},
            missed: {...?missed?.cast<String>()},
          ),
        _ => null,
      },
    );
  }, idempotent: true);

  Future<List<dynamic>> _send(
    String workId,
    Set<String> episodeIds,
    String key,
    String? cycleId,
    String? after,
  ) async {
    try {
      return await _client
          .rpc<List<dynamic>>(
            'record_solo_viewing',
            params: {
              'p_work_id': checkedUuid(workId),
              'p_episode_ids': [for (final id in episodeIds) checkedUuid(id)],
              'p_request_key': key,
              if (cycleId != null) 'p_catch_up_cycle_id': checkedUuid(cycleId),
              if (after != null) 'p_after_viewing_id': checkedUuid(after),
            },
          )
          .retry(enabled: false);
    } on PostgrestException catch (error) {
      // The server adds the ids after a colon.
      final refusal = switch (error.message.split(':').first) {
        'room_archived' => SessionRefusal.archived,
        'cycle_closed' => SessionRefusal.cycleClosed,
        _ => null,
      };
      if (refusal == null) rethrow;
      throw SessionRefused(refusal, cause: error);
    }
  }

  @override
  Future<SoloRecording> record(
    String workId, {
    required Set<String> episodeIds,
    required String key,
    String? catchUpCycleId,
    String? after,
  }) {
    final member = _client.auth.currentUser?.id;
    return withRetry(
      () async => rowOf<SoloRecording>(
        await _send(workId, episodeIds, key, catchUpCycleId, after),
        (row) => switch (row) {
          {
            'episode_ids': final List<dynamic> covered,
            'added_episode_ids': final List<dynamic> added,
          } =>
            SoloRecording(
              covered: {...covered.whereType<String>()},
              added: {...added.whereType<String>()},
            ),
          _ => null,
        },
      ),
      // Sent again with the same key, it records nothing new.
      idempotent: true,
      // It must never go into the history of whoever signed in meanwhile.
      stillWanted: () => _client.auth.currentUser?.id == member,
    );
  }
}
