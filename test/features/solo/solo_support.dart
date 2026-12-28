import 'dart:async';

import 'package:tied/data/catalog_repository.dart' show TitleKind;
import 'package:flutter_test/flutter_test.dart' show Fake;
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_data.dart' show Fx;
import 'package:tied/data/sessions_repository.dart';
import 'package:tied/data/solo_repository.dart';
import 'package:tied/data/work_repository.dart';

/// The viewings of one person on a server the test controls: it keeps what it
/// is sent, as the SQL of #49 does. Episodes have the ids "1", "2"…
class FakeSolo implements SoloRepository {
  FakeSolo({Iterable<int> all = const [], Iterable<int> alone = const []})
    : alone = {for (final n in alone) '$n'},
      elsewhere = {for (final n in all) '$n'};

  Set<String> alone;
  Set<String> elsewhere;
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

  @override
  Future<SoloSeen> seen(String workId) async {
    reads++;
    await holdRead?.future;
    if (readFailure case final failure?) throw failure;
    return SoloSeen(all: {...elsewhere, ...alone}, alone: {...alone});
  }

  @override
  Future<SoloRecording> record(
    String workId, {
    required Set<String> episodeIds,
    required String key,
    String? catchUpCycleId,
  }) async {
    sent.add((key: key, episodes: episodeIds));
    cycles.add(catchUpCycleId);
    await hold?.future;
    if (failure != null && !lost) throw failure!;
    final answer = _byKey[key] ??= () {
      final added = episodeIds.difference(alone);
      alone = {...alone, ...episodeIds};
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
