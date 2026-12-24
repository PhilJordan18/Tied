import 'package:supabase_flutter/supabase_flutter.dart';

import '../playlist_repository.dart';
import '../retry.dart';
import 'rows.dart';

/// The playlist of a room on Supabase (#38).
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
        } =>
          PlaylistEntry(
            id: id,
            workId: workId,
            proposerName: name,
            mine: mine,
            canWithdraw: canWithdraw,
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

  /// Both changes can be sent twice.
  /// shortcut: a retry that lands after the title was taken out puts it back,
  /// until `propose_title` takes a request key.
  Future<void> _change(Future<Object?> Function() send) => withRetry(() async {
    try {
      await send();
    } on PostgrestException catch (error) {
      final refusal = switch (error.message) {
        'title_already_proposed' => PlaylistRefusal.alreadyProposed,
        'display_name_required' => PlaylistRefusal.displayNameRequired,
        'proposal_not_yours' ||
        'title_already_started' => PlaylistRefusal.notWithdrawable,
        'room_archived' || 'work_unavailable' => PlaylistRefusal.unavailable,
        _ => null,
      };
      if (refusal == null) rethrow;
      throw PlaylistRefused(refusal, error);
    }
  }, idempotent: true);
}
