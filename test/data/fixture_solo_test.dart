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
      expect(await solo.viewings(film), isEmpty);
      final first = await solo.record(
        film,
        episodeIds: ids(film, [1]),
        key: 'a',
      );
      expect(first.added, ids(film, [1]));
      expect((await solo.viewings(film)).single.episodes, ids(film, [1]));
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

  test('the viewings, alone and in a room, the latest first', () async {
    // Alone in 2021 (1 to 85), then in the room (1 to 5).
    final [room, alone] = await solo.viewings(Fx.haikyu);
    expect((alone.number, alone.alone, alone.room), (1, true, null));
    expect(alone.episodes, hasLength(85));
    expect((room.number, room.alone), (2, false));
    expect(room.room, store.room(Fx.lesCorbeaux).name);
    expect(room.episodes, ids(Fx.haikyu, [1, 2, 3, 4, 5]));
  });

  test('alone after a room: the room does not move', () async {
    store.viewings.removeWhere((v) => v.id == 'fx-viewing-phil-haikyu-2021');
    await solo.record(Fx.haikyu, episodeIds: ids(Fx.haikyu, [6]), key: 'a');
    final [alone, room] = await solo.viewings(Fx.haikyu);
    expect((alone.alone, alone.number), (true, 2));
    expect(alone.episodes, ids(Fx.haikyu, [6]));
    expect(room.episodes, ids(Fx.haikyu, [1, 2, 3, 4, 5]));
  });

  test(
    'after the latest alone: a new one; after an older one: joined',
    () async {
      const work = Fx.haikyu;
      final first = (await solo.viewings(work)).firstWhere((v) => v.alone);
      final opened = await solo.record(
        work,
        episodeIds: ids(work, [1]),
        key: 'a',
        after: first.id,
      );
      expect(opened.covered, ids(work, [1]));
      final joined = await solo.record(
        work,
        episodeIds: ids(work, [2]),
        key: 'b',
        after: first.id,
      );
      expect(joined.covered, ids(work, [1, 2]), reason: 'another device did');
      final own = await solo.viewings(work);
      expect(own, hasLength(3));
      expect(own.last.episodes, first.episodes, reason: 'kept');
    },
  );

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
