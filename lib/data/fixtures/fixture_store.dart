import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals, mergeSort, setEquals;
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../archive_repository.dart';
import '../catalog_repository.dart';
import '../corrections_repository.dart';
import '../data_errors.dart';
import '../deletions_repository.dart';
import '../invitations_repository.dart';
import '../join_requests_repository.dart';
import '../library_repository.dart';
import '../my_list_repository.dart';
import '../notifications_repository.dart';
import '../playlist_repository.dart';
import '../resumes_repository.dart';
import '../rooms_repository.dart';
import '../sessions_repository.dart';
import '../solo_repository.dart';
import 'fixture_controls.dart';
import 'fixture_data.dart';
import 'progress_rules.dart' as rules;

/// The id of an episode of the fixtures: its work and its ordinal.
String fixtureEpisodeId(String workId, int ordinal) => '$workId#$ordinal';

/// The id of the one cycle a fixture room has of a title. It goes in an
/// address (#24): only letters, digits, `-` and `_`.
String fixtureCycleId(String roomId, String workId) =>
    'fx-cycle-${roomId}__$workId';

/// The in-memory state shared by the five fixture repositories, so that a
/// confirmed session is seen at once by the library and the catch-ups.
///
/// One object in memory cannot fail halfway, has one caller and checks no
/// permission: it proves nothing about atomicity, concurrency or access
/// rights (#46, #72, #73).
class FixtureStore {
  FixtureStore({
    this.controls = const FixtureControls(),
    this.viewerName,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final FixtureControls controls;
  final DateTime Function() _clock;

  /// The display name of the sample viewer; null until they choose one.
  String? viewerName;

  final List<FixtureRoom> rooms = [...Fx.rooms];
  final Map<String, Room> _roomsByKey = {};
  final List<({String roomId, Invitation invitation})> _invitations = [];
  final List<({String id, String roomId, String memberId})> _joinRequests = [];

  /// The requests to archive a room (#60), oldest first.
  final List<
    ({
      String id,
      String roomId,
      String by,
      String key,
      ArchiveState state,
      String? answeredBy,
    })
  >
  _archiveRequests = [];

  /// How many times someone left a room, by room and person.
  final Map<String, int> _departures = {};

  /// The archives that nobody runs any more (#61).
  final Set<String> _leftByCreator = {};
  final List<FixtureProposal> playlist = [...Fx.playlist];
  int _proposals = Fx.playlist.length;

  /// The entry in progress, by room, and how many sessions its title had then.
  final Map<String, ({String entry, int sessions})> _current = {};

  /// #44: the last freeze of each room. It is in force while one of its
  /// entries waits.
  final Map<String, ({String id, Set<String> entries, String by, DateTime at})>
  _freezes = {};
  final Map<String, ({String by, DateTime at})> _unfrozen = {};
  final Set<String> _endedFreezes = {};
  var _freezeCount = 0;
  final List<WatchSession> sessions = [...Fx.sessions];
  final List<Viewing> viewings = [...Fx.viewings];
  final Map<String, ListStatus> myList = {...Fx.myList};

  /// The titles the viewer pinned (#25).
  final Set<String> pins = {
    for (final reminder in Fx.rewatchReminders)
      if (reminder.memberId == Fx.phil) reminder.titleId,
  };

  /// The sample viewer's notifications (#62), newest first.
  late final List<RoomNotification> notifications = [
    (
      id: 'fx-notification-lead',
      kind: NotificationKind.becameCreator,
      roomName: 'Nous deux',
      roomId: Fx.nousDeux,
      at: _clock(),
      read: false,
    ),
    (
      id: 'fx-notification-out',
      kind: NotificationKind.removedFromRoom,
      roomName: 'Ciné-club',
      roomId: null,
      at: _clock().subtract(const Duration(days: 1)),
      read: false,
    ),
    (
      id: 'fx-notification-old',
      kind: NotificationKind.removedFromRoom,
      roomName: 'Ciné du dimanche',
      roomId: null,
      at: _clock().subtract(const Duration(days: 16)),
      read: true,
    ),
  ];

  final Map<String, WatchSession> _sessionsByKey = {};
  final Map<String, String> _soloViewingsByKey = {};
  // As on the server, a key holds its episodes and its cycle: either changed is
  // refused.
  final Map<String, ({Set<String> asked, String? cycle, SoloRecording answer})>
  _aloneByKey = {};

  /// When the last new episode was recorded alone, by title.
  final Map<String, DateTime> _aloneAt = {};

  /// Every repository answer goes through here: the delay and the failure of
  /// [controls] apply to all of them alike, and only a [DataFailure] gets out.
  Future<T> answer<T>(T Function() compute) async {
    if (controls.delay > Duration.zero) {
      await Future<void>.delayed(controls.delay);
    }
    try {
      final failure = controls.failure;
      if (failure != null) throw failure;
      return compute();
    } on Object catch (error, stackTrace) {
      Error.throwWithStackTrace(failureFrom(error), stackTrace);
    }
  }

  void markRead(Set<String> ids) {
    for (final (i, one) in notifications.indexed) {
      if (ids.contains(one.id)) {
        notifications[i] = (
          id: one.id,
          kind: one.kind,
          roomName: one.roomName,
          roomId: one.roomId,
          at: one.at,
          read: true,
        );
      }
    }
  }

  List<Member> members(String roomId) {
    final room = _entry(roomId);
    return [
      for (final id in room.memberIds)
        Member(
          id: id,
          membershipId: _membershipId(roomId, id),
          displayName: nameOf(id),
          role: id == room.memberIds.first && !_leftByCreator.contains(roomId)
              ? MemberRole.creator
              : MemberRole.member,
          since: room.since,
        ),
    ];
  }

  String _membershipId(String roomId, String memberId) =>
      'fx-membership-$roomId-$memberId-'
      '${_departures['$roomId $memberId'] ?? 0}';

  /// Whose admission this is, or null once it has ended.
  String? _admitted(String roomId, String membershipId) =>
      _entry(roomId).memberIds
          .where((id) => _membershipId(roomId, id) == membershipId)
          .firstOrNull;

  void _endLink(String roomId) {
    final link = newestInvitation(roomId);
    if (link != null) revokeInvitation(link.id);
    _joinRequests.removeWhere((request) => request.roomId == roomId);
  }

  /// [memberIds] are those who stay, whoever runs the room first. A new list:
  /// the sample one is shared.
  void _depart(String roomId, String gone, Iterable<String> memberIds) {
    final entry = _entry(roomId);
    rooms[rooms.indexOf(entry)] = (
      room: entry.room,
      memberIds: [...memberIds.where((id) => id != gone)],
      since: entry.since,
    );
    _departures.update('$roomId $gone', (n) => n + 1, ifAbsent: () => 1);
    final waiting = _archiveRequests
        .where((r) => r.roomId == roomId && r.state == ArchiveState.waiting)
        .firstOrNull;
    if (waiting != null &&
        (waiting.by == gone || _entry(roomId).memberIds.length < 2)) {
      _endArchiveRequest(waiting.id, ArchiveState.cancelled);
    }
  }

  /// As the sample viewer reads it.
  ArchiveRequest? archiveRequest(String roomId) {
    room(roomId);
    final last = _archiveRequests.where((r) => r.roomId == roomId).lastOrNull;
    if (last == null) return null;
    final agreed = last.state == ArchiveState.agreed ? last.answeredBy : null;
    return (
      id: last.id,
      state: last.state,
      askedBy: nameOf(last.by),
      mine: last.by == Fx.phil,
      agreedBy: agreed == null ? null : nameOf(agreed),
      agreedByMe: agreed == Fx.phil,
    );
  }

  /// By whoever [membershipId] is: a test can ask as someone else.
  void askToArchive(String roomId, String membershipId, String key) {
    final by = _admitted(roomId, membershipId);
    if (by == null || by != memberIds(roomId).first) {
      throw DataNotFoundError('room', roomId);
    }
    if (_archiveRequests.any((r) => r.by == by && r.key == key)) return;
    if (room(roomId).archived) {
      throw const ArchiveRefused(ArchiveRefusal.archived);
    }
    if (archiveRequest(roomId)?.state == ArchiveState.waiting) {
      throw const ArchiveRefused(ArchiveRefusal.alreadyAsked);
    }
    if (memberIds(roomId).length < 2) {
      throw const ArchiveRefused(ArchiveRefusal.nobodyToAnswer);
    }
    _archiveRequests.add((
      id: 'fx-archive-${_archiveRequests.length + 1}',
      roomId: roomId,
      by: by,
      key: key,
      state: ArchiveState.waiting,
      answeredBy: null,
    ));
  }

  void answerArchive(
    String requestId, {
    required bool accept,
    String by = Fx.phil,
  }) {
    final request = _archiveRequests.firstWhere(
      (r) => r.id == requestId && r.by != by,
      orElse: () => throw DataNotFoundError('archive request', requestId),
    );
    final outcome = accept ? ArchiveState.agreed : ArchiveState.refused;
    if (request.state != ArchiveState.waiting) {
      if (request.state == outcome && request.answeredBy == by) return;
      throw const ArchiveRefused(ArchiveRefusal.requestOver);
    }
    if (accept) _archive(request.roomId);
    _endArchiveRequest(requestId, outcome, by);
  }

  void cancelArchive(String requestId) {
    final request = _archiveRequests.firstWhere(
      (r) => r.id == requestId && r.by == Fx.phil,
      orElse: () => throw DataNotFoundError('archive request', requestId),
    );
    if (request.state == ArchiveState.waiting) {
      _endArchiveRequest(requestId, ArchiveState.cancelled);
    } else if (request.state != ArchiveState.cancelled) {
      throw const ArchiveRefused(ArchiveRefusal.requestOver);
    }
  }

  void archiveAlone(String roomId, String membershipId) {
    final ids = memberIds(roomId);
    if (_admitted(roomId, membershipId) != ids.first) {
      throw DataNotFoundError('room', roomId);
    }
    if (room(roomId).archived) return;
    if (ids.length > 1) {
      throw const ArchiveRefused(ArchiveRefusal.membersRemain);
    }
    _archive(roomId);
  }

  void _archive(String roomId) {
    final entry = _entry(roomId);
    rooms[rooms.indexOf(entry)] = (
      room: Room(id: roomId, name: entry.room.name, archivedAt: _clock()),
      memberIds: entry.memberIds,
      since: entry.since,
    );
    _endLink(roomId);
  }

  void _endArchiveRequest(String id, ArchiveState state, [String? by]) {
    final i = _archiveRequests.indexWhere((r) => r.id == id);
    final (id: _, :roomId, by: asker, :key, state: _, answeredBy: _) =
        _archiveRequests[i];
    _archiveRequests[i] = (
      id: id,
      roomId: roomId,
      by: asker,
      key: key,
      state: state,
      answeredBy: by,
    );
  }

  void removeMember(String roomId, String membershipId) {
    final ids = _entry(roomId).memberIds;
    final gone = _admitted(roomId, membershipId);
    if (gone == null) return;
    if (gone == ids.first) {
      throw const InvalidDataRequestError('The creator cannot be removed.');
    }
    _endLink(roomId);
    _depart(roomId, gone, ids);
  }

  void leaveRoom(String roomId, String membershipId) {
    final ids = _entry(roomId).memberIds;
    final gone = _admitted(roomId, membershipId);
    if (gone == null) return;
    if (gone == ids.first) {
      if (!room(roomId).archived) {
        throw const LeaveRefused(LeaveRefusal.creatorCannotLeave);
      }
      _leftByCreator.add(roomId);
    }
    _depart(roomId, gone, ids);
  }

  /// Nobody is in it afterwards, so nobody reads it.
  void closeRoom(String roomId, String membershipId) {
    final ids = _entry(roomId).memberIds;
    final gone = _admitted(roomId, membershipId);
    if (gone == null) return;
    if (gone != ids.first) throw DataNotFoundError('room', roomId);
    if (room(roomId).archived) {
      throw const LeaveRefused(LeaveRefusal.archived);
    }
    if (ids.length > 1) throw const LeaveRefused(LeaveRefusal.membersRemain);
    _endLink(roomId);
    _depart(roomId, gone, ids);
  }

  void handOverRoom(String roomId, String membershipId, String successorId) {
    final ids = _entry(roomId).memberIds;
    final gone = _admitted(roomId, membershipId);
    if (gone == null) return;
    if (gone != ids.first) throw DataNotFoundError('room', roomId);
    if (room(roomId).archived) {
      throw const LeaveRefused(LeaveRefusal.archived);
    }
    final heir = _admitted(roomId, successorId);
    if (heir == null || heir == gone) {
      throw const LeaveRefused(LeaveRefusal.memberUnavailable);
    }
    _endLink(roomId);
    _depart(roomId, gone, {heir, ...ids});
  }

  CatalogTitle title(String id) => Fx.titles.firstWhere(
    (title) => title.id == id,
    orElse: () => throw DataNotFoundError('title', id),
  );

  FixtureRoom _entry(String id) => rooms.firstWhere(
    (entry) => entry.room.id == id,
    orElse: () => throw DataNotFoundError('room', id),
  );

  Room room(String id) => _entry(id).room;

  List<String> memberIds(String roomId) => _entry(roomId).memberIds;

  /// The sample viewer creates the room, whoever a test signed in.
  Room createRoom({required String name, required String requestKey}) {
    final created = _roomsByKey[requestKey];
    if (created != null) {
      return created.name == name
          ? created
          : throw const RoomRefused(RoomRefusal.alreadyCreated);
    }
    if (viewerName == null) {
      throw const RoomRefused(RoomRefusal.displayNameRequired);
    }
    final room = Room(id: 'fx-room-${rooms.length + 1}', name: name);
    rooms.add((room: room, memberIds: [Fx.phil], since: _clock()));
    return _roomsByKey[requestKey] = room;
  }

  /// The sample viewer's own view, as [createRoom] does.
  List<PlaylistEntry> playlistOf(String roomId) {
    final creator = memberIds(roomId).first == Fx.phil;
    return [
      for (final (:id, roomId: room, :titleId, :by) in playlist)
        if (room == roomId && id != _current[roomId]?.entry)
          PlaylistEntry(
            id: id,
            workId: titleId,
            proposerName: nameOf(by),
            mine: by == Fx.phil,
            canWithdraw:
                (creator || by == Fx.phil) && sessionsOf(room, titleId).isEmpty,
            // Frozen: as a withdrawal, the proposer or the creator (#65).
            canStop:
                sessionsOf(room, titleId).isNotEmpty &&
                (creator ||
                    by == Fx.phil ||
                    !(_freezes[room]?.entries.contains(id) ?? false)),
            state: _stateOf(room, titleId),
          ),
    ];
  }

  /// The frozen entries that wait, in their order: the top of the list.
  List<String> frozenOf(String roomId) {
    final freeze = _freezes[roomId];
    return [
      for (final entry in playlistOf(roomId))
        if (freeze?.entries.contains(entry.id) ?? false) entry.id,
    ];
  }

  FreezeState freezeOf(String roomId) {
    final frozen = frozenOf(roomId);
    final freeze = _freezes[roomId];
    final unfrozen = _unfrozen[roomId];
    return FreezeState(
      frozen: frozen.isEmpty || freeze == null
          ? null
          : PlaylistFreeze(
              id: freeze.id,
              entries: frozen,
              byName: nameOf(freeze.by),
              at: freeze.at,
            ),
      unfrozen: unfrozen == null
          ? null
          : (byName: nameOf(unfrozen.by), at: unfrozen.at),
    );
  }

  /// As `freeze_playlist` (#44): the room, a freeze in force (done), the form
  /// of [base], then the order.
  void freeze(String roomId, List<String> base) {
    final now = [for (final entry in playlistOf(roomId)) entry.id];
    if (frozenOf(roomId).isNotEmpty) return;
    if (base.isEmpty || base.toSet().length != base.length) {
      throw const PlaylistRefused(PlaylistRefusal.unavailable);
    }
    if (!listEquals(now, base)) {
      throw const PlaylistRefused(PlaylistRefusal.changed);
    }
    _freezes[roomId] = (
      id: 'fx-freeze-${++_freezeCount}',
      entries: base.toSet(),
      by: Fx.phil,
      at: _clock(),
    );
    _unfrozen.remove(roomId);
  }

  /// As `unfreeze_playlist` (#44): that freeze in force is ended; over, done;
  /// any other, [PlaylistRefusal.changed].
  void unfreeze(String roomId, String freezeId) {
    playlistOf(roomId);
    final freeze = _freezes[roomId];
    final inForce = frozenOf(roomId).isNotEmpty;
    if (freeze?.id == freezeId && inForce) {
      _endedFreezes.add('$roomId/$freezeId');
      _freezes.remove(roomId);
      _unfrozen[roomId] = (by: Fx.phil, at: _clock());
      return;
    }
    if (_endedFreezes.contains('$roomId/$freezeId') || freeze?.id == freezeId) {
      return;
    }
    throw const PlaylistRefused(PlaylistRefusal.changed);
  }

  /// As `list_playlist_groups` (#42): 1 for the first proposer met, and so on.
  Map<String, int> groupsOf(String roomId) {
    final numbers = <String, int>{};
    return {
      for (final (:id, roomId: room, titleId: _, :by) in playlist)
        if (room == roomId && id != _current[roomId]?.entry)
          id: numbers.putIfAbsent(by, () => numbers.length + 1),
    };
  }

  /// As `reorder_playlist` (#42): the room first, then the order, then
  /// already done, then the base.
  void reorder(String roomId, List<String> base, List<String> order) {
    final now = [for (final entry in playlistOf(roomId)) entry.id];
    if (order.length != base.length ||
        order.toSet().length != order.length ||
        !setEquals(order.toSet(), base.toSet())) {
      throw const PlaylistRefused(PlaylistRefusal.unavailable);
    }
    if (listEquals(now, order)) return;
    if (!listEquals(now, base)) {
      throw const PlaylistRefused(PlaylistRefusal.changed);
    }
    // The frozen titles stay first, in their order (#44).
    final frozen = frozenOf(roomId);
    if (!listEquals(order.take(frozen.length).toList(), frozen)) {
      throw const PlaylistRefused(PlaylistRefusal.changed);
    }
    // The room's waiting titles take the same places in the whole list.
    final places = [
      for (var i = 0; i < playlist.length; i++)
        if (now.contains(playlist[i].id)) i,
    ];
    final moved = [
      for (final id in order) playlist.firstWhere((e) => e.id == id),
    ];
    for (var i = 0; i < places.length; i++) {
      playlist[places[i]] = moved[i];
    }
  }

  void move(String roomId, String entryId, String? afterId) {
    final ids = [for (final entry in playlistOf(roomId)) entry.id];
    if (!ids.contains(entryId)) {
      throw const PlaylistRefused(PlaylistRefusal.unavailable);
    }
    if (afterId != null && !ids.contains(afterId)) {
      throw const PlaylistRefused(PlaylistRefusal.changed);
    }
    // Nothing frozen moves, and nothing goes above the end of the sequence.
    final frozen = frozenOf(roomId);
    if (frozen.contains(entryId) ||
        frozen.isNotEmpty &&
            (afterId == null ||
                frozen.contains(afterId) && afterId != frozen.last)) {
      throw const PlaylistRefused(PlaylistRefusal.changed);
    }
    if (afterId == entryId) return;
    final moved = playlist.firstWhere((e) => e.id == entryId);
    playlist.remove(moved);
    playlist.insert(
      afterId == null
          ? playlist.indexWhere((e) => e.roomId == roomId).clamp(0, 1 << 30)
          : playlist.indexWhere((e) => e.id == afterId) + 1,
      moved,
    );
  }

  int? _resumeOf(String roomId, String titleId) => rules.resumeEpisode(
    sessions: sessionsOf(roomId, titleId),
    episodeCount: title(titleId).episodeCount,
  );

  /// Where the room resumes [titleId], and where it is with it.
  int? resumeOf(String roomId, String titleId) => _resumeOf(roomId, titleId);
  TitleState stateOf(String roomId, String titleId) =>
      _stateOf(roomId, titleId);

  TitleState _stateOf(String roomId, String titleId) =>
      _resumeOf(roomId, titleId) == null
      ? TitleState.finished
      : TitleState.toWatch;

  CurrentTitle? currentOf(String roomId) {
    room(roomId);
    final id = _current[roomId]?.entry;
    if (id == null) return null;
    final titleId = playlist.firstWhere((e) => e.id == id).titleId;
    return CurrentTitle(
      id: id,
      workId: titleId,
      state: _stateOf(roomId, titleId),
      resume: _resumeOf(roomId, titleId),
      cycleId: sessionsOf(roomId, titleId).isEmpty
          ? null
          : fixtureCycleId(roomId, titleId),
    );
  }

  void start(String roomId, String entryId) {
    final current = currentOf(roomId);
    if (current?.id == entryId) return;
    final entry = playlistOf(roomId).where((e) => e.id == entryId).firstOrNull;
    if (entry == null ||
        entry.state == TitleState.finished ||
        current?.state == TitleState.toWatch) {
      throw const PlaylistRefused(PlaylistRefusal.unavailable);
    }
    playlist.removeWhere((e) => e.id == current?.id);
    _current[roomId] = (
      entry: entryId,
      sessions: sessionsOf(roomId, entry.workId).length,
    );
  }

  bool stop(String roomId, String entryId, {required bool inProgress}) {
    final current = _current[roomId];
    final at = playlist.indexWhere(
      (e) => e.id == entryId && e.roomId == roomId,
    );
    if (at < 0 || (current?.entry == entryId) != inProgress) return false;
    if (!inProgress &&
        !(playlistOf(roomId)
                .where((e) => e.id == entryId)
                .firstOrNull
                ?.canStop ??
            true)) {
      // As `proposal_not_yours` (#44).
      throw const PlaylistRefused(PlaylistRefusal.notWithdrawable);
    }
    final inForce = frozenOf(roomId).isNotEmpty;
    final entry = playlist.removeAt(at);
    final watched = sessionsOf(roomId, entry.titleId).length;
    if (!inProgress) {
      if (watched > 0) return true;
      playlist.insert(at, entry);
      throw const PlaylistRefused(PlaylistRefusal.unavailable);
    }
    _current.remove(roomId);
    // Nothing watched since it started: it goes back to the front.
    if (watched == current!.sessions &&
        _stateOf(roomId, entry.titleId) != TitleState.finished) {
      playlist.insert(0, entry);
      // In force, it joins the sequence; ended, it comes back not frozen (#44).
      final entries = _freezes[roomId]?.entries;
      inForce ? entries?.add(entry.id) : entries?.remove(entry.id);
    }
    return true;
  }

  String nameOf(String memberId) =>
      (memberId == Fx.phil ? viewerName : null) ?? Fx.names[memberId]!;

  void propose(String roomId, String workId) {
    room(roomId);
    title(workId);
    final known = playlist
        .where((e) => e.roomId == roomId && e.titleId == workId)
        .firstOrNull;
    if (known != null) {
      if (known.by == Fx.phil) return;
      throw const PlaylistRefused(PlaylistRefusal.alreadyProposed);
    }
    if (viewerName == null) {
      throw const PlaylistRefused(PlaylistRefusal.displayNameRequired);
    }
    playlist.add((
      id: 'fx-entry-${++_proposals}',
      roomId: roomId,
      titleId: workId,
      by: Fx.phil,
    ));
  }

  void withdraw(String roomId, String entryId) {
    final entry = playlistOf(roomId).where((e) => e.id == entryId).firstOrNull;
    if (entry == null) return;
    if (!entry.canWithdraw) {
      throw const PlaylistRefused(PlaylistRefusal.notWithdrawable);
    }
    playlist.removeWhere((e) => e.id == entryId);
  }

  NewInvitation createInvitation(String roomId) {
    room(roomId);
    final last = newestInvitation(roomId);
    if (last != null) revokeInvitation(last.id);
    _joinRequests.removeWhere((request) => request.roomId == roomId);
    final number = _invitations.length + 1;
    final invitation = Invitation(
      id: 'fx-invitation-$number',
      expiresAt: _clock().add(const Duration(days: 7)),
      state: InvitationState.live,
    );
    _invitations.add((roomId: roomId, invitation: invitation));
    // Nobody else uses the sample data: these two ask at once.
    for (final id in const [Fx.noah, Fx.sami]) {
      if (memberIds(roomId).contains(id)) continue;
      _joinRequests.add((
        id: 'fx-request-$number-$id',
        roomId: roomId,
        memberId: id,
      ));
    }
    return NewInvitation(
      id: invitation.id,
      token: 'fx-token-$number',
      expiresAt: invitation.expiresAt,
    );
  }

  Invitation? newestInvitation(String roomId) => _invitations
      .where((entry) => entry.roomId == roomId)
      .lastOrNull
      ?.invitation;

  Invitation revokeInvitation(String id) {
    final at = _invitations.indexWhere((entry) => entry.invitation.id == id);
    if (at < 0) throw DataNotFoundError('invitation', id);
    final (:roomId, :invitation) = _invitations[at];
    if (!invitation.live) return invitation;
    _joinRequests.removeWhere((request) => request.roomId == roomId);
    final ended = Invitation(
      id: id,
      expiresAt: invitation.expiresAt,
      state: InvitationState.revoked,
    );
    _invitations[at] = (roomId: roomId, invitation: ended);
    return ended;
  }

  /// A link that Lina sent. The viewer is in the rooms of every other one.
  static const String linasToken = 'fx-lina';
  static final FixtureRoom _linasRoom = (
    room: const Room(id: 'fx-room-dimanche', name: 'Ciné du dimanche'),
    memberIds: const [Fx.lina, Fx.sami],
    since: DateTime.utc(2026, 12, 4),
  );
  bool _asksLina = false;

  /// Nobody else uses the sample data: Lina accepts by the time the viewer
  /// reads the invitation again.
  InvitationPreview previewInvitation(String token) {
    if (token == linasToken && _asksLina) {
      _asksLina = false;
      rooms.add((
        room: _linasRoom.room,
        memberIds: [..._linasRoom.memberIds, Fx.phil],
        since: _clock(),
      ));
    }
    final room = _invited(token);
    final inside = rooms.contains(room);
    return InvitationPreview(
      roomName: room.room.name,
      inviterName: Fx.names[room.memberIds.first]!,
      standing: inside ? InvitationStanding.member : InvitationStanding.none,
      roomId: inside ? room.room.id : null,
    );
  }

  String? askToJoin(String token) {
    final room = _invited(token);
    if (rooms.contains(room)) return room.room.id;
    if (viewerName == null) throw const JoinNameRequired();
    _asksLina = true;
    return null;
  }

  List<MyJoinRequest> myJoinRequests() => [
    if (_asksLina)
      MyJoinRequest(id: 'fx-request-lina', roomName: _linasRoom.room.name),
  ];

  /// The room that [token] opens: one of [rooms] once the viewer is in it.
  FixtureRoom _invited(String token) {
    final id = token == linasToken
        ? _linasRoom.room.id
        : _invitations
              .where(
                (entry) =>
                    entry.invitation.live &&
                    entry.invitation.id ==
                        token.replaceFirst('token', 'invitation'),
              )
              .firstOrNull
              ?.roomId;
    if (id == null) throw const InvitationUnavailable();
    return rooms.where((entry) => entry.room.id == id).firstOrNull ??
        _linasRoom;
  }

  List<JoinRequest> joinRequests(String roomId) {
    room(roomId);
    return [
      for (final request in _joinRequests)
        if (request.roomId == roomId)
          JoinRequest(id: request.id, displayName: Fx.names[request.memberId]!),
    ];
  }

  void answerJoin(String id, {required bool accept}) {
    final at = _joinRequests.indexWhere((request) => request.id == id);
    if (at < 0) throw const JoinAnswerRefused(JoinRefusal.closed);
    final (id: _, :roomId, :memberId) = _joinRequests.removeAt(at);
    if (!accept) return;
    final entry = _entry(roomId);
    // A new list: the sample one is shared.
    rooms[rooms.indexOf(entry)] = (
      room: entry.room,
      memberIds: [...entry.memberIds, memberId],
      since: entry.since,
    );
  }

  Iterable<WatchSession> sessionsOf(String roomId, String titleId) =>
      sessions.where(
        (session) => session.roomId == roomId && session.titleId == titleId,
      );

  /// The member's viewing of [titleId] in [roomId], or null.
  Viewing? roomViewing(String memberId, String roomId, String titleId) {
    for (final viewing in viewings) {
      final context = viewing.context;
      if (viewing.memberId == memberId &&
          viewing.titleId == titleId &&
          context is RoomContext &&
          context.roomId == roomId) {
        return viewing;
      }
    }
    return null;
  }

  /// The session recorded under [idempotencyKey], and whether it was there
  /// already. The same key with another selection is refused, as on the
  /// server (#46).
  ({WatchSession session, bool replay}) confirmSession({
    required String roomId,
    required String titleId,
    required Set<int> episodes,
    required Set<String> attendeeIds,
    required String idempotencyKey,
  }) {
    final recorded = _sessionsByKey[idempotencyKey];
    if (recorded != null) {
      final same =
          recorded.titleId == titleId &&
          recorded.episodes.length == episodes.length &&
          recorded.episodes.containsAll(episodes) &&
          recorded.attendeeIds.length == attendeeIds.length &&
          recorded.attendeeIds.containsAll(attendeeIds);
      if (!same) {
        throw SessionRefused(
          SessionRefusal.alreadySaved,
          savedSessionId: recorded.id,
        );
      }
      if (deletedSessions.containsKey(recorded.id)) {
        throw const SessionRefused(SessionRefusal.deleted);
      }
      return (session: recorded, replay: true);
    }
    final members = memberIds(roomId);
    _checkEpisodes(titleId, episodes);
    if (attendeeIds.isEmpty) {
      throw const InvalidDataRequestError('A session needs an attendee.');
    }
    final strangers = attendeeIds.where((id) => !members.contains(id));
    if (strangers.isNotEmpty) {
      throw const SessionRefused(SessionRefusal.attendeeLeft);
    }
    final session = WatchSession(
      id: 'fx-session-${sessions.length + 1}',
      roomId: roomId,
      titleId: titleId,
      episodes: Set.unmodifiable(episodes),
      attendeeIds: Set.unmodifiable(attendeeIds),
      confirmedAt: _clock(),
    );
    sessions.add(session);
    for (final attendee in attendeeIds) {
      _addToRoomViewing(attendee, roomId, titleId, episodes, solo: false);
    }
    _sessionsByKey[idempotencyKey] = session;
    return (session: session, replay: false);
  }

  bool hasSessionKey(String key) => _sessionsByKey.containsKey(key);

  final Map<String, int> _revisions = {};

  /// The corrections of each session, latest first (#51).
  final Map<String, List<SessionCorrection>> corrections = {};
  // By session, like the server's unique (session, key).
  final Map<
    (String, String),
    ({int revision, Set<int> episodes, Set<String> admissions})
  >
  _correctionKeys = {};

  int revisionOf(String sessionId) => _revisions[sessionId] ?? 1;

  /// Replaces the episodes and the people of [sessionId] (#51), and recomputes
  /// the viewings of everyone concerned. [admissions] are of members still in
  /// the room; those who left stay by themselves. A replayed [key] returns the
  /// session as it is now. Checks in the server's order: key, right, archive,
  /// revision, then the lists.
  ({WatchSession session, bool replay}) correctSession({
    required String sessionId,
    required Set<int> episodes,
    required Set<String> admissions,
    required int expectedRevision,
    required String key,
    required String by,
  }) {
    if (deletedSessions.containsKey(sessionId)) {
      throw const CorrectionRefused(CorrectionRefusal.deleted);
    }
    final index = sessions.indexWhere((s) => s.id == sessionId);
    if (index < 0) throw DataNotFoundError('session', sessionId);
    final current = sessions[index];
    final recorded = _correctionKeys[(sessionId, key)];
    if (recorded != null) {
      final same =
          recorded.revision == expectedRevision &&
          setEquals(recorded.episodes, episodes) &&
          setEquals(recorded.admissions, admissions);
      if (!same) throw const CorrectionRefused(CorrectionRefusal.keyConflict);
      return (session: current, replay: true);
    }
    // The right: attended, or created the room; anyone else is not told more.
    final creator = this
        .members(current.roomId)
        .where((m) => m.role == MemberRole.creator)
        .firstOrNull;
    if (!current.attendeeIds.contains(by) && creator?.id != by) {
      throw DataNotFoundError('session', sessionId);
    }
    final room = this.room(current.roomId);
    if (room.archived) {
      throw const CorrectionRefused(CorrectionRefusal.archived);
    }
    if (revisionOf(sessionId) != expectedRevision) {
      throw const CorrectionRefused(CorrectionRefusal.changed);
    }
    _checkEpisodes(current.titleId, episodes);
    // shortcut: the fixtures have no join date per member, so someone who
    // joined after the session is not refused here; the server refuses it.
    final people = {
      for (final id in admissions)
        memberOf(current.roomId, id) ??
            (throw const CorrectionRefused(
              CorrectionRefusal.attendeeNotAllowed,
            )),
    };
    final members = memberIds(current.roomId);
    final gone = current.attendeeIds.where((id) => !members.contains(id));
    final attendees = {...people, ...gone};
    if (episodes.isEmpty || attendees.isEmpty) {
      throw const InvalidDataRequestError(
        'A session keeps an episode and a person.',
      );
    }
    final peopleChanged = !setEquals(attendees, current.attendeeIds);
    final episodesChanged = !setEquals(episodes, current.episodes);
    // Nothing changed: no revision, no trace, the key is not kept.
    if (!peopleChanged && !episodesChanged) {
      return (session: current, replay: false);
    }
    final corrected = WatchSession(
      id: current.id,
      roomId: current.roomId,
      titleId: current.titleId,
      episodes: Set.unmodifiable(episodes),
      attendeeIds: Set.unmodifiable(attendees),
      confirmedAt: current.confirmedAt,
    );
    sessions[index] = corrected;
    final revision = revisionOf(sessionId) + 1;
    _revisions[sessionId] = revision;
    List<String> others(Set<String> ids) => [
      for (final id in ids)
        if (id != Fx.phil) nameOf(id),
    ]..sort();
    (corrections[sessionId] ??= []).insert(
      0,
      SessionCorrection(
        revision: revision,
        correctedBy: nameOf(by),
        correctedAt: _clock(),
        episodesAfter: episodes.toList()..sort(),
        attendedAfter: attendees.contains(Fx.phil),
        othersAfter: others(attendees),
        episodesBefore: episodesChanged
            ? (current.episodes.toList()..sort())
            : null,
        attendedBefore: peopleChanged
            ? current.attendeeIds.contains(Fx.phil)
            : null,
        othersBefore: peopleChanged ? others(current.attendeeIds) : null,
      ),
    );
    _correctionKeys[(sessionId, key)] = (
      revision: expectedRevision,
      episodes: episodes,
      admissions: admissions,
    );
    // Those who left keep their viewing as it was.
    for (final member in {...current.attendeeIds, ...attendees}) {
      if (members.contains(member)) {
        _recomputeRoomViewing(member, current.roomId, current.titleId);
      }
    }
    return (session: corrected, replay: false);
  }

  /// The deleted sessions (#256), as they were, with who deleted them.
  final Map<String, ({WatchSession session, String by, DateTime at})>
  deletedSessions = {};

  /// Deletes [sessionId] for good (#256): no read counts it any more, its key
  /// stays taken, and the viewings of everyone still in the room follow. Those
  /// who left keep theirs. Checks in the server's order: already deleted, the
  /// right, archive, revision. Returns whether it was deleted already.
  bool deleteSession({
    required String sessionId,
    required int expectedRevision,
    required String by,
  }) {
    if (deletedSessions[sessionId] case final gone?) {
      room(gone.session.roomId);
      return true;
    }
    final index = sessions.indexWhere((s) => s.id == sessionId);
    if (index < 0) throw DataNotFoundError('session', sessionId);
    final current = sessions[index];
    final creator = members(current.roomId)
        .where((m) => m.role == MemberRole.creator)
        .firstOrNull;
    if (!current.attendeeIds.contains(by) && creator?.id != by) {
      throw DataNotFoundError('session', sessionId);
    }
    if (room(current.roomId).archived) {
      throw const DeletionRefused(DeletionRefusal.archived);
    }
    if (revisionOf(sessionId) != expectedRevision) {
      throw const DeletionRefused(DeletionRefusal.changed);
    }
    sessions.removeAt(index);
    deletedSessions[sessionId] = (session: current, by: by, at: _clock());
    _revisions[sessionId] = expectedRevision + 1;
    final here = memberIds(current.roomId);
    for (final member in current.attendeeIds) {
      if (here.contains(member)) {
        _recomputeRoomViewing(member, current.roomId, current.titleId);
      }
    }
    return false;
  }

  /// A room viewing as its sessions and the episodes added alone make it.
  void _recomputeRoomViewing(String memberId, String roomId, String titleId) {
    final current = roomViewing(memberId, roomId, titleId);
    final watched = {
      ...?current?.watchedSolo,
      for (final session in sessionsOf(roomId, titleId))
        if (session.attendeeIds.contains(memberId)) ...session.episodes,
    };
    final updated = Viewing(
      id: current?.id ?? 'fx-viewing-${viewings.length + 1}',
      memberId: memberId,
      titleId: titleId,
      context: RoomContext(roomId),
      startedOn: current?.startedOn ?? _clock(),
      watched: Set.unmodifiable(watched),
      watchedSolo: current?.watchedSolo ?? const {},
      rating: current?.rating,
    );
    if (current == null) {
      viewings.add(updated);
    } else {
      viewings[viewings.indexOf(current)] = updated;
    }
  }

  /// Runs [change] and takes everything back: a preview keeps nothing.
  T dryRun<T>(T Function() change) {
    final savedSessions = [...sessions];
    final savedViewings = [...viewings];
    final savedRevisions = {..._revisions};
    final savedCorrections = {
      for (final MapEntry(:key, :value) in corrections.entries) key: [...value],
    };
    final savedKeys = {..._correctionKeys};
    final savedDeleted = {...deletedSessions};
    try {
      return change();
    } finally {
      sessions
        ..clear()
        ..addAll(savedSessions);
      viewings
        ..clear()
        ..addAll(savedViewings);
      _revisions
        ..clear()
        ..addAll(savedRevisions);
      corrections
        ..clear()
        ..addAll(savedCorrections);
      _correctionKeys
        ..clear()
        ..addAll(savedKeys);
      deletedSessions
        ..clear()
        ..addAll(savedDeleted);
    }
  }

  /// The id of the session of [roomId] recorded under [key], or null.
  String? sessionIdByKey(String roomId, String key) =>
      switch (_sessionsByKey[key]) {
        final session? when session.roomId == roomId =>
          deletedSessions.containsKey(session.id)
              ? throw const SessionRefused(SessionRefusal.deleted)
              : session.id,
        _ => null,
      };

  /// The person behind an admission of [roomId], or null when it is not open.
  String? memberOf(String roomId, String membershipId) {
    for (final member in members(roomId)) {
      if (member.membershipId == membershipId) return member.id;
    }
    return null;
  }

  Viewing recordSoloViewing({
    required String memberId,
    required String roomId,
    required String titleId,
    required Set<int> episodes,
    required String idempotencyKey,
  }) {
    final recorded = _soloViewingsByKey[idempotencyKey];
    if (recorded != null) {
      return viewings.firstWhere((viewing) => viewing.id == recorded);
    }
    if (!memberIds(roomId).contains(memberId)) {
      throw InvalidDataRequestError('$memberId is not a member of the room.');
    }
    _checkEpisodes(titleId, episodes);
    final viewing = _addToRoomViewing(
      memberId,
      roomId,
      titleId,
      episodes,
      solo: true,
    );
    _soloViewingsByKey[idempotencyKey] = viewing.id;
    return viewing;
  }

  /// The newest viewing the sample viewer has alone of [titleId], or null.
  Viewing? _alone(String titleId) => viewings
      .where(
        (viewing) =>
            viewing.memberId == Fx.phil &&
            viewing.titleId == titleId &&
            viewing.context is SoloContext,
      )
      .lastOrNull;

  /// The sample viewer's viewings of a title, as `list_viewings` gives them.
  List<OwnViewing> ownViewings(String titleId) {
    Set<String> ids(Iterable<int> episodes) => {
      for (final n in episodes) fixtureEpisodeId(title(titleId).id, n),
    };
    final own = [
      for (final viewing in viewings)
        if (viewing.memberId == Fx.phil &&
            viewing.titleId == titleId &&
            viewing.watched.isNotEmpty)
          viewing,
    ];
    mergeSort(own, compare: (a, b) => a.startedOn.compareTo(b.startedOn));
    return [
      for (final (i, viewing) in own.indexed)
        switch (viewing.context) {
          SoloContext() => OwnViewing(
            id: viewing.id,
            number: i + 1,
            alone: true,
            first: viewing.startedOn,
            last: viewing == _alone(titleId)
                ? _aloneAt[titleId] ?? viewing.startedOn
                : viewing.startedOn,
            episodes: ids(viewing.watched),
          ),
          RoomContext(:final roomId) => OwnViewing(
            id: viewing.id,
            number: i + 1,
            alone: false,
            room: memberIds(roomId).contains(Fx.phil)
                ? room(roomId).name
                : null,
            first: viewing.startedOn,
            last: sessionsOf(roomId, titleId)
                .where((s) => s.attendeeIds.contains(Fx.phil))
                .map((s) => s.confirmedAt)
                .fold(
                  viewing.startedOn,
                  (last, at) => at.isAfter(last) ? at : last,
                ),
            episodes: ids(viewing.watched),
            missed:
                room(roomId).archived || !memberIds(roomId).contains(Fx.phil)
                ? const {}
                : ids(
                    rules.catchUpEpisodes(
                      sessions: sessionsOf(roomId, titleId),
                      memberId: Fx.phil,
                      watched: viewing.watched,
                    ),
                  ),
          ),
        },
    ].reversed.toList();
  }

  List<ListEntry> listEntries() => [
    for (final MapEntry(key: id, value: status) in myList.entries)
      (
        workId: id,
        status: status,
        seen: {for (final v in ownViewings(id)) ...v.episodes}.length,
        total: title(id).episodeCount,
      ),
  ];

  SoloRecording recordAlone(
    String titleId,
    Set<String> ids,
    String key, {
    String? after,
  }) {
    if (_aloneByKey[key] case (:final asked, :final cycle, :final answer)) {
      return asked.length == ids.length &&
              asked.containsAll(ids) &&
              cycle == null
          ? answer
          : throw const DataFailure(FailureKind.refused);
    }
    final episodes = {for (final id in ids) int.parse(id.split('#').last)};
    _checkEpisodes(titleId, episodes);
    final latest = _alone(titleId);
    final before = latest?.id == after ? null : latest;
    final watched = {...?before?.watched, ...episodes};
    final updated = Viewing(
      id: before?.id ?? 'fx-viewing-${viewings.length + 1}',
      memberId: Fx.phil,
      titleId: titleId,
      context: const SoloContext(),
      startedOn: before?.startedOn ?? _clock(),
      watched: Set.unmodifiable(watched),
      rating: before?.rating,
    );
    before == null
        ? viewings.add(updated)
        : viewings[viewings.indexOf(before)] = updated;
    final answer = SoloRecording(
      covered: {for (final n in watched) fixtureEpisodeId(titleId, n)},
      added: {
        for (final n in episodes)
          if (!(before?.watched.contains(n) ?? false))
            fixtureEpisodeId(titleId, n),
      },
    );
    _aloneByKey[key] = (asked: ids, cycle: null, answer: answer);
    if (answer.added.isNotEmpty) _aloneAt[titleId] = _clock();
    return answer;
  }

  /// Episodes the sample viewer caught up alone in a room's viewing [cycleId]
  /// (#24), as `record_solo_viewing` with its cycle: the gap of that room
  /// shrinks, no other room's.
  SoloRecording recordCatchUp(
    String titleId,
    String cycleId,
    Set<String> ids,
    String key,
  ) {
    if (_aloneByKey[key] case (:final asked, :final cycle, :final answer)) {
      return asked.length == ids.length &&
              asked.containsAll(ids) &&
              cycle == cycleId
          ? answer
          : throw const DataFailure(FailureKind.refused);
    }
    final [roomId, workId] = cycleId.substring('fx-cycle-'.length).split('__');
    if (workId != titleId || !memberIds(roomId).contains(Fx.phil)) {
      throw DataFailure(
        FailureKind.notFound,
        PostgrestException(code: '42501', message: 'room_unavailable'),
      );
    }
    if (room(roomId).archived) {
      throw const SessionRefused(SessionRefusal.archived);
    }
    final episodes = {for (final id in ids) int.parse(id.split('#').last)};
    _checkEpisodes(titleId, episodes);
    final before = roomViewing(Fx.phil, roomId, titleId)?.watched ?? const {};
    final viewing = _addToRoomViewing(
      Fx.phil,
      roomId,
      titleId,
      episodes,
      solo: true,
    );
    final answer = SoloRecording(
      covered: {for (final n in viewing.watched) fixtureEpisodeId(titleId, n)},
      added: {
        for (final n in episodes)
          if (!before.contains(n)) fixtureEpisodeId(titleId, n),
      },
    );
    _aloneByKey[key] = (asked: ids, cycle: cycleId, answer: answer);
    return answer;
  }

  /// Whether the viewer dropped the title: nothing then reminds them of it.
  bool dropped(String titleId) => myList[titleId] == ListStatus.dropped;

  /// The cards of Home (#22), as `list_resumes` gives them.
  List<Resume> resumes() {
    final cards = <({Resume card, DateTime? at})>[
      // The latest joined first when neither has a session.
      for (final (:room, :memberIds, since: _) in rooms.reversed)
        if (memberIds.contains(Fx.phil) && !room.archived)
          (
            card: _roomCard(room, memberIds.length),
            at: sessions
                .where((s) => s.roomId == room.id)
                .map((s) => s.confirmedAt)
                .fold(null, (a, b) => a == null || b.isAfter(a) ? b : a),
          ),
      for (final title in Fx.titles)
        if (_alone(title.id) case final viewing?)
          if (viewing.watched.reduce(math.max) case final last
              when last < title.episodeCount && !dropped(title.id))
            (
              card: Resume(
                room: null,
                workId: title.id,
                state: TitleState.toWatch,
                resume: last + 1,
              ),
              at: _aloneAt[title.id] ?? viewing.startedOn,
            ),
    ];
    mergeSort(
      cards,
      compare: (a, b) => switch ((a.at, b.at)) {
        (null, null) => 0,
        (null, _) => 1,
        (_, null) => -1,
        (final a?, final b?) => b.compareTo(a),
      },
    );
    return [for (final (:card, at: _) in cards) card];
  }

  Resume _roomCard(Room room, int memberCount) {
    final current = currentOf(room.id);
    final next = current?.state == TitleState.toWatch
        ? null
        : playlistOf(room.id)
              .where((e) => e.state == TitleState.toWatch)
              .firstOrNull;
    return Resume(
      room: (id: room.id, name: room.name, memberCount: memberCount),
      workId: current?.workId,
      state: current?.state,
      resume: current?.resume,
      missed:
          current == null ||
              current.state == TitleState.finished ||
              dropped(current.workId)
          ? const []
          : (rules
                .catchUpEpisodes(
                  sessions: sessionsOf(room.id, current.workId),
                  memberId: Fx.phil,
                  watched:
                      roomViewing(Fx.phil, room.id, current.workId)?.watched ??
                      const {},
                )
                .toList()
              ..sort()),
      next: next == null ? null : (entryId: next.id, workId: next.workId),
    );
  }

  void _checkEpisodes(String titleId, Set<int> episodes) {
    final count = title(titleId).episodeCount;
    if (episodes.isEmpty) {
      throw const InvalidDataRequestError('No episode given.');
    }
    final outside = episodes.where((episode) => episode < 1 || episode > count);
    if (outside.isNotEmpty) {
      throw InvalidDataRequestError(
        'Not episodes of $titleId (1–$count): ${outside.join(', ')}.',
      );
    }
  }

  Viewing _addToRoomViewing(
    String memberId,
    String roomId,
    String titleId,
    Set<int> episodes, {
    required bool solo,
  }) {
    final current = roomViewing(memberId, roomId, titleId);
    final updated = Viewing(
      id: current?.id ?? 'fx-viewing-${viewings.length + 1}',
      memberId: memberId,
      titleId: titleId,
      context: RoomContext(roomId),
      startedOn: current?.startedOn ?? _clock(),
      watched: Set.unmodifiable({...?current?.watched, ...episodes}),
      watchedSolo: Set.unmodifiable({
        ...?current?.watchedSolo,
        if (solo) ...episodes,
      }),
      rating: current?.rating,
    );
    if (current == null) {
      viewings.add(updated);
    } else {
      viewings[viewings.indexOf(current)] = updated;
    }
    return updated;
  }
}
