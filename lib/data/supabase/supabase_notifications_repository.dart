import 'package:supabase_flutter/supabase_flutter.dart';

import '../notifications_repository.dart';
import '../retry.dart';
import 'rows.dart';

/// The notifications on Supabase (#62): the server knows whose they are.
class SupabaseNotificationsRepository implements NotificationsRepository {
  const SupabaseNotificationsRepository(this._client);

  final SupabaseClient _client;

  static const _kinds = {
    'became_creator': NotificationKind.becameCreator,
    'removed_from_room': NotificationKind.removedFromRoom,
    'archive_requested': NotificationKind.archiveRequested,
    'room_archived': NotificationKind.roomArchived,
    'archive_refused': NotificationKind.archiveRefused,
  };

  static bool _unknown(Object? row) => switch (row) {
    {'kind': final String kind} => !_kinds.containsKey(kind),
    _ => false,
  };

  @override
  Future<List<RoomNotification>> list() => withRetry(() async {
    final rows = await _client
        .rpc<List<dynamic>>('list_notifications')
        .retry(enabled: false);
    return rowsOf(
      [
        for (final row in rows)
          if (!_unknown(row)) row,
      ],
      (row) => switch (row) {
        {
          'id': final String id,
          'kind': final String kind,
          'room_name': final String name,
          'room_id': final String? roomId,
          'created_at': final String created,
          'read_at': final String? readAt,
        } =>
          switch (DateTime.tryParse(created)) {
            final at? => (
              id: id,
              kind: _kinds[kind]!,
              roomName: name,
              roomId: roomId,
              at: at,
              read: readAt != null,
            ),
            null => null,
          },
        _ => null,
      },
    );
  }, idempotent: true);

  @override
  Future<void> markRead(Set<String> ids) {
    final member = _client.auth.currentUser?.id;
    return withRetry(
      () => _client
          .rpc<void>(
            'mark_notifications_read',
            params: {
              'p_notification_ids': [...ids],
            },
          )
          .retry(enabled: false),
      idempotent: true,
      // Never again for whoever signed in meanwhile.
      stillWanted: () => _client.auth.currentUser?.id == member,
    );
  }
}
