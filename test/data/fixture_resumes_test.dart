import 'package:flutter_test/flutter_test.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/fixtures/fixture_repositories.dart';
import 'package:tied/data/fixtures/fixture_store.dart';
import 'package:tied/data/my_list_repository.dart';
import 'package:tied/data/playlist_repository.dart';

void main() {
  late DateTime now;
  late FixtureStore store;
  late FixtureResumesRepository resumes;
  setUp(() {
    now = DateTime.utc(2026, 12, 20);
    store = FixtureStore(viewerName: 'Phil', clock: () => now);
    resumes = FixtureResumesRepository(store);
  });

  void alone(Set<int> episodes, String key) {
    now = now.add(const Duration(hours: 1));
    store.recordAlone(Fx.haikyu, {
      for (final n in episodes) fixtureEpisodeId(Fx.haikyu, n),
    }, key);
  }

  void together(Set<int> episodes, Set<String> attendees, String key) {
    now = now.add(const Duration(hours: 1));
    store.confirmSession(
      roomId: Fx.lesCorbeaux,
      titleId: Fx.haikyu,
      episodes: episodes,
      attendeeIds: attendees,
      idempotencyKey: key,
    );
  }

  Future<List<String?>> order() async => [
    for (final card in await resumes.resumes()) card.room?.id,
  ];

  /// The viewer's sample viewings alone are complete: they have no card.
  void forgetAlone() =>
      store.viewings.removeWhere((v) => v.id == 'fx-viewing-phil-haikyu-2021');

  test('the room of the latest session first, then the one without', () async {
    store.start(Fx.lesCorbeaux, 'fx-entry-1');
    final [first, second] = await resumes.resumes();
    expect(first.room, (
      id: Fx.lesCorbeaux,
      name: 'Les Corbeaux',
      memberCount: 3,
    ));
    expect(first.workId, Fx.haikyu);
    expect(first.resume, 6);
    expect(first.missed, isEmpty);
    // A title is in progress: nothing else is offered.
    expect(first.next, isNull);
    expect(second.room?.id, Fx.nousDeux);
    expect(second.workId, isNull);
    expect(second.next, (entryId: 'fx-entry-3', workId: Fx.eightySix));
  });

  test('a room yesterday then alone this morning, and the reverse', () async {
    forgetAlone();
    together({6}, {Fx.lina}, 'a');
    alone({1}, 'b');
    expect((await order()).take(2), [null, Fx.lesCorbeaux]);
    together({7}, {Fx.lina}, 'c');
    expect((await order()).take(2), [Fx.lesCorbeaux, null]);
  });

  test('the resume point is the room’s, and the gap is the viewer’s', () async {
    store.start(Fx.lesCorbeaux, 'fx-entry-1');
    together({6, 7, 8, 9}, {Fx.lina, Fx.noah}, 'a');
    final card = (await resumes.resumes()).first;
    expect(card.resume, 10);
    expect(card.missed, [6, 7, 8, 9]);
    expect(card.state, TitleState.toWatch);
  });

  test('alone: the next episode, and no card for a finished title', () async {
    expect(await order(), isNot(contains(null)));
    forgetAlone();
    alone({1, 2, 4}, 'a');
    final card = (await resumes.resumes()).first;
    expect(card.room, isNull);
    expect(card.workId, Fx.haikyu);
    expect(card.resume, 5);
  });

  test(
    'a list, a start or an evening that adds nothing move nothing',
    () async {
      forgetAlone();
      alone({1}, 'a');
      together({6}, {Fx.lina}, 'b');
      final before = await order();
      now = now.add(const Duration(hours: 1));
      store
        ..propose(Fx.nousDeux, Fx.haikyuFilm)
        ..start(Fx.nousDeux, 'fx-entry-3');
      alone({1}, 'c');
      expect(await order(), before);
    },
  );

  test('a title dropped: no card alone, no gap on the room’s, and its history '
      'as it was; with another status, all is back (#26)', () async {
    forgetAlone();
    store.start(Fx.lesCorbeaux, 'fx-entry-1');
    together({6, 7, 8, 9}, {Fx.lina, Fx.noah}, 'a');
    alone({1, 2}, 'b');
    final sessions = FixtureSessionsRepository(store);
    final seen = [for (final v in store.viewings) (v.id, v.watched, v.rating)];
    for (final status in ListStatus.values) {
      store.myList[Fx.haikyu] = status;
      final dropped = status == ListStatus.dropped;
      final cards = await resumes.resumes();
      expect(cards.where((c) => c.room == null), hasLength(dropped ? 0 : 1));
      final room = cards.singleWhere((c) => c.room?.id == Fx.lesCorbeaux);
      expect(room.resume, 10);
      expect(room.missed, dropped ? isEmpty : [6, 7, 8, 9]);
      // The gap itself stays, for the page of the room.
      final gap = (await sessions.catchUps(Fx.phil)).single;
      expect(gap.episodes, {6, 7, 8, 9});
      expect(gap.dropped, dropped);
    }
    expect([for (final v in store.viewings) (v.id, v.watched, v.rating)], seen);
  });

  test('watched again alone while dropped: still no card (#26)', () async {
    forgetAlone();
    store.myList[Fx.haikyu] = ListStatus.dropped;
    alone({1, 2, 3}, 'a');
    expect(await order(), isNot(contains(null)));
    expect(store.myList[Fx.haikyu], ListStatus.dropped);
  });
}
