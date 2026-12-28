import 'package:flutter_test/flutter_test.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/fixtures/fixture_repositories.dart';
import 'package:tied/data/fixtures/fixture_store.dart';
import 'package:tied/data/my_list_repository.dart';

void main() {
  test('the sample list: progress comes from what was watched, an add '
      'overwrites nothing', () async {
    final store = FixtureStore();
    final list = FixtureMyListRepository(store);
    final solo = FixtureSoloRepository(store);
    const film = Fx.haikyuFilm;
    expect((await list.entries()).map((e) => e.workId), Fx.myList.keys);
    expect((await list.entry(film))!.seen, 0);
    await solo.record(film, episodeIds: {fixtureEpisodeId(film, 1)}, key: 'a');
    expect((await list.entry(film))!.seen, 1);

    await list.change(film, ListStatus.completed);
    await list.add(film, ListStatus.planned);
    expect((await list.entry(film))!.status, ListStatus.completed);

    await list.remove(film);
    expect(await list.entry(film), isNull);
    expect((await solo.seen(film)).all, hasLength(1), reason: 'still watched');
    await list.add(film, ListStatus.planned);
    expect((await list.entry(film))!.seen, 1);
  });
}
