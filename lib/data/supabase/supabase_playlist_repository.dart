import 'package:supabase_flutter/supabase_flutter.dart';

import '../playlist_repository.dart';
import '../retry.dart';
import 'rows.dart';

/// The server's word for where a room is with a title.
TitleState titleStateFrom(String state) => switch (state) {
  'ready' || 'watching' => TitleState.toWatch,
  'up_to_date' => TitleState.upToDate,
  'finished' => TitleState.finished,
  _ => TitleState.unknown,
};

/// The playlist of a room on Supabase (#38, #40).
class SupabasePlaylistRepository implements PlaylistRepository {
  const SupabasePlaylistRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<List<PlaylistEntry>> playlist(String roomId) => withRetry(
    () async => rowsOf(
      await _client
          .rpc<List<dynamic>>(
            'list_playlist',
            params: {'p_room_id': checkedUuid(roomId)},
          )
          .retry(enabled: false),
      (row) => switch (row) {
        {
          'entry_id': final String id,
          'work_id': final String workId,
          'proposer_display_name': final String name,
          'proposed_by_me': final bool mine,
          'can_withdraw': final bool canWithdraw,
          'can_stop': final bool canStop,
          'state': final String state,
        } =>
          PlaylistEntry(
            id: id,
            workId: workId,
            proposerName: name,
            mine: mine,
            canWithdraw: canWithdraw,
            canStop: canStop,
            state: titleStateFrom(state),
          ),
        _ => null,
      },
    ),
    idempotent: true,
  );

  @override
  Future<void> propose(String roomId, String workId) => _change(
    () async => rowOf<String>(
      await _client
          .rpc<List<dynamic>>(
            'propose_title',
            params: {
              'p_room_id': checkedUuid(roomId),
              'p_work_id': checkedUuid(workId),
            },
          )
          .retry(enabled: false),
      (row) => switch (row) {
        {'entry_id': final String id} => id,
        _ => null,
      },
    ),
  );

  @override
  Future<void> withdraw(String roomId, String entryId) => _change(
    () => _client
        .rpc<bool>(
          'withdraw_title',
          params: {
            'p_room_id': checkedUuid(roomId),
            'p_entry_id': checkedUuid(entryId),
          },
        )
        .retry(enabled: false),
  );

  @override
  Future<void> move(
    String roomId,
    String entryId, {
    required String? afterId,
  }) => _change(
    () => _client
        .rpc<void>(
          'move_title',
          params: {
            'p_room_id': checkedUuid(roomId),
            'p_entry_id': checkedUuid(entryId),
            'p_after_entry_id': afterId == null ? null : checkedUuid(afterId),
          },
        )
        .retry(enabled: false),
  );

  /// shortcut: false until `list_playlist_groups` and `reorder_playlist` are in
  /// dev (Infrastructure, #42); then true, with a real-server journey.
  @override
  bool get canReorder => false;

  /// shortcut: false, and nothing sent, until the freeze functions of #44 are
  /// in dev (Infrastructure); then the calls, true, and a real-server journey.
  @override
  bool get canFreeze => false;

  @override
  Future<FreezeState> freezeState(String roomId) async => FreezeState.none;

  @override
  Future<void> freeze(String roomId, {required List<String> base}) =>
      throw UnsupportedError('freeze_playlist is not on the server yet (#44)');

  @override
  Future<void> unfreeze(String roomId, String freezeId) =>
      throw UnsupportedError(
        'unfreeze_playlist is not on the server yet (#44)',
      );

  @override
  Future<Map<String, int>> groups(String roomId) =>
      withRetry(idempotent: true, () async {
        final rows = rowsOf(
          await _client
              .rpc<List<dynamic>>(
                'list_playlist_groups',
                params: {'p_room_id': checkedUuid(roomId)},
              )
              .retry(enabled: false),
          (row) => switch (row) {
            {'entry_id': final String id, 'group_number': final int group} => (
              id,
              group,
            ),
            _ => null,
          },
        );
        return {for (final (id, group) in rows) id: group};
      });

  @override
  Future<void> reorder(
    String roomId, {
    required List<String> base,
    required List<String> order,
  }) => _change(
    () => _client
        .rpc<void>(
          'reorder_playlist',
          params: {
            'p_room_id': checkedUuid(roomId),
            'p_base': [for (final id in base) checkedUuid(id)],
            'p_order': [for (final id in order) checkedUuid(id)],
          },
        )
        .retry(enabled: false),
  );

  @override
  Future<CurrentTitle?> current(String roomId) =>
      withRetry<CurrentTitle?>(() async {
        final rows = await _client
            .rpc<List<dynamic>>(
              'get_current_title',
              params: {'p_room_id': checkedUuid(roomId)},
            )
            .retry(enabled: false);
        if (rows.isEmpty) return null;
        return rowOf<CurrentTitle>(
          rows,
          (row) => switch (row) {
            {
              'entry_id': final String id,
              'work_id': final String workId,
              'cycle_id': final String? cycleId,
              'resume_ordinal': final int? resume,
              'state': final String state,
            } =>
              CurrentTitle(
                id: id,
                workId: workId,
                state: titleStateFrom(state),
                resume: resume,
                cycleId: cycleId,
              ),
            _ => null,
          },
        );
      }, idempotent: true);

  @override
  Future<void> start(String roomId, String entryId) => _change(
    () => _client
        .rpc<List<dynamic>>(
          'start_title',
          params: {
            'p_room_id': checkedUuid(roomId),
            'p_entry_id': checkedUuid(entryId),
          },
        )
        .retry(enabled: false),
  );

  @override
  Future<bool> stop(
    String roomId,
    String entryId, {
    required bool inProgress,
  }) => _change(
    () => _client
        .rpc<bool>(
          'stop_title',
          params: {
            'p_room_id': checkedUuid(roomId),
            'p_entry_id': checkedUuid(entryId),
            'p_in_progress': inProgress,
          },
        )
        .retry(enabled: false),
  );

  @override
  Future<Map<String, String>> proposedIn(String workId) => withRetry(
    () async => {
      for (final (room, name) in rowsOf(
        await _client
            .from('playlist_entries')
            .select('room_id,proposer_display_name_snapshot')
            .eq('work_id', checkedUuid(workId))
            .retry(enabled: false),
        (row) => switch (row) {
          {
            'room_id': final String room,
            'proposer_display_name_snapshot': final String name,
          } =>
            (room, name),
          _ => null,
        },
      ))
        room: name,
    },
    idempotent: true,
  );

  /// Every change can be sent twice.
  /// shortcut: a retry that lands after the title was taken out puts it back,
  /// until `propose_title` takes a request key.
  Future<T> _change<T>(Future<T> Function() send) => withRetry(() async {
    try {
      return await send();
    } on PostgrestException catch (error) {
      final refusal = switch (error.message) {
        'title_already_proposed' => PlaylistRefusal.alreadyProposed,
        'display_name_required' => PlaylistRefusal.displayNameRequired,
        'proposal_not_yours' ||
        'title_already_started' => PlaylistRefusal.notWithdrawable,
        'playlist_changed' || 'playlist_frozen' => PlaylistRefusal.changed,
        'room_archived' ||
        'work_unavailable' ||
        'proposal_unavailable' ||
        'title_in_progress' ||
        'title_already_finished' ||
        'title_not_started' ||
        'invalid_playlist_order' => PlaylistRefusal.unavailable,
        _ => null,
      };
      if (refusal == null) rethrow;
      throw PlaylistRefused(refusal, error);
    }
  }, idempotent: true);
}
