import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// An evening confirmed on this device that the server has not answered yet
/// (#50). Written before it is sent, removed once the server has answered.
class PendingSession {
  const PendingSession({
    required this.roomId,
    required this.roomName,
    required this.workId,
    required this.cycleId,
    required this.resumeOrdinal,
    required this.episodeIds,
    required this.episodeNumbers,
    required this.film,
    required this.attendeeMembershipIds,
    required this.key,
    required this.createdAt,
  });

  final String roomId;

  /// Kept so that a room the person was removed from can still be named in
  /// the rooms list (#50, UI & Design).
  final String roomName;
  final String workId;
  final String? cycleId;
  final int resumeOrdinal;
  final Set<String> episodeIds;

  /// What the card says: "Épisodes 6 à 9", or "Film" when [film].
  final List<int> episodeNumbers;
  final bool film;

  /// Membership ids only: names are read from the room when shown, and never
  /// kept on the device (QA, #50).
  final Set<String> attendeeMembershipIds;

  /// The confirmation key: sent again unchanged, the server records nothing
  /// new (#46).
  final String key;
  final DateTime createdAt;

  PendingSession withKey(String key) => PendingSession(
    roomId: roomId,
    roomName: roomName,
    workId: workId,
    cycleId: cycleId,
    resumeOrdinal: resumeOrdinal,
    episodeIds: episodeIds,
    episodeNumbers: episodeNumbers,
    film: film,
    attendeeMembershipIds: attendeeMembershipIds,
    key: key,
    createdAt: createdAt,
  );

  /// The same evening: what the server compares under one key.
  bool sameContent(PendingSession other) =>
      roomId == other.roomId &&
      workId == other.workId &&
      cycleId == other.cycleId &&
      _sameSet(episodeIds, other.episodeIds) &&
      _sameSet(attendeeMembershipIds, other.attendeeMembershipIds);

  Map<String, Object?> toJson() => {
    'room_id': roomId,
    'room_name': roomName,
    'work_id': workId,
    'cycle_id': cycleId,
    'resume_ordinal': resumeOrdinal,
    'episode_ids': [...episodeIds],
    'episode_numbers': episodeNumbers,
    'film': film,
    'attendee_membership_ids': [...attendeeMembershipIds],
    'key': key,
    'created_at': createdAt.toUtc().toIso8601String(),
  };

  /// Null when [json] is not a whole evening: a damaged entry is dropped
  /// rather than sent half.
  static PendingSession? fromJson(Object? json) => switch (json) {
    {
      'room_id': final String roomId,
      'room_name': final String roomName,
      'work_id': final String workId,
      'cycle_id': final String? cycleId,
      'resume_ordinal': final int resumeOrdinal,
      'episode_ids': final List<dynamic> episodes,
      'episode_numbers': final List<dynamic> numbers,
      'film': final bool film,
      'attendee_membership_ids': final List<dynamic> attendees,
      'key': final String key,
      'created_at': final String createdAt,
    }
        when key.isNotEmpty && DateTime.tryParse(createdAt) != null =>
      PendingSession(
        roomId: roomId,
        roomName: roomName,
        workId: workId,
        cycleId: cycleId,
        resumeOrdinal: resumeOrdinal,
        episodeIds: {...episodes.whereType<String>()},
        episodeNumbers: [...numbers.whereType<int>()],
        film: film,
        attendeeMembershipIds: {...attendees.whereType<String>()},
        key: key,
        createdAt: DateTime.parse(createdAt),
      ),
    _ => null,
  };
}

bool _sameSet(Set<String> a, Set<String> b) =>
    a.length == b.length && a.containsAll(b);

/// Where waiting evenings are kept between launches, one per room at most,
/// for each member separately: no other account on the device sees them.
abstract interface class PendingSessionStore {
  /// The waiting evenings of [memberId], by room.
  Map<String, PendingSession> read(String memberId);

  /// Keeps [session], replacing the one of its room. Throws when the device
  /// cannot store it: the caller then sends without promising to keep it.
  Future<void> write(String memberId, PendingSession session);

  Future<void> remove(String memberId, String roomId);

  /// Removes them all: only after the person agreed to sign out.
  Future<void> clear(String memberId);
}

/// For the life of the process only. Used in tests, and when the device
/// storage cannot be opened.
class MemoryPendingSessionStore implements PendingSessionStore {
  final Map<String, Map<String, PendingSession>> _byMember = {};

  @override
  Map<String, PendingSession> read(String memberId) => {
    ...?_byMember[memberId],
  };

  @override
  Future<void> write(String memberId, PendingSession session) async =>
      (_byMember[memberId] ??= {})[session.roomId] = session;

  @override
  Future<void> remove(String memberId, String roomId) async =>
      _byMember[memberId]?.remove(roomId);

  @override
  Future<void> clear(String memberId) async => _byMember.remove(memberId);
}

/// On the device, under one key per member. On the web this is the
/// browser's local storage.
class DevicePendingSessionStore implements PendingSessionStore {
  DevicePendingSessionStore(this._preferences);

  static String keyOf(String memberId) => 'tied.pending_sessions.$memberId';

  final SharedPreferences _preferences;

  @override
  Map<String, PendingSession> read(String memberId) {
    try {
      final stored = jsonDecode(
        _preferences.getString(keyOf(memberId)) ?? '{}',
      );
      if (stored is! Map) return {};
      return {
        for (final entry in stored.entries)
          if (PendingSession.fromJson(entry.value) case final session?
              when session.roomId == entry.key)
            session.roomId: session,
      };
    } on Object {
      // Unreadable: nothing to send rather than a guess.
      return {};
    }
  }

  @override
  Future<void> write(String memberId, PendingSession session) =>
      _save(memberId, read(memberId)..[session.roomId] = session);

  @override
  Future<void> remove(String memberId, String roomId) =>
      _save(memberId, read(memberId)..remove(roomId));

  @override
  Future<void> clear(String memberId) => _preferences.remove(keyOf(memberId));

  Future<void> _save(String memberId, Map<String, PendingSession> all) async {
    if (all.isEmpty) {
      await _preferences.remove(keyOf(memberId));
      return;
    }
    final saved = await _preferences.setString(
      keyOf(memberId),
      jsonEncode({for (final s in all.values) s.roomId: s.toJson()}),
    );
    if (!saved) throw StateError('pending session not stored');
  }
}

Future<PendingSessionStore> openPendingSessionStore() async {
  try {
    return DevicePendingSessionStore(await SharedPreferences.getInstance());
  } on Object {
    return MemoryPendingSessionStore();
  }
}
