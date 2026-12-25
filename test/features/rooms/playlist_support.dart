import 'dart:async';

import 'package:tied/data/data_errors.dart';
import 'package:tied/data/playlist_repository.dart';
import 'package:tied/data/work_repository.dart';

/// The playlists of a server the test controls, with the rules of the SQL the
/// pages depend on, and the names of its works.
class FakePlaylists implements PlaylistRepository, WorkRepository {
  FakePlaylists({this.names = const {}});

  final Map<String, WorkTitles> names;

  /// What waits, by room. [PlaylistEntry.mine] is the viewer's.
  final Map<String, List<PlaylistEntry>> lists = {};

  /// In progress: out of [lists], but proposed all the same. Room, then name.
  final Map<String, String> started = {};
  final List<String> calls = [];

  /// Thrown instead of the answers of the calls named here.
  final Map<String, Object> failures = {};
  final Map<String, Completer<void>> holds = {};
  var _ids = 0;

  void add(
    String room,
    String work, {
    String by = 'Lina',
    bool mine = false,
    bool? canWithdraw,
  }) => (lists[room] ??= []).add(
    PlaylistEntry(
      id: 'e${_ids++}',
      workId: work,
      proposerName: by,
      mine: mine,
      canWithdraw: canWithdraw ?? mine,
    ),
  );

  Future<T> _answer<T>(String call, T Function() compute) async {
    calls.add(call);
    await holds[call]?.future;
    final failure = failures[call];
    if (failure != null) throw failure;
    return compute();
  }

  @override
  Future<List<PlaylistEntry>> playlist(String roomId) =>
      _answer('playlist', () => [...?lists[roomId]]);

  @override
  Future<void> propose(String roomId, String workId) => _answer('propose', () {
    final known = lists[roomId]?.where((e) => e.workId == workId).firstOrNull;
    if (known?.mine ?? false) return;
    if (known != null) {
      throw const PlaylistRefused(PlaylistRefusal.alreadyProposed);
    }
    add(roomId, workId, by: 'Phil', mine: true);
  });

  @override
  Future<void> withdraw(String roomId, String entryId) => _answer(
    'withdraw',
    () => lists[roomId]?.removeWhere((e) => e.id == entryId),
  );

  @override
  Future<Map<String, String>> proposedIn(String workId) => _answer(
    'proposedIn',
    () => {
      ...started,
      for (final MapEntry(key: room, value: list) in lists.entries)
        for (final entry in list)
          if (entry.workId == workId) room: entry.proposerName,
    },
  );

  @override
  Future<Map<String, WorkTitles>> titles(Set<String> workIds) => _answer(
    'titles',
    () => {
      for (final id in workIds) id: names[id] ?? WorkTitles(title: 'Film $id'),
    },
  );

  @override
  Future<Work> work(String workId) =>
      throw const DataFailure(FailureKind.notFound);

  @override
  Future<List<int?>> episodeNumbers(WorkSegment segment) =>
      throw const DataFailure(FailureKind.notFound);
}
