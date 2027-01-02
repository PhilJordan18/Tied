import 'package:supabase_flutter/supabase_flutter.dart';

import '../data_errors.dart';
import '../retry.dart';
import '../sessions_repository.dart';
import 'rows.dart';

/// Confirming a session on Supabase (#46, #47), and what a person has to
/// catch up (#24). The history comes with #48.
class SupabaseSessionsRepository implements SessionsRepository {
  const SupabaseSessionsRepository(this._client);

  final SupabaseClient _client;

  /// The API's default limit: a longer answer is cut without an error.
  static const _page = 1000;

  @override
  Future<List<WatchSession>> sessions(String roomId, {String? titleId}) =>
      throw const DataSourceNotAvailableError(
        repository: 'sessions',
        deliveredBy: '#48',
      );

  @override
  Future<int?> resumeEpisode({
    required String roomId,
    required String titleId,
  }) => throw const DataSourceNotAvailableError(
    repository: 'sessions',
    deliveredBy: '#48',
  );

  /// Always the signed-in person's: `list_catch_ups` takes no member. Called
  /// by the catch-up screens only (#24); the rooms list reads `list_resumes`.
  @override
  Future<List<CatchUp>> catchUps(String memberId) => withRetry(() async {
    final answer = await _client
        .rpc<List<dynamic>>('list_catch_ups')
        .retry(enabled: false);
    // The API cuts at 1,000 rows without an error: a cut list would hide a gap.
    // shortcut: no paging, one row per room and title; page if a person ever
    // reaches it.
    if (answer.length >= _page) throw const DataFailure(FailureKind.unexpected);
    return rowsOf(
      answer,
      (row) => switch (row) {
        {
          'room_id': final String room,
          'work_id': final String work,
          'cycle_id': final String cycle,
          'episode_ids': final List<dynamic> ids,
          'episode_ordinals': final List<dynamic> ordinals,
        }
            when ids.isNotEmpty &&
                ids.length == ordinals.length &&
                ids.every((id) => id is String) &&
                ordinals.every((n) => n is int) =>
          CatchUp(
            memberId: memberId,
            roomId: room,
            titleId: work,
            cycleId: cycle,
            episodeIds: Map.unmodifiable({
              for (final (i, n) in ordinals.indexed) n as int: ids[i] as String,
            }),
            // Missing on a server from before #26.
            dropped: row['dropped'] == true,
          ),
        _ => null,
      },
    );
  }, idempotent: true);

  @override
  Future<ConfirmedSession> confirmSession({
    required String roomId,
    required String workId,
    required String? cycleId,
    required int resumeOrdinal,
    required Set<String> episodeIds,
    required Set<String> attendeeMembershipIds,
    required String key,
  }) => withRetry(() async {
    try {
      return rowOf<ConfirmedSession>(
        await _client
            .rpc<List<dynamic>>(
              'confirm_watch_session',
              params: {
                'p_room_id': checkedUuid(roomId),
                'p_work_id': checkedUuid(workId),
                'p_cycle_id': cycleId == null ? null : checkedUuid(cycleId),
                'p_confirmation_key': key,
                'p_episode_ids': [for (final id in episodeIds) checkedUuid(id)],
                'p_attendee_membership_ids': [
                  for (final id in attendeeMembershipIds) checkedUuid(id),
                ],
                'p_resume_ordinal': resumeOrdinal,
              },
            )
            .retry(enabled: false),
        (row) => switch (row) {
          {
            'session_id': final String id,
            'cycle_id': final String cycle,
            'confirmed_at': final String at,
            'episode_ids': final List<dynamic> episodes,
            'attendee_names': final List<dynamic> names,
            'resume_ordinal': final int? resume,
            'already_recorded': final bool replay,
          } =>
            ConfirmedSession(
              id: id,
              cycleId: cycle,
              confirmedAt: DateTime.parse(at),
              episodeIds: [...episodes.whereType<String>()],
              attendeeNames: [...names.whereType<String>()],
              resumeOrdinal: resume,
              alreadyRecorded: replay,
            ),
          _ => null,
        },
      );
    } on PostgrestException catch (error) {
      final refusal = switch (error.message) {
        'room_progress_changed' => SessionRefusal.progressChanged,
        'confirmation_key_conflict' => SessionRefusal.alreadySaved,
        'room_archived' => SessionRefusal.archived,
        'cycle_closed' => SessionRefusal.cycleClosed,
        'invalid_attendee_admission' => SessionRefusal.attendeeLeft,
        'session_deleted' => SessionRefusal.deleted,
        _ => null,
      };
      if (refusal == null) rethrow;
      throw SessionRefused(
        refusal,
        savedSessionId: refusal == SessionRefusal.alreadySaved
            ? switch (error.details) {
                final String id when id.isNotEmpty => id,
                _ => null,
              }
            : null,
        cause: error,
      );
    }
    // Sent again with the same key, it records nothing new.
  }, idempotent: true);

  @override
  Future<String?> confirmation({required String roomId, required String key}) =>
      withRetry(() async {
        // Owned by Infrastructure (#50): one uuid, or null.
        final Object? id;
        try {
          id = await _client
              .rpc<Object?>(
                'get_confirmation',
                params: {'p_room_id': checkedUuid(roomId), 'p_key': key},
              )
              .retry(enabled: false);
        } on PostgrestException catch (error) {
          // Its session was deleted since (#256), told only to who saved it.
          if (error.message != 'session_deleted') rethrow;
          throw SessionRefused(SessionRefusal.deleted, cause: error);
        }
        return id is String && id.isNotEmpty ? id : null;
      }, idempotent: true);

  @override
  Future<Set<String>> lastAttendees(String roomId) => withRetry(
    () async => {
      ...rowsOf(
        await _client
            .rpc<List<dynamic>>(
              'get_last_attendees',
              params: {'p_room_id': checkedUuid(roomId)},
            )
            .retry(enabled: false),
        (row) => switch (row) {
          {'membership_id': final String id} => id,
          _ => null,
        },
      ),
    },
    idempotent: true,
  );

  @override
  Future<CycleProgress> cycleProgress(String? cycleId) async {
    if (cycleId == null) return const CycleProgress();
    final id = checkedUuid(cycleId);
    return withRetry(() async {
      final coveredCall = Future.value(
        _client
            .rpc<List<dynamic>>(
              'get_cycle_progress',
              params: {'p_cycle_id': id},
            )
            .retry(enabled: false),
      );
      final seenCall = _roomSeen(id);
      await Future.wait(<Future<Object?>>[coveredCall, seenCall]);
      return CycleProgress(
        roomSeen: await seenCall,
        coveredBy: {
          for (final (membership, covered) in rowsOf(
            await coveredCall,
            (row) => switch (row) {
              {
                'membership_id': final String membership,
                'covered_episode_ids': final List<dynamic> covered,
              } =>
                (membership, {...covered.whereType<String>()}),
              _ => null,
            },
          ))
            membership: covered,
        },
      );
    }, idempotent: true);
  }

  /// The episodes of every session of the cycle, read page by page: a long
  /// series can pass the API's limit.
  Future<Set<String>> _roomSeen(String cycleId) async {
    final sessions = await _all(
      (from, to) => _client
          .from('watch_sessions')
          .select('id')
          .eq('cycle_id', cycleId)
          .order('id', ascending: true)
          .range(from, to)
          .count(CountOption.exact)
          .retry(enabled: false),
      'id',
    );
    final seen = <String>{};
    // 100 at a time: the ids are part of the address.
    for (var at = 0; at < sessions.length; at += 100) {
      final chunk = sessions.skip(at).take(100).toList();
      seen.addAll(
        await _all(
          (from, to) => _client
              .from('watch_session_episodes')
              .select('episode_id')
              .inFilter('session_id', chunk)
              .order('episode_id', ascending: true)
              .order('session_id', ascending: true)
              .range(from, to)
              .count(CountOption.exact)
              .retry(enabled: false),
          'episode_id',
        ),
      );
    }
    return seen;
  }

  /// One column of every row, checked against the server's exact count.
  Future<List<String>> _all(
    Future<PostgrestResponse<PostgrestList>> Function(int from, int to) page,
    String column,
  ) async {
    final found = <String>[];
    for (var from = 0; ; from += _page) {
      final answer = await page(from, from + _page - 1);
      found.addAll(
        rowsOf(
          answer.data,
          (row) => switch (row) {
            final Map<String, dynamic> map when map[column] is String =>
              map[column] as String,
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
}
