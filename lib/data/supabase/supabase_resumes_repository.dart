import 'package:supabase_flutter/supabase_flutter.dart';

import '../playlist_repository.dart' show TitleState;
import '../resumes_repository.dart';
import '../retry.dart';
import 'rows.dart';

class SupabaseResumesRepository implements ResumesRepository {
  SupabaseResumesRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<List<RoomResume>> roomResumes() => withRetry(() async {
    final rows = await _client
        .rpc<List<dynamic>>('list_resumes')
        .retry(enabled: false);
    return rowsOf<RoomResume>(
      // Solo lines have no room: they belong to Home only.
      [
        for (final row in rows)
          if (row is Map && row['room_id'] != null) row,
      ],
      (row) => switch (row) {
        {
          'room_id': final String roomId,
          'work_id': final String? workId,
          'state': final String? state,
          'resume_ordinal': final int? resume,
          'missed_ordinals': final List<dynamic>? missed,
          'next_work_id': final String? nextWorkId,
        } =>
          (
            roomId: roomId,
            workId: workId,
            state: switch (state) {
              null => null,
              'watching' => TitleState.toWatch,
              'up_to_date' => TitleState.upToDate,
              'finished' => TitleState.finished,
              _ => TitleState.unknown,
            },
            resume: resume,
            missed: {...?missed?.whereType<int>()},
            nextWorkId: nextWorkId,
          ),
        _ => null,
      },
    );
  }, idempotent: true);
}
