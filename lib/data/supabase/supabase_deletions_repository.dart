import 'package:supabase_flutter/supabase_flutter.dart';

import '../deletions_repository.dart';
import '../retry.dart';
import 'rows.dart';
import 'supabase_playlist_repository.dart' show titleStateFrom;

/// Deleting a session on Supabase (#256). Infrastructure owns the operations.
class SupabaseDeletionsRepository implements DeletionsRepository {
  const SupabaseDeletionsRepository(this._client);

  final SupabaseClient _client;

  Map<String, Object?> _values(String sessionId, int expectedRevision) => {
    'p_session_id': checkedUuid(sessionId),
    'p_expected_revision': expectedRevision,
  };

  static List<int> _ints(Object? value) => switch (value) {
    final List<dynamic> list => [...list.whereType<int>()],
    _ => const [],
  };

  static List<String> _strings(Object? value) => switch (value) {
    final List<dynamic> list => [...list.whereType<String>()],
    _ => const [],
  };

  @override
  Future<DeletionPreview> preview({
    required String sessionId,
    required int expectedRevision,
  }) => withRetry(
    () => _refusals(() async {
      final rows = await _client
          .rpc<List<dynamic>>(
            'preview_session_deletion',
            params: _values(sessionId, expectedRevision),
          )
          .retry(enabled: false);
      // Every row carries the same room line.
      final room =
          rowOf<
            ({
              int? before,
              int? after,
              String stateBefore,
              String stateAfter,
              bool current,
              bool only,
            })
          >(
            rows.take(1).toList(),
            (row) => switch (row) {
              {
                'resume_before': final int? before,
                'resume_after': final int? after,
                'state_before': final String stateBefore,
                'state_after': final String stateAfter,
                'is_current_title': final bool current,
                'was_only_session': final bool only,
              } =>
                (
                  before: before,
                  after: after,
                  stateBefore: stateBefore,
                  stateAfter: stateAfter,
                  current: current,
                  only: only,
                ),
              _ => null,
            },
          );
      return DeletionPreview(
        resumeBefore: room.before,
        resumeAfter: room.after,
        stateBefore: titleStateFrom(room.stateBefore),
        stateAfter: titleStateFrom(room.stateAfter),
        isCurrentTitle: room.current,
        wasOnlySession: room.only,
        people: rowsOf(
          // The row without a person says only that nobody's progress changes.
          [
            for (final row in rows)
              if (row case {'membership_id': final String _}) row,
          ],
          (row) => switch (row) {
            {
              'membership_id': final String id,
              'display_name': final String name,
            } =>
              DeletionChange(
                membershipId: id,
                name: name,
                removed: _ints(row['removed_ordinals']),
                entering: _ints(row['entering_ordinals']),
                leaving: _ints(row['leaving_ordinals']),
              ),
            _ => null,
          },
        ),
      );
    }),
    idempotent: true,
  );

  @override
  Future<DeletedSessionResult> delete({
    required String sessionId,
    required int expectedRevision,
  }) => withRetry(
    () => _refusals(() async {
      return rowOf<DeletedSessionResult>(
        await _client
            .rpc<List<dynamic>>(
              'delete_watch_session',
              params: _values(sessionId, expectedRevision),
            )
            .retry(enabled: false),
        (row) => switch (row) {
          {
            'session_id': final String id,
            'resume_ordinal': final int? resume,
            'already_deleted': final bool already,
          } =>
            DeletedSessionResult(
              sessionId: id,
              resumeOrdinal: resume,
              alreadyDeleted: already,
            ),
          _ => null,
        },
      );
    }),
    // Sent again, it answers already_deleted and deletes nothing more.
    idempotent: true,
  );

  @override
  Future<List<DeletedSession>> deleted(String roomId) => withRetry(
    () async => rowsOf(
      await _client
          .rpc<List<dynamic>>(
            'list_deleted_sessions',
            params: {'p_room_id': checkedUuid(roomId)},
          )
          .retry(enabled: false),
      (row) => switch (row) {
        {
          'session_id': final String id,
          'work_id': final String workId,
          'cycle_number': final int cycleNumber,
          'confirmed_at': final String confirmedAt,
          'deleted_by_name': final String by,
          'deleted_at': final String at,
          'episode_ordinals': final List<dynamic> episodes,
          'attended': final bool attended,
        } =>
          DeletedSession(
            id: id,
            workId: workId,
            cycleNumber: cycleNumber,
            confirmedAt: DateTime.parse(confirmedAt),
            deletedBy: by,
            deletedAt: DateTime.parse(at),
            episodes: [...episodes.whereType<int>()],
            attended: attended,
            others: _strings(row['other_attendee_names']),
            former: _strings(row['former_attendee_names']),
          ),
        _ => null,
      },
    ),
    idempotent: true,
  );

  /// The refusals trying again is no help for.
  static Future<T> _refusals<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on PostgrestException catch (error) {
      final refusal = switch (error.message) {
        'session_changed' => DeletionRefusal.changed,
        'room_archived' => DeletionRefusal.archived,
        'cycle_closed' => DeletionRefusal.cycleClosed,
        'session_deleted' => DeletionRefusal.deleted,
        _ => null,
      };
      if (refusal == null) rethrow;
      throw DeletionRefused(refusal, cause: error);
    }
  }
}
