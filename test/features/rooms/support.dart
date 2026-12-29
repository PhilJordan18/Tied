import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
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

  /// What a token opens for the viewer. Any other one opens nothing.
  final Map<String, InvitationPreview> invites = {};

  /// The requests of the viewer that wait.
  final List<MyJoinRequest> sent = [];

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
    DateTime? archivedAt,
  }) {
    all[id] = (
      room: Room(id: id, name: name, archivedAt: archivedAt),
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

  /// Someone archives the room, whoever is reading it.
  void archive(String id, DateTime at) {
    final (:room, :members) = all[id]!;
    all[id] = (
      room: Room(id: id, name: room.name, archivedAt: at),
      members: members,
    );
  }

  static int _admissions = 0;

  /// A new admission each time.
  static Member member(String id, String name, MemberRole role) => Member(
    id: id,
    membershipId: 'in-${_admissions++}-$id',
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
  Future<List<Room>> rooms(String memberId) => _answer(
    'rooms',
    () => [
      for (final MapEntry(key: id, value: entry) in all.entries)
        if (!_left.contains(id)) entry.room,
    ],
  );

  @override
  Future<Room> room(String roomId) => _answer('room', () => _find(roomId).room);

  @override
  Future<List<Member>> members(String roomId) =>
      _answer('members', () => [..._find(roomId).members]);

  /// The rooms the viewer left: closed to them, as the SQL does.
  final Set<String> _left = {};

  /// Every departure that was sent: the admission, then the successor.
  final List<(String, String?)> departures = [];

  /// The admissions that cannot take a room over.
  final Set<String> blocked = {};

  @override
  Future<void> leave(String roomId, String membershipId) {
    departures.add((membershipId, null));
    return _answer('leave', () => depart(roomId, membershipId));
  }

  @override
  Future<void> handOver(String roomId, String membershipId, String successor) {
    departures.add((membershipId, successor));
    return _answer('handOver', () => depart(roomId, membershipId, successor));
  }

  @override
  Future<void> close(String roomId, String membershipId) {
    departures.add((membershipId, null));
    return _answer('close', () {
      final members = _find(roomId).members;
      if (members.length > 1) {
        throw const LeaveRefused(LeaveRefusal.membersRemain);
      }
      members.clear();
      _left.add(roomId);
    });
  }

  /// Also what a departure whose reply was lost does.
  void depart(String roomId, String membershipId, [String? successor]) {
    final members = all[roomId]!.members;
    final at = members.indexWhere((one) => one.membershipId == membershipId);
    if (at < 0) return;
    if (successor == null) {
      // Anyone leaves an archive (#61).
      if (members[at].role == MemberRole.creator &&
          !all[roomId]!.room.archived) {
        throw const LeaveRefused(LeaveRefusal.creatorCannotLeave);
      }
    } else {
      final next = members.indexWhere((one) => one.membershipId == successor);
      if (next < 0 || blocked.contains(successor)) {
        throw const LeaveRefused(LeaveRefusal.memberUnavailable);
      }
      promote(roomId, members[next].id);
      asks.remove(roomId);
      final list = links[roomId];
      if (list != null && list.isNotEmpty) list[0] = _ended(list[0]);
    }
    members.removeAt(at);
    _left.add(roomId);
  }

  /// [id] runs the room, with the same admission.
  void promote(String roomId, String id) {
    final members = all[roomId]!.members;
    for (final (i, one) in members.indexed) {
      members[i] = Member(
        id: one.id,
        membershipId: one.membershipId,
        displayName: one.displayName,
        role: one.id == id ? MemberRole.creator : MemberRole.member,
        since: one.since,
      );
    }
  }

  /// Every admission that was asked to end.
  final List<String> removals = [];

  @override
  Future<void> remove(String roomId, String membershipId) {
    removals.add(membershipId);
    return _answer('remove', () => takeOut(roomId, membershipId));
  }

  /// Also what a removal whose reply was lost does.
  void takeOut(String roomId, String membershipId) {
    final members = _find(roomId).members;
    final before = members.length;
    members.removeWhere((one) => one.membershipId == membershipId);
    if (members.length == before) return;
    asks.remove(roomId);
    final list = links[roomId];
    if (list != null && list.isNotEmpty) list[0] = _ended(list[0]);
  }

  ({Room room, List<Member> members}) _find(String id) => _left.contains(id)
      ? throw const DataFailure(
          FailureKind.notFound,
          PostgrestException(code: '42501', message: 'room_unavailable'),
        )
      : all[id] ?? (throw const DataFailure(FailureKind.notFound));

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

  void asked(String roomId, List<String> names) => asks[roomId] = [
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

  void invite(String token, {String room = 'Ciné', String by = 'Lina'}) =>
      invites[token] = InvitationPreview(
        roomName: room,
        inviterName: by,
        standing: InvitationStanding.none,
      );

  /// The creator lets the viewer in, by [token].
  void letIn(String token, {String roomId = 'cine'}) {
    final InvitationPreview(:roomName, :inviterName) = invites[token]!;
    sent.clear();
    addRoom(roomId, roomName, role: MemberRole.member, others: 1);
    invites[token] = InvitationPreview(
      roomName: roomName,
      inviterName: inviterName,
      standing: InvitationStanding.member,
      roomId: roomId,
    );
  }

  @override
  Future<InvitationPreview> preview(String token) => _answer(
    'preview',
    () => invites[token] ?? (throw const InvitationUnavailable()),
  );

  @override
  Future<String?> ask(String token) => _answer('ask', () => askFor(token));

  /// Also what a request whose reply was lost does.
  String? askFor(String token) {
    final invite = invites[token] ?? (throw const InvitationUnavailable());
    if (invite.roomId != null) return invite.roomId;
    if (invite.standing == InvitationStanding.none) {
      sent.add(MyJoinRequest(id: 'req1', roomName: invite.roomName));
    }
    invites[token] = InvitationPreview(
      roomName: invite.roomName,
      inviterName: invite.inviterName,
      standing: InvitationStanding.waiting,
    );
    return null;
  }

  @override
  Future<List<MyJoinRequest>> mine() => _answer('mine', () => [...sent]);

  static Invitation _ended(Invitation link) => link.live
      ? Invitation(
          id: link.id,
          expiresAt: link.expiresAt,
          state: InvitationState.revoked,
        )
      : link;
}
