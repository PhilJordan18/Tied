import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/data/archive_repository.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/fixtures/fixture_providers.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';

import 'support.dart';

Matcher _refuses(ArchiveRefusal refusal) =>
    throwsA(isA<ArchiveRefused>().having((e) => e.refusal, 'refusal', refusal));

/// Phil runs « Nous deux », with Lina. Lina runs « Les Corbeaux », with Noah
/// and Phil.
void main() {
  late ProviderContainer container;
  late ArchiveRepository archive;
  late RoomsRepository rooms;

  setUp(() {
    container = containerOn(DataSource.fixtures);
    archive = container.read(archiveRepositoryProvider);
    rooms = container.read(roomsRepositoryProvider);
  });

  Future<String> admission(String roomId, String memberId) async =>
      (await rooms.members(roomId))
          .firstWhere((one) => one.id == memberId)
          .membershipId;

  Future<bool> archived(String roomId) async =>
      (await rooms.room(roomId)).archived;

  test('asks once, cancels, then asks again with another key', () async {
    final phil = await admission(Fx.nousDeux, Fx.phil);
    expect(await archive.latest(Fx.nousDeux), isNull);
    await archive.ask(Fx.nousDeux, phil, requestKey: 'k1');
    await archive.ask(Fx.nousDeux, phil, requestKey: 'k1');
    final asked = (await archive.latest(Fx.nousDeux))!;
    expect(
      (asked.state, asked.mine, asked.askedBy, asked.agreedBy),
      (ArchiveState.waiting, true, 'Phil', null),
    );
    await expectLater(
      archive.ask(Fx.nousDeux, phil, requestKey: 'k2'),
      _refuses(ArchiveRefusal.alreadyAsked),
    );
    await expectLater(
      archive.answer(asked.id, accept: true),
      throwsA(isA<DataNotFoundError>()),
    );

    await archive.cancel(asked.id);
    await archive.cancel(asked.id);
    // The old key is the old request: nothing is asked again.
    await archive.ask(Fx.nousDeux, phil, requestKey: 'k1');
    expect((await archive.latest(Fx.nousDeux))!.state, ArchiveState.cancelled);
    await archive.ask(Fx.nousDeux, phil, requestKey: 'k2');
    expect((await archive.latest(Fx.nousDeux))!.state, ArchiveState.waiting);
    expect(await archived(Fx.nousDeux), isFalse);
  });

  test('a member who does not run the room cannot ask', () async {
    await expectLater(
      archive.ask(
        Fx.lesCorbeaux,
        await admission(Fx.lesCorbeaux, Fx.phil),
        requestKey: 'k',
      ),
      throwsA(isA<DataNotFoundError>()),
    );
    expect(await archive.latest(Fx.lesCorbeaux), isNull);
  });

  test('a member agrees: the room is archived, with both names', () async {
    final store = container.read(fixtureStoreProvider);
    final lina = await admission(Fx.lesCorbeaux, Fx.lina);
    store.askToArchive(Fx.lesCorbeaux, lina, 'k');
    final asked = (await archive.latest(Fx.lesCorbeaux))!;
    expect((asked.mine, asked.askedBy), (false, 'Lina'));
    await expectLater(
      archive.cancel(asked.id),
      throwsA(isA<DataNotFoundError>()),
    );

    await archive.answer(asked.id, accept: true);
    await archive.answer(asked.id, accept: true);
    final over = (await archive.latest(Fx.lesCorbeaux))!;
    expect(
      (over.state, over.agreedBy, over.agreedByMe),
      (ArchiveState.agreed, 'Phil', true),
    );
    expect(await archived(Fx.lesCorbeaux), isTrue);
    expect(await rooms.members(Fx.lesCorbeaux), hasLength(3));
    await expectLater(
      archive.answer(asked.id, accept: false),
      _refuses(ArchiveRefusal.requestOver),
    );
  });

  test('a refusal leaves the room as it was, and names nobody', () async {
    final store = container.read(fixtureStoreProvider);
    final phil = await admission(Fx.nousDeux, Fx.phil);
    await archive.ask(Fx.nousDeux, phil, requestKey: 'k');
    final asked = (await archive.latest(Fx.nousDeux))!;
    store.answerArchive(asked.id, accept: false, by: Fx.lina);
    final over = (await archive.latest(Fx.nousDeux))!;
    expect(
      (over.state, over.agreedBy, over.agreedByMe),
      (ArchiveState.refused, null, false),
    );
    expect(await archived(Fx.nousDeux), isFalse);
    await expectLater(
      archive.cancel(asked.id),
      _refuses(ArchiveRefusal.requestOver),
    );
  });

  test('nobody left to answer ends the request; alone, the room is archived '
      'at once and still read', () async {
    final phil = await admission(Fx.nousDeux, Fx.phil);
    await expectLater(
      archive.archiveAlone(Fx.nousDeux, phil),
      _refuses(ArchiveRefusal.membersRemain),
    );
    await archive.ask(Fx.nousDeux, phil, requestKey: 'k');
    await rooms.remove(Fx.nousDeux, await admission(Fx.nousDeux, Fx.lina));
    expect((await archive.latest(Fx.nousDeux))!.state, ArchiveState.cancelled);
    await expectLater(
      archive.ask(Fx.nousDeux, phil, requestKey: 'k2'),
      _refuses(ArchiveRefusal.nobodyToAnswer),
    );

    await archive.archiveAlone(Fx.nousDeux, phil);
    await archive.archiveAlone(Fx.nousDeux, phil);
    expect(
      [
        for (final room in await rooms.rooms(Fx.phil))
          if (room.archived) room.id,
      ],
      [Fx.nousDeux],
    );
    // The old request is still the latest one: nobody agreed to anything.
    final old = (await archive.latest(Fx.nousDeux))!;
    expect((old.state, old.agreedBy), (ArchiveState.cancelled, null));
    await expectLater(
      archive.ask(Fx.nousDeux, phil, requestKey: 'k3'),
      _refuses(ArchiveRefusal.archived),
    );
  });

  test('whoever asked hands the room over: the request ends', () async {
    final store = container.read(fixtureStoreProvider);
    final lina = await admission(Fx.lesCorbeaux, Fx.lina);
    store.askToArchive(Fx.lesCorbeaux, lina, 'k');
    await rooms.handOver(
      Fx.lesCorbeaux,
      lina,
      await admission(Fx.lesCorbeaux, Fx.noah),
    );
    expect(
      (await archive.latest(Fx.lesCorbeaux))!.state,
      ArchiveState.cancelled,
    );
  });

  test('another departure leaves the request waiting', () async {
    final store = container.read(fixtureStoreProvider);
    final lina = await admission(Fx.lesCorbeaux, Fx.lina);
    store.askToArchive(Fx.lesCorbeaux, lina, 'k');
    await rooms.leave(Fx.lesCorbeaux, await admission(Fx.lesCorbeaux, Fx.noah));
    expect((await archive.latest(Fx.lesCorbeaux))!.state, ArchiveState.waiting);
  });

  test('anyone leaves an archive, whoever ran it first: nobody takes over, the '
      'others still read it (#61)', () async {
    final store = container.read(fixtureStoreProvider);
    final lina = await admission(Fx.lesCorbeaux, Fx.lina);
    final noah = await admission(Fx.lesCorbeaux, Fx.noah);
    store.askToArchive(Fx.lesCorbeaux, lina, 'k');
    await archive.answer(
      (await archive.latest(Fx.lesCorbeaux))!.id,
      accept: true,
    );
    final since = (await rooms.room(Fx.lesCorbeaux)).archivedAt;
    expect(since, isNotNull);
    final archivedOnly = throwsA(
      isA<LeaveRefused>().having(
        (e) => e.refusal,
        'refusal',
        LeaveRefusal.archived,
      ),
    );
    await expectLater(rooms.handOver(Fx.lesCorbeaux, lina, noah), archivedOnly);
    await expectLater(rooms.close(Fx.lesCorbeaux, lina), archivedOnly);

    await rooms.leave(Fx.lesCorbeaux, lina);
    await rooms.leave(Fx.lesCorbeaux, lina);
    expect(
      [
        for (final one in await rooms.members(Fx.lesCorbeaux))
          (one.id, one.role),
      ],
      unorderedEquals([
        (Fx.noah, MemberRole.member),
        (Fx.phil, MemberRole.member),
      ]),
    );
    expect((await rooms.room(Fx.lesCorbeaux)).archivedAt, since);
    expect((await archive.latest(Fx.lesCorbeaux))!.state, ArchiveState.agreed);

    await rooms.leave(Fx.lesCorbeaux, await admission(Fx.lesCorbeaux, Fx.phil));
    expect(
      (await rooms.rooms(Fx.phil)).map((room) => room.id),
      isNot(contains(Fx.lesCorbeaux)),
    );
  });
}
