import 'package:supabase_flutter/supabase_flutter.dart';

import '../resumes_repository.dart';
import '../retry.dart';
import 'rows.dart';
import 'supabase_playlist_repository.dart' show titleStateFrom;

/// What Home offers to resume, on Supabase (#22): one call.
class SupabaseResumesRepository implements ResumesRepository {
  const SupabaseResumesRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<List<Resume>> resumes() => withRetry(
    () async => rowsOf(
      await _client.rpc<List<dynamic>>('list_resumes').retry(enabled: false),
      (row) => switch (row) {
        {
          'room_id': final String? roomId,
          'room_name': final String? name,
          'member_count': final int? members,
          'work_id': final String? workId,
          'state': final String? state,
          'resume_ordinal': final int? resume,
          'missed_ordinals': final List<dynamic> missed,
          'next_entry_id': final String? nextEntry,
          'next_work_id': final String? nextWork,
        }
            when (roomId == null
                    ? workId != null
                    : name != null && members != null) &&
                (workId == null) == (state == null) =>
          Resume(
            room: roomId == null
                ? null
                : (id: roomId, name: name!, memberCount: members!),
            workId: workId,
            state: state == null ? null : titleStateFrom(state),
            resume: resume,
            missed: [...missed.whereType<int>()],
            next: nextEntry == null || nextWork == null
                ? null
                : (entryId: nextEntry, workId: nextWork),
            // Out of the pattern: a signal that cannot be read is not said,
            // and the card stays.
            newEpisodes: switch (row) {
              {'signal': 'new_episodes', 'new_episode_count': final int count}
                  when count > 0 =>
                count,
              _ => null,
            },
            quietSince: switch (row) {
              {'signal': 'inactive', 'title_activity_at': final String at} =>
                DateTime.tryParse(at),
              _ => null,
            },
          ),
        _ => null,
      },
    ),
    idempotent: true,
  );

  @override
  Future<bool> everWatched() => withRetry(
    // The policies give a person their own viewings only.
    () async =>
        (await _client
                .from('viewings')
                .select('id')
                .limit(1)
                .retry(enabled: false))
            .isNotEmpty,
    idempotent: true,
  );
}
