import 'package:supabase_flutter/supabase_flutter.dart';

import '../data_errors.dart';
import '../retry.dart';
import '../rooms_repository.dart';
import 'rows.dart';

/// The rooms on Supabase (#16). Who asks comes from the session, on the
/// server: no person is ever sent.
class SupabaseRoomsRepository implements RoomsRepository {
  const SupabaseRoomsRepository(this._client);

  final SupabaseClient _client;

  /// The server only shows the rooms of the signed-in person, so [memberId]
  /// is not sent.
  @override
  Future<List<Room>> rooms(String memberId) => withRetry(
    () async => rowsOf(
      await _client
          .from('rooms')
          .select('id,name,archived_at')
          .order('created_at', ascending: true)
          .retry(enabled: false),
      _room,
    ),
    idempotent: true,
  );

  @override
  Future<Room> room(String roomId) => withRetry(() async {
    final rows = await _client
        .from('rooms')
        .select('id,name,archived_at')
        .eq('id', checkedUuid(roomId))
        .retry(enabled: false);
    if (rows.isEmpty) throw const DataFailure(FailureKind.notFound);
    return rowOf(rows, _room);
  }, idempotent: true);

  @override
  Future<List<Member>> members(String roomId) => withRetry(
    () async => rowsOf(
      await _client
          .rpc<List<dynamic>>(
            'list_room_members',
            params: {'p_room_id': checkedUuid(roomId)},
          )
          .retry(enabled: false),
      (row) => switch (row) {
        {
          'member_id': final String id,
          'membership_id': final String membershipId,
          'display_name': final String name,
          'role': final String role,
          'started_at': final String since,
        } =>
          Member(
            id: id,
            membershipId: membershipId,
            displayName: name,
            role: MemberRole.values.byName(role),
            since: DateTime.parse(since),
          ),
        _ => null,
      },
    ),
    idempotent: true,
  );

  @override
  Future<void> remove(String roomId, String membershipId) => withRetry(
    () => _client
        .rpc<void>(
          'remove_member',
          params: {
            'p_room_id': checkedUuid(roomId),
            'p_membership_id': checkedUuid(membershipId),
          },
        )
        .retry(enabled: false),
    idempotent: false,
  );

  @override
  Future<void> leave(String roomId, String membershipId) => _depart(
    'leave_room',
    () => {
      'p_room_id': checkedUuid(roomId),
      'p_membership_id': checkedUuid(membershipId),
    },
  );

  @override
  Future<void> close(String roomId, String membershipId) => _depart(
    'close_room',
    () => {
      'p_room_id': checkedUuid(roomId),
      'p_membership_id': checkedUuid(membershipId),
    },
  );

  @override
  Future<void> handOver(
    String roomId,
    String membershipId,
    String successorMembershipId,
  ) => _depart(
    'hand_over_room',
    () => {
      'p_room_id': checkedUuid(roomId),
      'p_membership_id': checkedUuid(membershipId),
      'p_successor_id': checkedUuid(successorMembershipId),
    },
  );

  /// Tried again by itself: the same admission gives the same row (#59, #63, #64).
  Future<void> _depart(
    String function,
    Map<String, String> Function() params,
  ) => withRetry(() async {
    try {
      await _client.rpc<void>(function, params: params()).retry(enabled: false);
    } on PostgrestException catch (error) {
      final refusal = switch (error.message) {
        'creator_cannot_leave' => LeaveRefusal.creatorCannotLeave,
        'member_unavailable' => LeaveRefusal.memberUnavailable,
        'no_successor' => LeaveRefusal.noSuccessor,
        'members_remain' => LeaveRefusal.membersRemain,
        'room_archived' => LeaveRefusal.archived,
        _ => null,
      };
      if (refusal == null) rethrow;
      throw LeaveRefused(refusal, error);
    }
  }, idempotent: true);

  @override
  Future<Room> createRoom({required String name, required String requestKey}) =>
      withRetry(() async {
        try {
          return rowOf<Room>(
            await _client
                .rpc<List<dynamic>>(
                  'create_room',
                  params: {'p_request_key': requestKey, 'p_name': name},
                )
                .retry(enabled: false),
            _room,
          );
        } on PostgrestException catch (error) {
          final refusal = switch (error.message) {
            'display_name_required' => RoomRefusal.displayNameRequired,
            'request_key_conflict' => RoomRefusal.alreadyCreated,
            'room_name_invalid' => RoomRefusal.nameInvalid,
            _ => null,
          };
          if (refusal == null) rethrow;
          throw RoomRefused(refusal, error);
        }
      }, idempotent: true);

  static Room? _room(Object? row) => switch (row) {
    {'id': final String id, 'name': final String name} => Room(
      id: id,
      name: name,
      // `create_room` does not give it: a new room is in use.
      archivedAt: switch (row['archived_at']) {
        null => null,
        final String at => DateTime.parse(at),
        final other => throw FormatException('archived_at', other),
      },
    ),
    _ => null,
  };
}
