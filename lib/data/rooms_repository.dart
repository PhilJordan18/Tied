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
  const Room({required this.id, required this.name, this.archived = false});

  final String id;
  final String name;

  /// Only [RoomsRepository.rooms] says so.
  final bool archived;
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

  /// Creates a room whose creator is the signed-in person. The same
  /// [requestKey] and [name] return the same room; another name throws
  /// [RoomRefused].
  Future<Room> createRoom({required String name, required String requestKey});
}
