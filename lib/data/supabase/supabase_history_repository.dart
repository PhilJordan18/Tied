import 'package:supabase_flutter/supabase_flutter.dart';

import '../data_errors.dart';
import '../history_repository.dart';
import '../retry.dart';
import 'rows.dart';
import 'supabase_work_repository.dart' show workTitlesFrom;

/// The past sessions of a room on Supabase (#48).
class SupabaseHistoryRepository implements HistoryRepository {
  const SupabaseHistoryRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<List<PastSession>> sessions(
    String roomId, {
    required String? before,
  }) => withRetry(
    () async => rowsOf(
      await _client
          .rpc<List<dynamic>>(
            'list_room_sessions',
            params: {
              'p_room_id': checkedUuid(roomId),
              'p_before_session_id': before == null
                  ? null
                  : checkedUuid(before),
            },
          )
          .retry(enabled: false),
      (row) => switch (row) {
        {
          'session_id': final String id,
          'work_id': final String workId,
          'cycle_id': final String cycleId,
          'cycle_number': final int cycleNumber,
          'confirmed_at': final String at,
          'episode_ordinals': final List<dynamic> episodes,
          'attended': final bool attended,
          'other_attendee_names': final List<dynamic> others,
        } =>
          PastSession(
            id: id,
            workId: workId,
            cycleId: cycleId,
            cycleNumber: cycleNumber,
            confirmedAt: DateTime.parse(at),
            episodes: [...episodes.cast<int>()],
            attended: attended,
            others: [...others.cast<String>()],
            // Since #51; a server without them reads as never corrected.
            revision: switch (row['revision']) {
              final int n when n >= 1 => n,
              _ => 1,
            },
            correctedBy: switch (row['corrected_by_name']) {
              final String name => name,
              _ => null,
            },
            correctedAt: switch (row['corrected_at']) {
              final String at => DateTime.parse(at),
              _ => null,
            },
            attendeeIds: _strings(row['attendee_membership_ids']) ?? const [],
            canCorrect: row['can_correct'] == true,
            former: _strings(row['former_attendee_names']) ?? const [],
            previousEpisodes: _ints(row['previous_episode_ordinals']),
            previousAttended: switch (row['previous_attended']) {
              final bool was => was,
              _ => null,
            },
            previousOthers: _strings(row['previous_other_attendee_names']),
          ),
        _ => null,
      },
    ),
    idempotent: true,
  );

  @override
  Future<int?> resume(String cycleId) => withRetry(
    () => _client
        .rpc<int?>(
          'get_cycle_resume',
          params: {'p_cycle_id': checkedUuid(cycleId)},
        )
        .retry(enabled: false),
    idempotent: true,
  );

  @override
  Future<List<int>> toCatchUp(String cycleId, {required String memberId}) =>
      withRetry(() async {
        final rows = await _client
            .rpc<List<dynamic>>(
              'get_cycle_progress',
              params: {'p_cycle_id': checkedUuid(cycleId)},
            )
            .retry(enabled: false);
        // The answer holds everyone's progress: only the reader's goes further.
        final missed = rowOf<List<String>>(
          [
            for (final row in rows)
              if (row case {'member_id': final String id} when id == memberId)
                row,
          ],
          (row) => switch (row) {
            {'outstanding_episode_ids': final List<dynamic> ids} => [
              ...ids.cast<String>(),
            ],
            _ => null,
          },
        );
        // 100 at a time: the ids are part of the address.
        final pages = await Future.wait([
          for (var from = 0; from < missed.length; from += 100)
            Future.value(
              _client
                  .from('episodes')
                  .select('ordinal')
                  .inFilter('id', missed.skip(from).take(100).toList())
                  .retry(enabled: false),
            ),
        ]);
        final ordinals = [
          for (final page in pages)
            ...rowsOf<int>(
              page,
              (row) => switch (row) {
                {'ordinal': final int ordinal} => ordinal,
                _ => null,
              },
            ),
        ];
        // A cut answer would hide an episode to catch up.
        if (ordinals.length != missed.length) {
          throw const DataFailure(FailureKind.unexpected);
        }
        return ordinals..sort();
      }, idempotent: true);

  @override
  Future<Map<String, PastWork>> works(Set<String> workIds) =>
      withRetry(() async {
        final ids = [for (final id in workIds) checkedUuid(id)];
        final pages = await Future.wait([
          for (var from = 0; from < ids.length; from += 100)
            Future.value(
              _client
                  .from('works')
                  .select(
                    'id,kind,title,title_fr,original_title,poster_path,airing',
                  )
                  .inFilter('id', ids.skip(from).take(100).toList())
                  .retry(enabled: false),
            ),
        ]);
        return Map.fromEntries([
          for (final page in pages)
            ...rowsOf(
              page,
              (row) => switch (row) {
                final Map<String, dynamic> names &&
                    {
                      'id': final String id,
                      'kind': final String kind,
                      'airing': final bool? airing,
                    } =>
                  MapEntry(id, (
                    titles: workTitlesFrom(names),
                    film: kind == 'film',
                    // Unknown counts as over, as on the server.
                    airing: airing ?? false,
                  )),
                _ => null,
              },
            ),
        ]);
      }, idempotent: true);

  static List<String>? _strings(Object? value) => switch (value) {
    final List<dynamic> all => [...all.whereType<String>()],
    _ => null,
  };

  static List<int>? _ints(Object? value) => switch (value) {
    final List<dynamic> all => [...all.whereType<int>()],
    _ => null,
  };
}
