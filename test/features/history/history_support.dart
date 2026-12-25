import 'dart:async';

import 'package:tied/data/data_errors.dart';
import 'package:tied/data/history_repository.dart';
import 'package:tied/data/work_repository.dart';

/// The past of a room on a server the test controls.
class FakeHistory implements HistoryRepository {
  FakeHistory([this.all = const []]);

  /// Newest first.
  List<PastSession> all;
  final Map<String, int?> resumes = {};
  List<int> missed = [];
  final Map<String, PastWork> known = {};

  /// Every call: its name, then what it asked for.
  final List<String> calls = [];

  /// Thrown instead of the answers of the calls named here.
  final Map<String, Object> failures = {};
  final Map<String, Completer<void>> holds = {};

  Iterable<String> only(String name) =>
      calls.where((call) => call.split(' ').first == name);

  Future<T> _answer<T>(String call, T Function() compute) async {
    calls.add(call);
    final name = call.split(' ').first;
    await holds[name]?.future;
    if (failures[name] case final failure?) throw failure;
    return compute();
  }

  @override
  Future<List<PastSession>> sessions(
    String roomId, {
    required String? before,
  }) => _answer(before == null ? 'first' : 'older $before', () {
    final from = before == null ? 0 : all.indexWhere((s) => s.id == before) + 1;
    if (before != null && from == 0) {
      throw const DataFailure(FailureKind.notFound);
    }
    return all.skip(from).take(HistoryRepository.pageSize).toList();
  });

  @override
  Future<int?> resume(String cycleId) =>
      _answer('resume $cycleId', () => resumes[cycleId]);

  @override
  Future<List<int>> toCatchUp(String cycleId, {required String memberId}) =>
      _answer('missed $cycleId $memberId', () => missed);

  @override
  Future<Map<String, PastWork>> works(Set<String> workIds) => _answer(
    'works ${workIds.join(',')}',
    () => {
      for (final id in workIds)
        id:
            known[id] ??
            (
              titles: WorkTitles(title: 'Titre $id'),
              film: false,
              airing: false,
            ),
    },
  );
}

/// A session of the viewing [cycle], of the work named by its first letter.
PastSession past(
  String id, {
  String cycle = 'a1',
  List<int> episodes = const [1],
  bool attended = true,
  List<String> others = const ['Lina', 'Noah'],
  DateTime? at,
}) => PastSession(
  id: id,
  workId: cycle[0],
  cycleId: cycle,
  cycleNumber: int.parse(cycle.substring(1)),
  confirmedAt: at ?? DateTime.utc(2026, 12, 19, 12),
  episodes: episodes,
  attended: attended,
  others: others,
);
