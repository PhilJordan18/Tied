enum InvitationState { live, expired, revoked }

/// The link of a room: its dates and its state, never what opens it.
class Invitation {
  const Invitation({
    required this.id,
    required this.expiresAt,
    required this.state,
  });

  final String id;
  final DateTime expiresAt;

  /// From the server's clock, never worked out here.
  final InvitationState state;

  bool get live => state == InvitationState.live;
}

/// A link that was just created. The token lets its holder ask to join and is
/// given once: keep it in memory only, never in a log, an error or a location.
class NewInvitation {
  const NewInvitation({
    required this.id,
    required this.token,
    required this.expiresAt,
  });

  final String id;
  final String token;
  final DateTime expiresAt;
}

/// The invitation link of a room (#16). For the creator of the room only.
abstract interface class InvitationsRepository {
  /// Creates the link of the room and ends the previous one. Never retried
  /// automatically: each call ends the link before it.
  Future<NewInvitation> create(String roomId);

  /// The newest link of the room, live or not, or null when it never had one.
  Future<Invitation?> newest(String roomId);

  /// Ends the link. Nobody leaves the room.
  Future<Invitation> revoke(String invitationId);
}
