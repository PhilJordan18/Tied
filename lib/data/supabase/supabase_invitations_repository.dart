import 'package:supabase_flutter/supabase_flutter.dart';

import '../invitations_repository.dart';
import '../retry.dart';
import 'rows.dart';

/// The invitation link of a room on Supabase (#16).
class SupabaseInvitationsRepository implements InvitationsRepository {
  const SupabaseInvitationsRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<NewInvitation> create(String roomId) => withRetry(
    () async => rowOf(
      await _client
          .rpc<List<dynamic>>(
            'create_invitation',
            params: {'p_room_id': checkedUuid(roomId)},
          )
          .retry(enabled: false),
      (row) => switch (row) {
        {
          'id': final String id,
          'token': final String token,
          'expires_at': final String expiresAt,
        } =>
          NewInvitation(
            id: id,
            token: token,
            expiresAt: DateTime.parse(expiresAt),
          ),
        _ => null,
      },
    ),
    idempotent: false,
  );

  @override
  Future<Invitation?> newest(String roomId) => withRetry(
    () async => rowsOf(
      await _client
          .rpc<List<dynamic>>(
            'list_invitations',
            params: {'p_room_id': checkedUuid(roomId)},
          )
          .retry(enabled: false),
      _invitation,
    ).firstOrNull,
    idempotent: true,
  );

  /// Ending the same link twice has the effect of ending it once.
  @override
  Future<Invitation> revoke(String invitationId) => withRetry(
    () async => rowOf(
      await _client
          .rpc<List<dynamic>>(
            'revoke_invitation',
            params: {'p_invitation_id': checkedUuid(invitationId)},
          )
          .retry(enabled: false),
      _invitation,
    ),
    idempotent: true,
  );

  static Invitation? _invitation(Object? row) => switch (row) {
    {
      'id': final String id,
      'expires_at': final String expiresAt,
      'state': final String state,
    } =>
      Invitation(
        id: id,
        expiresAt: DateTime.parse(expiresAt),
        state: InvitationState.values.byName(state),
      ),
    _ => null,
  };
}
