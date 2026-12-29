import 'data_errors.dart';

enum MemberRole { creator, member }

/// Someone in a room, with what the room knows of them.
class Member {
  const Member({
    required this.id,
    required this.membershipId,
    required this.displayName,
    required this.role,
    required this.since,
  });

  final String id;

  /// Their admission. Someone let in again has another one.
  final String membershipId;
  final String displayName;

  /// From the server. It decides which actions are shown, never which are
  /// allowed: the server refuses the others.
  final MemberRole role;
  final DateTime since;
}

/// A group of members who watch together.
class Room {
  const Room({required this.id, required this.name, this.archivedAt});

  final String id;
  final String name;

  /// Since when the room is only read (#61), or null while it is in use. It
  /// decides alone: a request to archive that was accepted does not.
  final DateTime? archivedAt;

  bool get archived => archivedAt != null;
}

/// Why a room was not created, when the page has something of its own to do.
enum RoomRefusal {
  /// The creator has no display name yet.
  displayNameRequired,

  /// The key already created a room, under another name.
  alreadyCreated,
  nameInvalid,
}

class RoomRefused extends DataFailure {
  const RoomRefused(this.refusal, [Object? cause])
    : super(FailureKind.refused, cause);

  final RoomRefusal refusal;
}

/// Why someone is still in the room they asked to leave.
enum LeaveRefusal {
  /// They run the room now: someone has to take it over.
  creatorCannotLeave,

  /// The person chosen cannot take the room over.
  memberUnavailable,

  /// Nobody was chosen and nobody can. Never the answer to
  /// [RoomsRepository.handOver], which always names someone.
  noSuccessor,

  /// Someone is in the room: it does not close under them.
  membersRemain,
  archived,
}

class LeaveRefused extends DataFailure {
  const LeaveRefused(this.refusal, [Object? cause])
    : super(FailureKind.refused, cause);

  final LeaveRefusal refusal;
}

/// The limit of the server, in code points, on the name as
/// `cleanDisplayName` writes it.
const int roomNameLimit = 120;

abstract interface class RoomsRepository {
  /// The rooms [memberId] belongs to.
  Future<List<Room>> rooms(String memberId);

  Future<Room> room(String roomId);

  Future<List<Member>> members(String roomId);

  /// Ends one admission, for the creator of the room; its link and the requests
  /// that wait end with it. Ending it again changes nothing. Never tried again
  /// by itself: after a failure, read [members] to know.
  Future<void> remove(String roomId, String membershipId);

  /// Ends the signed-in person's own admission; in an archive, for whoever ran
  /// it too, and for good. Sent again with the same
  /// [membershipId], it has the effect of once, even when the answer was lost.
  /// Throws [LeaveRefused].
  Future<void> leave(String roomId, String membershipId);

  /// The same for the person who runs the room: [successorMembershipId] runs it
  /// from then on, and its link and the requests that wait end. Sent again, the
  /// first successor stands.
  Future<void> handOver(
    String roomId,
    String membershipId,
    String successorMembershipId,
  );

  /// The same for someone alone in the room they run: it closes for good, and
  /// nobody reads it any more.
  Future<void> close(String roomId, String membershipId);

  /// Creates a room whose creator is the signed-in person. The same
  /// [requestKey] and [name] return the same room; another name throws
  /// [RoomRefused].
  Future<Room> createRoom({required String name, required String requestKey});
}
