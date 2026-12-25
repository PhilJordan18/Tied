import 'package:flutter_test/flutter_test.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/fixtures/fixture_repositories.dart';
import 'package:tied/data/fixtures/fixture_store.dart';

void main() {
  late FixtureStore store;
  late FixtureSoloRepository solo;
  setUp(() {
    store = FixtureStore();
    solo = FixtureSoloRepository(store);
  });

  Set<String> ids(String work, Iterable<int> ordinals) => {
    for (final n in ordinals) fixtureEpisodeId(work, n),
  };

  test(
    'a first evening alone opens a viewing, the next one joins it',
    () async {
      const film = Fx.haikyuFilm;
      expect((await solo.seen(film)).all, isEmpty);
      final first = await solo.record(
        film,
        episodeIds: ids(film, [1]),
        key: 'a',
      );
      expect(first.added, ids(film, [1]));
      expect((await solo.seen(film)).alone, ids(film, [1]));
      final again = await solo.record(
        film,
        episodeIds: ids(film, [1]),
        key: 'b',
      );
      expect(again.added, isEmpty);
      expect(again.covered, ids(film, [1]));
      expect(store.viewings.where((v) => v.titleId == film), hasLength(1));
    },
  );

  test('seen: every viewing counts, each episode once', () async {
    // Alone in 2021 (1 to 85) and in the room (1 to 5).
    final seen = await solo.seen(Fx.haikyu);
    expect(seen.all, hasLength(85));
    expect(seen.alone, hasLength(85));
  });

  test('a room viewing is seen, but is not the one alone', () async {
    store.viewings.removeWhere((v) => v.id == 'fx-viewing-phil-haikyu-2021');
    final seen = await solo.seen(Fx.haikyu);
    expect(seen.all, ids(Fx.haikyu, [1, 2, 3, 4, 5]));
    expect(seen.alone, isEmpty);
    await solo.record(Fx.haikyu, episodeIds: ids(Fx.haikyu, [6]), key: 'a');
    // The room does not move.
    expect(store.roomViewing(Fx.phil, Fx.lesCorbeaux, Fx.haikyu)!.watched, {
      1, 2, 3, 4, 5, //
    });
  });

  test('the same key records once; another selection is refused', () async {
    const work = Fx.haikyuFilm;
    final first = await solo.record(work, episodeIds: ids(work, [1]), key: 'a');
    final replay = await solo.record(
      work,
      episodeIds: ids(work, [1]),
      key: 'a',
    );
    expect(replay.added, first.added);
    await expectLater(
      solo.record(Fx.haikyu, episodeIds: ids(Fx.haikyu, [1]), key: 'a'),
      throwsA(
        isA<DataFailure>().having((e) => e.kind, 'kind', FailureKind.refused),
      ),
    );
  });
}
