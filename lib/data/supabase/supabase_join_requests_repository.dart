import 'package:supabase_flutter/supabase_flutter.dart';

import '../join_requests_repository.dart';
import '../retry.dart';
import 'rows.dart';

/// The requests to join a room on Supabase (#17).
class SupabaseJoinRequestsRepository implements JoinRequestsRepository {
  const SupabaseJoinRequestsRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<InvitationPreview> preview(String token) => _withToken(
    'preview_invitation',
    token,
    (row) => switch (row) {
      {
        'room_name': final String roomName,
        'inviter_name': final String inviterName,
        'state': final String state,
        'room_id': final String? roomId,
      }
          when (state == 'member') == (roomId != null) =>
        InvitationPreview(
          roomName: roomName,
          inviterName: inviterName,
          standing: InvitationStanding.values.byName(state),
          roomId: roomId,
        ),
      _ => null,
    },
  );

  @override
  Future<String?> ask(String token) async {
    final (roomId,) = await _withToken(
      'request_to_join',
      token,
      (row) => switch (row) {
        {'state': 'waiting'} => (null,),
        {'state': 'member', 'room_id': final String roomId} => (roomId,),
        _ => null,
      },
    );
    return roomId;
  }

  @override
  Future<List<MyJoinRequest>> mine() => withRetry(
    () async => rowsOf(
      await _client
          .rpc<List<dynamic>>('my_join_requests')
          .retry(enabled: false),
      (row) => switch (row) {
        {'id': final String id, 'room_name': final String roomName} =>
          MyJoinRequest(id: id, roomName: roomName),
        _ => null,
      },
    ),
    idempotent: true,
  );

  Future<T> _withToken<T extends Object>(
    String function,
    String token,
    T? Function(Object? row) read,
  ) => withRetry(() async {
    try {
      return rowOf<T>(
        await _client
            .rpc<List<dynamic>>(function, params: {'p_token': token})
            .retry(enabled: false),
        read,
      );
    } on PostgrestException catch (error) {
      throw switch (error.message) {
        'invitation_unavailable' => InvitationUnavailable(error),
        'display_name_required' => JoinNameRequired(error),
        _ => error,
      };
    }
  }, idempotent: true);

  @override
  Future<List<JoinRequest>> waiting(String roomId) => withRetry(
    () async => rowsOf(
      await _client
          .rpc<List<dynamic>>(
            'list_join_requests',
            params: {'p_room_id': checkedUuid(roomId)},
          )
          .retry(enabled: false),
      (row) => switch (row) {
        {'id': final String id, 'display_name': final String name} =>
          JoinRequest(id: id, displayName: name),
        _ => null,
      },
    ),
    idempotent: true,
  );

  @override
  Future<void> answer(JoinRequest request, {required bool accept}) =>
      withRetry(() async {
        try {
          rowOf<String>(
            await _client
                .rpc<List<dynamic>>(
                  'answer_join_request',
                  params: {
                    'p_request_id': checkedUuid(request.id),
                    'p_accept': accept,
                    'p_name_seen': request.displayName,
                  },
                )
                .retry(enabled: false),
            (row) => switch (row) {
              {'outcome': final String outcome}
                  when outcome == (accept ? 'accepted' : 'refused') =>
                outcome,
              _ => null,
            },
          );
        } on PostgrestException catch (error) {
          final refusal = switch (error.message) {
            'join_request_closed' => JoinRefusal.closed,
            'display_name_changed' => JoinRefusal.nameChanged,
            _ => null,
          };
          if (refusal == null) rethrow;
          throw JoinAnswerRefused(refusal, error);
        }
      }, idempotent: true);
}
