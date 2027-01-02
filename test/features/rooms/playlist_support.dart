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

  /// What each room is watching.
  final Map<String, CurrentTitle> playing = {};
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
    bool canStop = false,
    TitleState state = TitleState.toWatch,
  }) => (lists[room] ??= []).add(
    PlaylistEntry(
      id: 'e${_ids++}',
      workId: work,
      proposerName: by,
      mine: mine,
      canWithdraw: canWithdraw ?? mine,
      canStop: canStop,
      state: state,
    ),
  );

  void play(
    String room,
    String work, {
    TitleState state = TitleState.toWatch,
    int? resume = 1,
  }) => playing[room] = CurrentTitle(
    id: 'e${_ids++}',
    workId: work,
    state: state,
    resume: state == TitleState.toWatch ? resume : null,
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

  /// What was sent: the title, and the one it goes after.
  final List<(String, String?)> moves = [];

  /// Also what a call whose answer was lost does.
  void place(String roomId, String entryId, String? afterId) {
    final list = lists[roomId]!;
    final entry = list.where((e) => e.id == entryId).firstOrNull;
    if (entry == null) {
      throw const PlaylistRefused(PlaylistRefusal.unavailable);
    }
    if (afterId != null && !list.any((e) => e.id == afterId)) {
      throw const PlaylistRefused(PlaylistRefusal.changed);
    }
    final fixed = frozenOf(roomId);
    if (fixed.contains(entryId) ||
        fixed.isNotEmpty &&
            (afterId == null ||
                fixed.contains(afterId) && afterId != fixed.last)) {
      throw const PlaylistRefused(PlaylistRefusal.changed);
    }
    if (afterId == entryId) return;
    list.remove(entry);
    list.insert(list.indexWhere((e) => e.id == afterId) + 1, entry);
  }

  @override
  Future<void> move(String roomId, String entryId, {required String? afterId}) {
    moves.add((entryId, afterId));
    return _answer('move', () => place(roomId, entryId, afterId));
  }

  /// False as on a server without the part of #42.
  bool reorderable = true;

  /// The orders sent, as (base, order).
  final List<(List<String>, List<String>)> reorders = [];

  @override
  bool get canReorder => reorderable;

  /// Grouped by name here: the fake knows no one else.
  @override
  Future<Map<String, int>> groups(String roomId) => _answer('groups', () {
    final numbers = <String, int>{};
    return {
      for (final entry in lists[roomId] ?? const <PlaylistEntry>[])
        entry.id: numbers.putIfAbsent(
          entry.proposerName,
          () => numbers.length + 1,
        ),
    };
  });

  @override
  Future<void> reorder(
    String roomId, {
    required List<String> base,
    required List<String> order,
  }) {
    reorders.add((base, order));
    return _answer('reorder', () => arrange(roomId, base, order));
  }

  /// As `reorder_playlist`; also what a call whose answer was lost does.
  void arrange(String roomId, List<String> base, List<String> order) {
    final list = lists[roomId] ?? [];
    final now = [for (final entry in list) entry.id];
    if (order.length != base.length ||
        order.toSet().length != order.length ||
        !order.toSet().containsAll(base)) {
      throw const PlaylistRefused(PlaylistRefusal.unavailable);
    }
    if (_same(now, order)) return;
    if (!_same(now, base)) throw const PlaylistRefused(PlaylistRefusal.changed);
    final fixed = frozenOf(roomId);
    if (!_same(order.take(fixed.length).toList(), fixed)) {
      throw const PlaylistRefused(PlaylistRefusal.changed);
    }
    final byId = {for (final entry in list) entry.id: entry};
    lists[roomId] = [for (final id in order) byId[id]!];
  }

  /// False as on a server without the part of #44.
  bool freezable = true;

  /// By room: the freeze, as (id, entries, by, at), and the last unfreeze.
  final Map<String, (String, Set<String>, String, DateTime)> freezes = {};
  final Map<String, (String, DateTime)> unfrozen = {};
  var _freezes = 0;

  /// The frozen entries that wait, in their order.
  List<String> frozenOf(String roomId) => [
    for (final entry in lists[roomId] ?? const <PlaylistEntry>[])
      if (freezes[roomId]?.$2.contains(entry.id) ?? false) entry.id,
  ];

  @override
  bool get canFreeze => freezable;

  @override
  Future<FreezeState> freezeState(String roomId) => _answer('freezeState', () {
    final frozen = frozenOf(roomId);
    final freeze = freezes[roomId];
    final un = unfrozen[roomId];
    return FreezeState(
      frozen: frozen.isEmpty || freeze == null
          ? null
          : PlaylistFreeze(
              id: freeze.$1,
              entries: frozen,
              byName: freeze.$3,
              at: freeze.$4,
            ),
      unfrozen: un == null ? null : (byName: un.$1, at: un.$2),
    );
  });

  /// As `freeze_playlist`; also what a call whose answer was lost does.
  void fix(String roomId, List<String> base, {String by = 'Phil'}) {
    final now = [
      for (final e in lists[roomId] ?? const <PlaylistEntry>[]) e.id,
    ];
    if (frozenOf(roomId).isNotEmpty) return;
    if (base.isEmpty || base.toSet().length != base.length) {
      throw const PlaylistRefused(PlaylistRefusal.unavailable);
    }
    if (!_same(now, base)) throw const PlaylistRefused(PlaylistRefusal.changed);
    freezes[roomId] = (
      'f${_freezes++}',
      base.toSet(),
      by,
      DateTime.utc(2027, 1, 1, 20),
    );
    unfrozen.remove(roomId);
  }

  @override
  Future<void> freeze(String roomId, {required List<String> base}) =>
      _answer('freeze', () => fix(roomId, base));

  /// As `unfreeze_playlist`.
  void unfix(String roomId, String freezeId, {String by = 'Phil'}) {
    final freeze = freezes[roomId];
    if (freeze?.$1 != freezeId) {
      throw const PlaylistRefused(PlaylistRefusal.changed);
    }
    if (frozenOf(roomId).isEmpty) return;
    // Kept, empty: the same request sent again is then done.
    freeze!.$2.clear();
    unfrozen[roomId] = (by, DateTime.utc(2027, 1, 2, 20));
  }

  @override
  Future<void> unfreeze(String roomId, String freezeId) =>
      _answer('unfreeze', () => unfix(roomId, freezeId));

  static bool _same(List<String> a, List<String> b) =>
      a.length == b.length &&
      [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((x) => x);

  @override
  Future<CurrentTitle?> current(String roomId) =>
      _answer('current', () => playing[roomId]);

  /// Also what a call whose answer was lost does.
  void begin(String roomId, String entryId) {
    final list = lists[roomId]!;
    final entry = list.firstWhere((e) => e.id == entryId);
    list.remove(entry);
    playing[roomId] = CurrentTitle(
      id: entry.id,
      workId: entry.workId,
      state: TitleState.toWatch,
      resume: 1,
    );
  }

  @override
  Future<void> start(String roomId, String entryId) => _answer('start', () {
    if (playing[roomId]?.id == entryId) return;
    if (playing[roomId]?.state == TitleState.toWatch ||
        !(lists[roomId] ?? const []).any((e) => e.id == entryId)) {
      throw const PlaylistRefused(PlaylistRefusal.unavailable);
    }
    begin(roomId, entryId);
  });

  /// Whether a title that is stopped goes back to the front of the list:
  /// nothing was watched since it started.
  bool untouched = false;

  @override
  Future<bool> stop(
    String roomId,
    String entryId, {
    required bool inProgress,
  }) => _answer('stop', () {
    final current = playing[roomId];
    if (inProgress) {
      if (current?.id != entryId) return false;
      playing.remove(roomId);
      if (untouched) {
        (lists[roomId] ??= []).insert(
          0,
          PlaylistEntry(
            id: entryId,
            workId: current!.workId,
            proposerName: 'Lina',
            mine: false,
            canWithdraw: false,
            canStop: false,
            state: TitleState.toWatch,
          ),
        );
      }
      return true;
    }
    final before = lists[roomId]?.length;
    lists[roomId]?.removeWhere((e) => e.id == entryId);
    return lists[roomId]?.length != before;
  });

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

  @override
  Future<List<WorkEpisode>> episodes(String workId) =>
      throw const DataFailure(FailureKind.notFound);
}
