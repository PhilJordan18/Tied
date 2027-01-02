import 'package:flutter_test/flutter_test.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/fixtures/fixture_repositories.dart';
import 'package:tied/data/fixtures/fixture_store.dart';
import 'package:tied/data/solo_repository.dart';
import 'package:tied/data/work_repository.dart';
import 'package:tied/features/solo/solo_provider.dart';

import 'solo_support.dart';

/// What the page of a title says of someone's viewings (#53), in the cases of
/// the plan.

Iterable<int> to(int last, {int from = 1}) => [
  for (var n = from; n <= last; n++) n,
];

OwnViewing room(int number, Iterable<int> episodes, {int? day, int? to}) =>
    viewing(number, episodes, room: 'Les Corbeaux', day: day, to: to);

SoloView view(List<OwnViewing> latestFirst, {int episodes = 23}) => SoloView(
  episodes: [
    for (var n = 1; n <= episodes; n++) WorkEpisode(id: '$n', ordinal: n),
  ],
  viewings: latestFirst,
);

/// Its number, how many count, and the next one, or null when finished.
(int?, int, int?) says(SoloView v) =>
    (v.shown?.number, v.counted.length, v.finished ? null : v.next + 1);

void main() {
  test('the table of the plan', () {
    expect(says(view([])), (null, 0, 1), reason: 'never seen');
    expect(says(view([room(2, to(5)), viewing(1, to(12))])), (1, 12, 13));
    expect(says(view([room(2, to(5)), viewing(1, to(23))])), (1, 23, null));
    expect(says(view([room(1, to(5))])), (1, 5, 6));
    final goesOn = [
      viewing(2, [6]),
      room(1, to(5)),
    ];
    expect(says(view(goesOn)), (2, 6, 7));
    final done = [viewing(2, to(23, from: 6)), room(1, to(5))];
    expect(says(view(done)), (2, 23, null));
    expect(
      says(
        view([
          viewing(3, [1]),
          ...done,
        ]),
      ),
      (3, 1, 2),
    );
    expect(says(view([room(1, to(23))])), (1, 23, null));
  });

  test('6 to 12 in a room, then 1 alone: 2 comes next', () {
    expect(
      says(
        view([
          viewing(2, [1]),
          room(1, to(12, from: 6)),
        ]),
      ),
      (2, 8, 2),
    );
  });

  test('the last one is seen: the first one missing comes next', () {
    expect(
      says(
        view([
          viewing(1, [1, 2, 23]),
        ]),
      ),
      (1, 3, 3),
    );
  });

  test('the rare cases that Tied cannot tell, as the plan accepts them', () {
    expect(
      says(
        view([
          viewing(2, [1, ...to(10, from: 6)]),
          room(1, to(5)),
        ]),
      ),
      (2, 6, 11),
      reason: 'episode 1 recorded once more',
    );
    expect(
      says(
        view([
          viewing(2, [2]),
          room(1, to(5)),
        ]),
      ),
      (2, 5, 3),
      reason: 'started again from episode 2',
    );
    expect(
      says(
        view([
          viewing(3, [6]),
          room(2, to(3)),
          room(1, to(5)),
        ]),
      ),
      (3, 4, 7),
      reason: 'two rooms',
    );
  });

  test('it goes on: seen twice, a room further, a room left and back', () {
    final twice = [viewing(2, to(10, from: 5)), room(1, to(5))];
    expect(says(view(twice)), (2, 10, 11));
    final further = [
      viewing(2, [6], day: 2),
      room(1, to(6), day: 1, to: 9),
    ];
    expect(says(view(further)), (2, 6, 7));
    final back = [room(2, to(8, from: 6)), room(1, to(5))];
    expect(says(view(back)), (2, 8, 9));
  });

  test('all seen before it began: it starts again, wherever it does', () {
    final ten = viewing(2, [10], day: 9);
    expect(says(view([ten, room(1, to(23), day: 1, to: 8)])), (2, 1, 11));
    expect(
      says(view([ten, room(1, to(23), day: 1, to: 10)])).$2,
      23,
      reason: 'the room ended after it began',
    );
  });

  test('a film, and an episode that has just come out', () {
    final film = [
      viewing(2, [1]),
      viewing(1, [1]),
    ];
    expect(says(view(film, episodes: 1)), (2, 1, null));
    final aired = [
      viewing(2, [13]),
      room(1, to(12)),
    ];
    expect(says(view(aired, episodes: 14)), (2, 13, 14));
  });

  test('specials count nowhere', () {
    final v = view([
      viewing(1, [1, 99]),
    ]);
    expect(says(v), (1, 1, 2));
  });

  test('each line counts on its own', () {
    final v = view([room(2, to(5)), viewing(1, to(12))]);
    expect([for (final one in v.viewings) v.countedFor(one).length], [5, 12]);
  });

  test('the same next episode as on Home', () async {
    final store = FixtureStore();
    final solo = FixtureSoloRepository(store);
    const work = Fx.eightySix;
    final first = (await solo.viewings(work)).first.id;
    Future<void> check(int next) async {
      final episodes = [
        for (var n = 1; n <= 23; n++)
          WorkEpisode(id: fixtureEpisodeId(work, n), ordinal: n),
      ];
      final page = SoloView(
        episodes: episodes,
        viewings: await solo.viewings(work),
      );
      final home = store.resumes().singleWhere(
        (r) => r.room == null && r.workId == work,
      );
      expect((page.next + 1, home.resume), (next, next));
    }

    Future<void> watch(int n, String key) => solo.record(
      work,
      episodeIds: {fixtureEpisodeId(work, n)},
      key: key,
      after: first,
    );
    await watch(1, 'a');
    await check(2);
    await watch(7, 'b');
    await check(8);
  });
}
