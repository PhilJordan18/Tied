import 'package:supabase_flutter/supabase_flutter.dart';

import '../archive_repository.dart';
import '../data_errors.dart';
import '../retry.dart';
import 'rows.dart';

/// Archiving a room on Supabase (#60). The server knows who asks and answers.
class SupabaseArchiveRepository implements ArchiveRepository {
  const SupabaseArchiveRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<ArchiveRequest?> latest(String roomId) => withRetry(() async {
    final rows = await _client
        .rpc<List<dynamic>>(
          'get_archive_request',
          params: {'p_room_id': checkedUuid(roomId)},
        )
        .retry(enabled: false);
    return rows.isEmpty ? null : rowOf(rows, _request);
  }, idempotent: true);

  @override
  Future<void> ask(
    String roomId,
    String membershipId, {
    required String requestKey,
  }) => _write(
    'request_archive',
    () => {
      'p_room_id': checkedUuid(roomId),
      'p_membership_id': checkedUuid(membershipId),
      'p_request_key': requestKey,
    },
  );

  @override
  Future<void> answer(String requestId, {required bool accept}) => _write(
    'answer_archive_request',
    () => {'p_request_id': checkedUuid(requestId), 'p_accept': accept},
  );

  @override
  Future<void> cancel(String requestId) => _write(
    'cancel_archive_request',
    () => {'p_request_id': checkedUuid(requestId)},
  );

  @override
  Future<void> archiveAlone(String roomId, String membershipId) => _write(
    'archive_room',
    () => {
      'p_room_id': checkedUuid(roomId),
      'p_membership_id': checkedUuid(membershipId),
    },
  );

  Future<void> _write(String function, Map<String, Object> Function() params) {
    final member = _client.auth.currentUser?.id;
    return withRetry(
      () async {
        try {
          await _client
              .rpc<void>(function, params: params())
              .retry(enabled: false);
        } on PostgrestException catch (error) {
          final refusal = switch (error.message) {
            'archive_request_open' => ArchiveRefusal.alreadyAsked,
            'archive_request_closed' => ArchiveRefusal.requestOver,
            'no_member_to_answer' => ArchiveRefusal.nobodyToAnswer,
            'member_unavailable' => ArchiveRefusal.notNow,
            'members_remain' => ArchiveRefusal.membersRemain,
            'room_archived' => ArchiveRefusal.archived,
            _ => null,
          };
          if (refusal == null) rethrow;
          throw ArchiveRefused(refusal, error);
        }
      },
      idempotent: true,
      // Another member signed in meanwhile would answer in their own name.
      stillWanted: () => _client.auth.currentUser?.id == member,
    );
  }

  static ArchiveRequest? _request(Object? row) => switch (row) {
    {
      'request_id': final String id,
      'state': final String state,
      'requested_by_name': final String askedBy,
      'requested_by_me': final bool mine,
      'agreed_by_name': final String? agreedBy,
      'agreed_by_me': final bool agreedByMe,
    } =>
      switch (ArchiveState.values.asNameMap()[state]) {
        final state? => (
          id: id,
          state: state,
          askedBy: askedBy,
          mine: mine,
          agreedBy: agreedBy,
          agreedByMe: agreedByMe,
        ),
        null => null,
      },
    _ => null,
  };
}
