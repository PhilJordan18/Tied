import 'dart:async';

import 'package:tied/data/data_errors.dart';
import 'package:tied/data/invitations_repository.dart';
import 'package:tied/data/join_requests_repository.dart';
import 'package:tied/data/rooms_repository.dart';

/// A server the test controls: rooms, their members and their links. It
/// follows the rules of the SQL that the pages depend on.
class FakeServer
    implements RoomsRepository, InvitationsRepository, JoinRequestsRepository {
  FakeServer({this.viewer = 'me'});

  final String viewer;
  final Map<String, ({Room room, List<Member> members})> all = {};
  final Map<String, Room> byKey = {};
  final List<({String name, String key})> created = [];
  final Map<String, List<Invitation>> links = {};

  /// Who asks to join, by room.
  final Map<String, List<JoinRequest>> asks = {};

  /// Every answer that was sent.
  final List<({String id, bool accept, String name})> answers = [];

  /// Every call, by its name.
  final List<String> calls = [];

  /// Thrown instead of the answers of the calls named here.
  final Map<String, Object> failures = {};

  /// Holds the answer of the calls named here. What they do is done first.
  final Map<String, Completer<void>> holds = {};

  void addRoom(
    String id,
    String name, {
    MemberRole role = MemberRole.creator,
    int others = 0,
  }) {
    all[id] = (
      room: Room(id: id, name: name),
      members: [
        member(viewer, 'Phil', role),
        for (var i = 0; i < others; i++)
          member(
            'other$i',
            'Ami $i',
            role == MemberRole.member && i == 0
                ? MemberRole.creator
                : MemberRole.member,
          ),
      ],
    );
  }

  static Member member(String id, String name, MemberRole role) => Member(
    id: id,
    displayName: name,
    role: role,
    since: DateTime.utc(2026, 12, 5),
  );

  Future<T> _answer<T>(String call, T Function() compute) async {
    calls.add(call);
    final failure = failures[call];
    if (failure != null) throw failure;
    final answer = compute();
    await holds[call]?.future;
    return answer;
  }

  @override
  Future<List<Room>> rooms(String memberId) =>
      _answer('rooms', () => [for (final entry in all.values) entry.room]);

  @override
  Future<Room> room(String roomId) => _answer('room', () => _find(roomId).room);

  @override
  Future<List<Member>> members(String roomId) =>
      _answer('members', () => _find(roomId).members);

  ({Room room, List<Member> members}) _find(String id) =>
      all[id] ?? (throw const DataFailure(FailureKind.notFound));

  @override
  Future<Room> createRoom({required String name, required String requestKey}) {
    created.add((name: name, key: requestKey));
    return _answer('createRoom', () => commit(name, requestKey));
  }

  Room commit(String name, String key) {
    final known = byKey[key];
    if (known != null) {
      return known.name == name
          ? known
          : throw const RoomRefused(RoomRefusal.alreadyCreated);
    }
    final id = 'room${all.length + 1}';
    addRoom(id, name);
    return byKey[key] = all[id]!.room;
  }

  @override
  Future<NewInvitation> create(String roomId) =>
      _answer('create', () => createLink(roomId));

  /// Also what a call that was given up does when it lands.
  NewInvitation createLink(String roomId) {
    asks.remove(roomId);
    final list = links.putIfAbsent(roomId, () => []);
    if (list.isNotEmpty) list[0] = _ended(list[0]);
    final link = Invitation(
      id: 'link${list.length + 1}',
      expiresAt: DateTime.utc(2026, 12, 29, 12),
      state: InvitationState.live,
    );
    list.insert(0, link);
    return NewInvitation(
      id: link.id,
      token: 'secret-token-of-${link.id}',
      expiresAt: link.expiresAt,
    );
  }

  @override
  Future<Invitation?> newest(String roomId) =>
      _answer('newest', () => links[roomId]?.firstOrNull);

  @override
  Future<Invitation> revoke(String invitationId) => _answer('revoke', () {
    for (final MapEntry(key: roomId, value: list) in links.entries) {
      final at = list.indexWhere((link) => link.id == invitationId);
      if (at < 0) continue;
      asks.remove(roomId);
      return list[at] = _ended(list[at]);
    }
    throw const DataFailure(FailureKind.notFound);
  });

  void ask(String roomId, List<String> names) => asks[roomId] = [
    for (final name in names) JoinRequest(id: 'ask-$name', displayName: name),
  ];

  @override
  Future<List<JoinRequest>> waiting(String roomId) =>
      _answer('waiting', () => [...?asks[roomId]]);

  @override
  Future<void> answer(JoinRequest request, {required bool accept}) {
    answers.add((id: request.id, accept: accept, name: request.displayName));
    return _answer('answer', () => take(request, accept: accept));
  }

  /// Also what an answer whose reply was lost does.
  void take(JoinRequest request, {required bool accept}) {
    for (final MapEntry(key: roomId, value: list) in asks.entries) {
      final at = list.indexWhere((ask) => ask.id == request.id);
      if (at < 0) continue;
      if (accept && list[at].displayName != request.displayName) {
        throw const JoinAnswerRefused(JoinRefusal.nameChanged);
      }
      list.removeAt(at);
      if (accept) {
        all[roomId]!.members.add(
          member(request.id, request.displayName, MemberRole.member),
        );
      }
      return;
    }
    throw const JoinAnswerRefused(JoinRefusal.closed);
  }

  static Invitation _ended(Invitation link) => link.live
      ? Invitation(
          id: link.id,
          expiresAt: link.expiresAt,
          state: InvitationState.revoked,
        )
      : link;
}
