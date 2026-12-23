import 'package:supabase_flutter/supabase_flutter.dart';

import '../join_requests_repository.dart';
import '../retry.dart';
import 'rows.dart';

/// The requests to join a room on Supabase (#17).
class SupabaseJoinRequestsRepository implements JoinRequestsRepository {
  const SupabaseJoinRequestsRepository(this._client);

  final SupabaseClient _client;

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
