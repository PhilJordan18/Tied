import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tied/data/history_repository.dart';
import 'package:tied/data/my_list_repository.dart';
import 'package:tied/data/rewatch_repository.dart';
import 'package:tied/data/work_repository.dart';

/// The list on a server the test controls. The names of the calls: entries,
/// works, entry, add, change, remove.
class FakeList implements MyListRepository {
  final Map<String, ListEntry> rows = {};
  final Map<String, PastWork> names = {};
  final List<String> calls = [];

  /// Thrown instead of the answers of the calls named here.
  final Map<String, Object> failures = {};
  final Map<String, Completer<void>> holds = {};

  /// Calls named here do their work, then lose the answer.
  final Set<String> lost = {};

  void put(
    String id,
    String? title,
    ListStatus status, {
    int seen = 0,
    int? total = 12,
    bool film = false,
  }) {
    rows[id] = (workId: id, status: status, seen: seen, total: total);
    names[id] = (titles: WorkTitles(title: title), film: film, airing: false);
  }

  Future<T> answer<T>(String call, T Function() compute) async {
    calls.add(call);
    await holds[call]?.future;
    final failure = failures[call];
    if (failure != null && !lost.contains(call)) throw failure;
    final result = compute();
    if (failure != null) throw failure;
    return result;
  }

  int count(String call) => calls.where((c) => c == call).length;

  void _set(String id, ListStatus status) => rows[id] = (
    workId: id,
    status: status,
    seen: rows[id]?.seen ?? 0,
    total: rows[id]?.total ?? 12,
  );

  @override
  Future<List<ListEntry>> entries() =>
      answer('entries', () => [...rows.values]);

  @override
  Future<ListEntry?> entry(String workId) =>
      answer('entry', () => rows[workId]);

  @override
  Future<ListStatus> add(String workId, ListStatus status) => answer('add', () {
    if (!rows.containsKey(workId)) _set(workId, status);
    return rows[workId]!.status;
  });

  @override
  Future<void> change(String workId, ListStatus status) =>
      answer('change', () => _set(workId, status));

  @override
  Future<void> remove(String workId) =>
      answer('remove', () => rows.remove(workId));
}

class FakeNames extends Fake implements HistoryRepository {
  FakeNames(this.server);
  final FakeList server;

  @override
  Future<Map<String, PastWork>> works(Set<String> workIds) => server.answer(
    'works',
    () => {for (final id in workIds) id: ?server.names[id]},
  );
}

/// The pins (#25) on the same server. The names of the calls: pins, pin,
/// unpin.
class FakePins implements RewatchRepository {
  FakePins(this.server, [Set<String> held = const {}]) : held = {...held};
  final FakeList server;
  final Set<String> held;

  @override
  Future<Set<String>> pins() => server.answer('pins', () => {...held});

  @override
  Future<void> pin(String workId) =>
      server.answer('pin', () => held.add(workId));

  @override
  Future<void> unpin(String workId) =>
      server.answer('unpin', () => held.remove(workId));
}
