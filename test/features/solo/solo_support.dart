import 'dart:async';

import 'package:tied/data/catalog_repository.dart' show TitleKind;
import 'package:flutter_test/flutter_test.dart' show Fake;
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_data.dart' show Fx;
import 'package:tied/data/sessions_repository.dart';
import 'package:tied/data/solo_repository.dart';
import 'package:tied/data/work_repository.dart';

/// A viewing, on [day] of December 2026 or from one day to another. Episodes
/// have the ids "1", "2"…
OwnViewing viewing(
  int number,
  Iterable<int> episodes, {
  bool alone = true,
  String? room,
  int? day,
  int? to,
  Iterable<int> missed = const [],
}) => OwnViewing(
  id: 'v$number',
  number: number,
  alone: alone && room == null,
  room: room,
  first: DateTime(2026, 12, day ?? number),
  last: DateTime(2026, 12, to ?? day ?? number),
  episodes: {for (final n in episodes) '$n'},
  missed: {for (final n in missed) '$n'},
);

/// The viewings of one person on a server the test controls: it keeps what it
/// is sent, as the SQL of #49 and #53 does. Episodes have the ids "1", "2"…
class FakeSolo implements SoloRepository {
  /// [all] in a room first, then [alone].
  FakeSolo({Iterable<int> all = const [], Iterable<int> alone = const []})
    : this.of([
        if (alone.isNotEmpty) viewing(all.isEmpty ? 1 : 2, alone),
        if (all.isNotEmpty) viewing(1, all, room: 'Les Corbeaux'),
      ]);

  FakeSolo.of(List<OwnViewing> latestFirst) : list = [...latestFirst];

  /// The latest first.
  List<OwnViewing> list;

  Set<String> get alone =>
      list.where((v) => v.alone).firstOrNull?.episodes ?? const {};
  int reads = 0;

  /// Every recording asked for.
  final List<({String key, Set<String> episodes})> sent = [];
  final Map<String, SoloRecording> _byKey = {};

  /// Thrown instead of the next answers.
  Object? readFailure;
  Object? failure;

  /// Whether what fails was recorded all the same.
  bool lost = false;
  Completer<void>? hold;
  Completer<void>? holdRead;

  /// The catch-up cycle of each recording; null from a title (#24).
  final cycles = <String?>[];

  /// The viewing each recording follows (#53).
  final afters = <String?>[];

  @override
  Future<List<OwnViewing>> viewings(String workId) async {
    reads++;
    await holdRead?.future;
    if (readFailure case final failure?) throw failure;
    return [...list];
  }

  @override
  Future<SoloRecording> record(
    String workId, {
    required Set<String> episodeIds,
    required String key,
    String? catchUpCycleId,
    String? after,
  }) async {
    sent.add((key: key, episodes: episodeIds));
    cycles.add(catchUpCycleId);
    afters.add(after);
    await hold?.future;
    if (failure != null && !lost) throw failure!;
    final answer = _byKey[key] ??= () {
      final latest = list.indexWhere((v) => v.alone);
      final opens = latest < 0 || list[latest].id == after;
      final added = opens ? episodeIds : episodeIds.difference(alone);
      final all = {if (!opens) ...alone, ...episodeIds}.map(int.parse);
      if (opens) {
        final number = (list.firstOrNull?.number ?? 0) + 1;
        list = [viewing(number, all), ...list];
      } else {
        list[latest] = viewing(
          list[latest].number,
          all,
          day: list[latest].first.day,
        );
      }
      return SoloRecording(covered: {...alone}, added: added);
    }();
    if (failure != null) throw failure!;
    return answer;
  }
}

const offline = DataFailure(FailureKind.offline);

/// "Show", with [seasons] of so many episodes; a film when there is none.
class FakeWorks implements WorkRepository {
  FakeWorks([this.seasons = const [12, 12]]);

  final List<int> seasons;
  Object? episodesFailure;

  @override
  Future<Work> work(String workId) async => Work(
    id: workId,
    kind: seasons.isEmpty ? TitleKind.film : TitleKind.series,
    titles: const WorkTitles(title: 'Show'),
    segments: [
      for (final (i, count) in seasons.indexed)
        WorkSegment(id: 's${i + 1}', seasonNumber: i + 1, episodeCount: count),
    ],
  );

  @override
  Future<List<WorkEpisode>> episodes(String workId) async {
    if (episodesFailure case final failure?) throw failure;
    if (seasons.isEmpty) return const [WorkEpisode(id: '1', ordinal: 1)];
    var ordinal = 0;
    return [
      for (final (i, count) in seasons.indexed)
        for (var n = 1; n <= count; n++)
          WorkEpisode(
            id: '${++ordinal}',
            ordinal: ordinal,
            seasonNumber: i + 1,
            number: n,
          ),
    ];
  }

  @override
  Future<List<int?>> episodeNumbers(WorkSegment segment) async => [
    for (var n = 1; n <= segment.episodeCount; n++) n,
  ];

  @override
  Future<Map<String, WorkTitles>> titles(Set<String> workIds) async => {
    for (final id in workIds) id: const WorkTitles(title: 'Show'),
  };
}

/// The gaps of Phil on a server the test controls. What a recording changes
/// is set by the test, as the server would after it.
class FakeGaps extends Fake implements SessionsRepository {
  FakeGaps(this.gaps);

  List<CatchUp> gaps;
  int reads = 0;

  /// Thrown instead of the reads after the first one.
  Object? laterFailure;

  @override
  Future<List<CatchUp>> catchUps(String memberId) async {
    if (reads++ > 0 && laterFailure != null) throw laterFailure!;
    return [...gaps];
  }
}

CatchUp gap(String room, Iterable<int> episodes, {String work = 'w1'}) =>
    CatchUp(
      memberId: Fx.phil,
      roomId: room,
      titleId: work,
      cycleId: 'cycle-$room',
      episodeIds: {for (final n in episodes) n: '$n'},
    );
