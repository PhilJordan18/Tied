class Member {
  const Member({required this.id, required this.displayName});

  final String id;
  final String displayName;
}

/// A group of members who watch together. Provisional model (#72).
class Room {
  const Room({
    required this.id,
    required this.name,
    required this.creatorId,
    required this.memberIds,
  });

  final String id;
  final String name;
  final String creatorId;
  final List<String> memberIds;
}

abstract interface class RoomsRepository {
  /// The rooms [memberId] belongs to.
  Future<List<Room>> rooms(String memberId);

  Future<Room> room(String roomId);

  Future<List<Member>> members(String roomId);
}
