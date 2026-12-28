import 'package:supabase_flutter/supabase_flutter.dart';

import '../data_errors.dart';
import '../retry.dart';
import '../sessions_repository.dart';
import '../solo_repository.dart';
import 'rows.dart';

/// Watching alone on Supabase (#49). The policies give a person their own
/// viewings only.
class SupabaseSoloRepository implements SoloRepository {
  const SupabaseSoloRepository(this._client);

  final SupabaseClient _client;

  /// The API's default limit: a longer answer is cut without an error.
  static const _page = 1000;

  @override
  Future<SoloSeen> seen(String workId) => withRetry(() async {
    final work = checkedUuid(workId);
    // The viewing `record_solo_viewing` would join, by the same rule.
    final newestCall = Future.value(
      _client
          .from('viewings')
          .select('id')
          .eq('work_id', work)
          .eq('kind', 'solo')
          .isFilter('catch_up_target_viewing_id', null)
          .order('created_at', ascending: false)
          .order('id', ascending: false)
          .limit(1)
          .retry(enabled: false),
    );
    final coveredCall = _covered(work);
    await Future.wait(<Future<Object?>>[newestCall, coveredCall]);
    final newest = rowsOf(
      await newestCall,
      (row) => switch (row) {
        {'id': final String id} => id,
        _ => null,
      },
    ).firstOrNull;
    final covered = await coveredCall;
    return SoloSeen(
      all: {for (final (_, episode) in covered) episode},
      alone: {
        for (final (viewing, episode) in covered)
          if (viewing == newest) episode,
      },
    );
  }, idempotent: true);

  /// Each episode of each viewing, checked against the server's exact count.
  Future<List<(String viewing, String episode)>> _covered(String work) async {
    final found = <(String, String)>[];
    for (var from = 0; ; from += _page) {
      final answer = await _client
          .from('viewing_episode_coverage')
          .select('viewing_id,episode_id')
          .eq('work_id', work)
          .order('viewing_id', ascending: true)
          .order('episode_id', ascending: true)
          .range(from, from + _page - 1)
          .count(CountOption.exact)
          .retry(enabled: false);
      found.addAll(
        rowsOf(
          answer.data,
          (row) => switch (row) {
            {
              'viewing_id': final String viewing,
              'episode_id': final String episode,
            } =>
              (viewing, episode),
            _ => null,
          },
        ),
      );
      if (found.length >= answer.count || answer.data.isEmpty) {
        if (found.length != answer.count) {
          throw const DataFailure(FailureKind.unexpected);
        }
        return found;
      }
    }
  }

  Future<List<dynamic>> _send(
    String workId,
    Set<String> episodeIds,
    String key,
    String? cycleId,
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
  }) {
    final member = _client.auth.currentUser?.id;
    return withRetry(
      () async => rowOf<SoloRecording>(
        await _send(workId, episodeIds, key, catchUpCycleId),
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
