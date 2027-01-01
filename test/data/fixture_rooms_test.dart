import 'package:flutter_test/flutter_test.dart';
import 'package:tied/data/fixtures/fixture_store.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/fixtures/fixture_providers.dart';
import 'package:tied/data/join_requests_repository.dart';
import 'package:tied/data/playlist_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';

import 'support.dart';

void main() {
  test('rooms, members and playlists of the design hand-off', () async {
    final container = containerOn(DataSource.fixtures);
    final rooms = container.read(roomsRepositoryProvider);
    final playlists = container.read(playlistRepositoryProvider);

    expect((await rooms.rooms(Fx.phil)).map((room) => room.name), [
      'Les Corbeaux',
      'Nous deux',
    ]);
    expect((await rooms.rooms(Fx.noah)).map((room) => room.id), [
      Fx.lesCorbeaux,
    ]);
    expect(
      (await rooms.members(Fx.lesCorbeaux)).map((member) => member.displayName),
      ['Lina', 'Noah', 'Phil'],
    );
    expect(
      [
        for (final member in await rooms.members(Fx.nousDeux))
          (member.id, member.role),
      ],
      [(Fx.phil, MemberRole.creator), (Fx.lina, MemberRole.member)],
    );

    final playlist = await playlists.playlist(Fx.lesCorbeaux);
    expect(playlist.map((entry) => entry.workId), [Fx.haikyu, Fx.pancreas]);
    expect(
      [for (final e in playlist) (e.proposerName, e.mine, e.canWithdraw)],
      [('Lina', false, false), ('Noah', false, false)],
    );
    expect((await playlists.playlist(Fx.nousDeux)).single.workId, Fx.eightySix);

    await expectLater(
      rooms.room('fx-room-none'),
      throwsA(isA<DataNotFoundError>()),
    );
    await expectLater(
      playlists.playlist('fx-room-none'),
      throwsA(isA<DataNotFoundError>()),
    );
  });

  test('a new link brings requests; answering and ending close them', () async {
    final container = containerOn(DataSource.fixtures);
    final rooms = container.read(roomsRepositoryProvider);
    final links = container.read(invitationsRepositoryProvider);
    final requests = container.read(joinRequestsRepositoryProvider);
    Future<List<String>> names() async => [
      for (final request in await requests.waiting(Fx.nousDeux))
        request.displayName,
    ];
    expect(await names(), isEmpty);
    await links.create(Fx.nousDeux);
    expect(await names(), ['Noah', 'Sami']);
    final noah = (await requests.waiting(Fx.nousDeux)).first;
    await requests.answer(noah, accept: true);
    expect((await rooms.members(Fx.nousDeux)).last.displayName, 'Noah');
    expect(await names(), ['Sami']);
    await expectLater(
      requests.answer(noah, accept: true),
      throwsA(isA<JoinAnswerRefused>()),
    );
    final link = await links.create(Fx.nousDeux);
    expect(await names(), ['Sami'], reason: 'Noah is a member');
    await links.revoke(link.id);
    expect(await names(), isEmpty);
    expect(Fx.rooms.last.memberIds, hasLength(2), reason: 'the sample stays');
  });

  test('removing someone ends their admission, the link and its requests, '
      'and they can come back', () async {
    final container = containerOn(DataSource.fixtures);
    final rooms = container.read(roomsRepositoryProvider);
    final links = container.read(invitationsRepositoryProvider);
    final requests = container.read(joinRequestsRepositoryProvider);
    await links.create(Fx.nousDeux);
    final noah = (await requests.waiting(Fx.nousDeux)).first;
    await requests.answer(noah, accept: true);
    Future<Member> find() async =>
        (await rooms.members(Fx.nousDeux))
            .firstWhere((one) => one.id == Fx.noah);
    final first = await find();

    await rooms.remove(Fx.nousDeux, first.membershipId);
    expect((await rooms.members(Fx.nousDeux)).map((one) => one.id), [
      Fx.phil,
      Fx.lina,
    ]);
    expect((await links.newest(Fx.nousDeux))!.live, isFalse);
    expect(await requests.waiting(Fx.nousDeux), isEmpty);

    await links.create(Fx.nousDeux);
    await requests.answer(
      (await requests.waiting(Fx.nousDeux)).first,
      accept: true,
    );
    expect((await find()).membershipId, isNot(first.membershipId));
    await rooms.remove(Fx.nousDeux, first.membershipId);
    expect((await find()).displayName, 'Noah', reason: 'an old admission');

    final creator = (await rooms.members(Fx.nousDeux)).first;
    await expectLater(
      rooms.remove(Fx.nousDeux, creator.membershipId),
      throwsA(isA<DataFailure>()),
    );
  });

  test('a member leaves; the creator hands over first (#59, #63)', () async {
    final container = containerOn(DataSource.fixtures);
    final rooms = container.read(roomsRepositoryProvider);
    final links = container.read(invitationsRepositoryProvider);
    Matcher refused(LeaveRefusal refusal) => throwsA(
      isA<LeaveRefused>().having((e) => e.refusal, 'refusal', refusal),
    );
    final [phil, lina] = await rooms.members(Fx.nousDeux);
    await links.create(Fx.nousDeux);
    await expectLater(
      rooms.leave(Fx.nousDeux, phil.membershipId),
      refused(LeaveRefusal.creatorCannotLeave),
    );
    await expectLater(
      rooms.handOver(Fx.nousDeux, phil.membershipId, phil.membershipId),
      refused(LeaveRefusal.memberUnavailable),
    );
    await rooms.handOver(Fx.nousDeux, phil.membershipId, lina.membershipId);
    // Sent again: nothing changes.
    await rooms.handOver(Fx.nousDeux, phil.membershipId, lina.membershipId);
    final now = (await rooms.members(Fx.nousDeux)).single;
    expect(
      (now.id, now.membershipId, now.role),
      (Fx.lina, lina.membershipId, MemberRole.creator),
    );
    expect((await links.newest(Fx.nousDeux))!.live, isFalse);
    expect([
      for (final room in await rooms.rooms(Fx.phil)) room.id,
    ], isNot(contains(Fx.nousDeux)));

    final crew = await rooms.members(Fx.lesCorbeaux);
    final member = crew.firstWhere((one) => one.role == MemberRole.member);
    await expectLater(
      rooms.close(Fx.lesCorbeaux, crew.first.membershipId),
      refused(LeaveRefusal.membersRemain),
    );
    await rooms.leave(Fx.lesCorbeaux, member.membershipId);
    expect([
      for (final one in await rooms.members(Fx.lesCorbeaux)) one.id,
    ], isNot(contains(member.id)));
  });

  test('a title is proposed once per room, and taken out by its author or the '
      'creator', () async {
    final container = containerOn(DataSource.fixtures);
    final playlists = container.read(playlistRepositoryProvider);
    Matcher refused(PlaylistRefusal refusal) => throwsA(
      isA<PlaylistRefused>().having((e) => e.refusal, 'refusal', refusal),
    );
    final store = container.read(fixtureStoreProvider)..viewerName = null;
    final works = container.read(workRepositoryProvider);
    expect(await playlists.proposedIn(Fx.haikyu), {Fx.lesCorbeaux: 'Lina'});
    await expectLater(
      playlists.propose(Fx.lesCorbeaux, Fx.haikyu),
      refused(PlaylistRefusal.alreadyProposed),
    );
    await expectLater(
      playlists.propose(Fx.lesCorbeaux, Fx.eightySix),
      refused(PlaylistRefusal.displayNameRequired),
    );
    store.viewerName = 'Phil';
    await playlists.propose(Fx.lesCorbeaux, Fx.eightySix);
    await playlists.propose(Fx.lesCorbeaux, Fx.eightySix);
    final list = await playlists.playlist(Fx.lesCorbeaux);
    expect(list, hasLength(3));
    expect((list.last.mine, list.last.canWithdraw), (true, true));
    await expectLater(
      playlists.withdraw(Fx.lesCorbeaux, list.first.id),
      refused(PlaylistRefusal.notWithdrawable),
    );
    await playlists.withdraw(Fx.lesCorbeaux, list.last.id);
    await playlists.withdraw(Fx.lesCorbeaux, list.last.id);
    expect(await playlists.playlist(Fx.lesCorbeaux), hasLength(2));
    final titles = await works.titles({Fx.eightySix, 'fx-title-none'});
    expect(titles.keys, [Fx.eightySix]);
  });

  test('freezing: the top of the list, which nothing moves; a late unfreeze '
      'changes nothing', () async {
    final container = containerOn(DataSource.fixtures);
    final playlists = container.read(playlistRepositoryProvider);
    const room = Fx.lesCorbeaux;
    Matcher refused(PlaylistRefusal refusal) => throwsA(
      isA<PlaylistRefused>().having((e) => e.refusal, 'refusal', refusal),
    );
    Future<List<String>> ids() async => [
      for (final entry in await playlists.playlist(room)) entry.id,
    ];
    expect(playlists.canFreeze, isTrue);
    expect((await playlists.freezeState(room)).frozen, isNull);
    final [haikyu, film] = await ids();
    // Haikyu has evenings: anyone could stop it, until it is frozen (#65).
    expect((await playlists.playlist(room)).first.canStop, isTrue);

    await expectLater(
      playlists.freeze(room, base: [film, haikyu]),
      refused(PlaylistRefusal.changed),
    );
    await expectLater(
      playlists.freeze(room, base: const []),
      refused(PlaylistRefusal.unavailable),
    );
    await playlists.freeze(room, base: [haikyu, film]);
    final freeze = (await playlists.freezeState(room)).frozen!;
    expect(freeze.entries, [haikyu, film]);
    expect(freeze.byName, 'Phil');
    // Neither Phil's nor his room: not his to stop now.
    expect((await playlists.playlist(room)).first.canStop, isFalse);
    // Again, with a title proposed since: done, and it stays as it was.
    await playlists.propose(room, Fx.eightySix);
    final [_, _, late] = await ids();
    await playlists.freeze(room, base: [haikyu, film, late]);
    expect((await playlists.freezeState(room)).frozen!.entries, [haikyu, film]);

    // Nothing moves into the sequence or out of it.
    for (final (entry, after) in [(film, null), (late, null), (late, haikyu)]) {
      await expectLater(
        playlists.move(room, entry, afterId: after),
        refused(PlaylistRefusal.changed),
      );
    }
    await expectLater(
      playlists.reorder(
        room,
        base: [haikyu, film, late],
        order: [film, haikyu, late],
      ),
      refused(PlaylistRefusal.changed),
    );
    expect(await ids(), [haikyu, film, late]);

    // A late unfreeze of an older freeze: changed; of this one: done, twice.
    await expectLater(
      playlists.unfreeze(room, 'fx-freeze-0'),
      refused(PlaylistRefusal.changed),
    );
    await playlists.unfreeze(room, freeze.id);
    await playlists.unfreeze(room, freeze.id);
    final after = await playlists.freezeState(room);
    expect(after.frozen, isNull);
    expect(after.unfrozen!.byName, 'Phil');
  });

  test('a title stopped while a sequence is frozen joins it; once the sequence '
      'has ended, it comes back not frozen', () async {
    final container = containerOn(DataSource.fixtures);
    final playlists = container.read(playlistRepositoryProvider);
    const room = Fx.nousDeux;
    Future<List<String>> frozen() async =>
        (await playlists.freezeState(room)).frozen?.entries ?? const [];
    await playlists.propose(room, Fx.haikyu);
    final [first, second] = [
      for (final entry in await playlists.playlist(room)) entry.id,
    ];
    await playlists.freeze(room, base: [first, second]);
    await playlists.start(room, first);
    expect(await frozen(), [second]);
    await playlists.stop(room, first, inProgress: true);
    expect(await frozen(), [first, second]);

    // The sequence ends by itself when its last title starts.
    await playlists.start(room, first);
    await playlists.withdraw(room, second);
    final ended = await playlists.freezeState(room);
    expect(ended.frozen, isNull);
    expect(ended.unfrozen, isNull);
    await playlists.stop(room, first, inProgress: true);
    expect(await frozen(), isEmpty);
  });

  test('alternating: groups without the title in progress, an order on a list '
      'that moved is refused', () async {
    final container = containerOn(DataSource.fixtures);
    final playlists = container.read(playlistRepositoryProvider);
    const room = Fx.lesCorbeaux;
    Matcher refused(PlaylistRefusal refusal) => throwsA(
      isA<PlaylistRefused>().having((e) => e.refusal, 'refusal', refusal),
    );
    Future<List<String>> ids() async => [
      for (final entry in await playlists.playlist(room)) entry.id,
    ];
    expect(playlists.canReorder, isTrue);
    await playlists.propose(room, Fx.eightySix);
    final [a, b, c] = await ids();
    expect((await playlists.groups(room)).keys, [a, b, c]);

    // Sent on the list as it was, after someone moved a title: refused.
    await playlists.move(room, c, afterId: null);
    await expectLater(
      playlists.reorder(room, base: [a, b, c], order: [b, a, c]),
      refused(PlaylistRefusal.changed),
    );
    expect(await ids(), [c, a, b]);
    // Not the same titles: not possible.
    await expectLater(
      playlists.reorder(room, base: [c, a, b], order: [c, a]),
      refused(PlaylistRefusal.unavailable),
    );
    await playlists.reorder(room, base: [c, a, b], order: [a, b, c]);
    expect(await ids(), [a, b, c]);

    // The title in progress has no group.
    await playlists.start(room, a);
    expect((await playlists.groups(room)).keys, [b, c]);
  });

  test(
    'one title in progress per room: started, finished or stopped',
    () async {
      final container = containerOn(DataSource.fixtures);
      final playlists = container.read(playlistRepositoryProvider);
      const room = Fx.lesCorbeaux;
      final refused = throwsA(isA<PlaylistRefused>());
      Future<List<String>> waiting() async => [
        for (final entry in await playlists.playlist(room)) entry.workId,
      ];
      expect(await playlists.current(room), isNull);
      final [haikyu, film] = await playlists.playlist(room);

      await playlists.start(room, film.id);
      await playlists.start(room, film.id);
      expect((await playlists.current(room))!.workId, Fx.pancreas);
      expect(await waiting(), [Fx.haikyu]);
      await expectLater(playlists.start(room, haikyu.id), refused);

      expect(await playlists.stop(room, film.id, inProgress: false), isFalse);
      expect(await playlists.stop(room, film.id, inProgress: true), isTrue);
      expect(await playlists.stop(room, film.id, inProgress: true), isFalse);
      expect(await waiting(), [Fx.pancreas, Fx.haikyu], reason: 'not watched');
      await expectLater(
        playlists.stop(room, film.id, inProgress: false),
        refused,
      );

      await playlists.start(room, film.id);
      final watching = (await playlists.current(room))!;
      final phil = container
          .read(fixtureStoreProvider)
          .members(room)
          .firstWhere((member) => member.id == Fx.phil);
      await container
          .read(sessionsRepositoryProvider)
          .confirmSession(
            roomId: room,
            workId: Fx.pancreas,
            cycleId: watching.cycleId,
            resumeOrdinal: watching.resume!,
            episodeIds: {fixtureEpisodeId(Fx.pancreas, 1)},
            attendeeMembershipIds: {phil.membershipId},
            key: 'film',
          );
      final over = (await playlists.current(room))!;
      expect((over.state, over.resume), (TitleState.finished, null));
      await playlists.start(room, haikyu.id);
      final now = (await playlists.current(room))!;
      expect((now.workId, now.resume), (Fx.haikyu, 6));
      expect(await waiting(), isEmpty, reason: 'the finished one has left');
    },
  );

  test('a title is moved after another one, or first', () async {
    final playlists = containerOn(DataSource.fixtures)
        .read(playlistRepositoryProvider);
    const room = Fx.lesCorbeaux;
    Future<List<String>> order() async => [
      for (final entry in await playlists.playlist(room)) entry.workId,
    ];
    final [haikyu, film] = await playlists.playlist(room);
    await playlists.move(room, film.id, afterId: null);
    expect(await order(), [Fx.pancreas, Fx.haikyu]);
    await playlists.move(room, film.id, afterId: haikyu.id);
    await playlists.move(room, film.id, afterId: haikyu.id);
    await playlists.move(room, film.id, afterId: film.id);
    expect(await order(), [Fx.haikyu, Fx.pancreas]);
    Matcher refused(PlaylistRefusal refusal) => throwsA(
      isA<PlaylistRefused>().having((e) => e.refusal, 'refusal', refusal),
    );
    await expectLater(
      playlists.move(room, film.id, afterId: 'gone'),
      refused(PlaylistRefusal.changed),
    );
    await expectLater(
      playlists.move(room, 'gone', afterId: 'gone'),
      refused(PlaylistRefusal.unavailable),
    );
  });
}
