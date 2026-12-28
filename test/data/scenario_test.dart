import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../support/confirm_numbers.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/fixtures/fixture_providers.dart';
import 'package:tied/data/library_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/sessions_repository.dart';
import 'package:tied/data/solo_repository.dart';

import 'support.dart';

/// The acceptance scenario of #1 replayed on the fixtures, step by step.
/// In the design Phil is the member who misses the session for 6–9.
void main() {
  late ProviderContainer container;
  late SessionsRepository sessions;
  late LibraryRepository library;

  const room = Fx.lesCorbeaux;
  const title = Fx.haikyu;

  setUp(() {
    container = containerOn(DataSource.fixtures);
    sessions = container.read(sessionsRepositoryProvider);
    library = container.read(libraryRepositoryProvider);
  });

  Future<Viewing> roomViewing(String member) async {
    final viewings = await library.viewings(member, titleId: title);
    return viewings.singleWhere((viewing) => viewing.context is RoomContext);
  }

  Future<Set<int>> toCatchUp(String member) async {
    final all = await sessions.catchUps(member);
    if (all.isEmpty) return const {};
    final entry = all.single;
    expect(entry.roomId, room);
    expect(entry.titleId, title);
    return entry.episodes;
  }

  Future<WatchSession> confirmSixToNine({String key = 'key-6-9'}) {
    return sessions.confirmNumbers(
      roomId: room,
      titleId: title,
      episodes: {6, 7, 8, 9},
      attendeeIds: {Fx.lina, Fx.noah},
      idempotencyKey: key,
    );
  }

  Future<void> confirmTenWithEveryone() {
    return sessions.confirmNumbers(
      roomId: room,
      titleId: title,
      episodes: {10},
      attendeeIds: {Fx.lina, Fx.noah, Fx.phil},
      idempotencyKey: 'key-10',
    );
  }

  test('S1 — three members each have individual progress 1–5 in one '
      'room', () async {
    for (final member in [Fx.lina, Fx.noah, Fx.phil]) {
      expect((await roomViewing(member)).watched, {1, 2, 3, 4, 5});
      expect(await toCatchUp(member), isEmpty);
    }
    expect(await sessions.resumeEpisode(roomId: room, titleId: title), 6);
  });

  test('S2 — two members confirm 6–9: one room session, and a viewing for '
      'each attendee', () async {
    final session = await confirmSixToNine();
    final recorded = await sessions.sessions(room, titleId: title);
    expect(recorded, hasLength(2));
    expect(recorded.last.id, session.id);
    expect(session.episodes, {6, 7, 8, 9});
    expect(session.attendeeIds, {Fx.lina, Fx.noah});
    for (final attendee in [Fx.lina, Fx.noah]) {
      expect((await roomViewing(attendee)).watched, {
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        8,
        9,
      });
    }
    expect((await roomViewing(Fx.phil)).watched, {1, 2, 3, 4, 5});
  });

  test('S2 — replaying the confirmation with the same key creates no '
      'duplicate', () async {
    final first = await confirmSixToNine();
    final replayed = await confirmSixToNine();
    expect(replayed.id, first.id);
    expect(await sessions.sessions(room, titleId: title), hasLength(2));
    expect(await library.viewings(Fx.lina, titleId: title), hasLength(1));
  });

  test('S3 — the room resumes at 10', () async {
    await confirmSixToNine();
    expect(await sessions.resumeEpisode(roomId: room, titleId: title), 10);
  });

  test('S4 — the absent member has a catch-up for 6–9, and it is not a '
      'rewatch reminder', () async {
    final remindersBefore = await library.rewatchReminders(Fx.phil);
    await confirmSixToNine();
    final catchUp = (await sessions.catchUps(Fx.phil)).single;
    expect(catchUp, isA<CatchUp>());
    expect(catchUp.episodes, {6, 7, 8, 9});
    expect(catchUp.ranges, [(first: 6, last: 9)]);
    expect(await toCatchUp(Fx.lina), isEmpty);
    expect(await toCatchUp(Fx.noah), isEmpty);
    // The gap created nothing on the rewatch side.
    final remindersAfter = await library.rewatchReminders(Fx.phil);
    expect(remindersAfter.length, remindersBefore.length);
    expect(
      remindersAfter.where((reminder) => reminder.titleId == title),
      isEmpty,
    );
  });

  test('S5 — attending the session for 10 records 10 and keeps the 6–9 '
      'gap', () async {
    await confirmSixToNine();
    await confirmTenWithEveryone();
    expect((await roomViewing(Fx.phil)).watched, {1, 2, 3, 4, 5, 10});
    expect(await toCatchUp(Fx.phil), {6, 7, 8, 9});
    expect(await sessions.resumeEpisode(roomId: room, titleId: title), 11);
  });

  test('S6 — 6 and 7 watched solo: the reminder becomes 8–9 and the room '
      'history is unchanged', () async {
    await confirmSixToNine();
    await confirmTenWithEveryone();
    final before = await sessions.sessions(room);
    final viewing = await library.recordSoloViewing(
      memberId: Fx.phil,
      roomId: room,
      titleId: title,
      episodes: {6, 7},
      idempotencyKey: 'solo-6-7',
    );
    expect(viewing.watched, {1, 2, 3, 4, 5, 6, 7, 10});
    expect(viewing.watchedSolo, {6, 7});
    final catchUp = (await sessions.catchUps(Fx.phil)).single;
    expect(catchUp.episodes, {8, 9});
    expect(catchUp.ranges, [(first: 8, last: 9)]);
    final after = await sessions.sessions(room);
    expect(after.map((session) => session.id), before.map((s) => s.id));
    expect(after.map((s) => s.episodes), before.map((s) => s.episodes));
    expect(after.map((s) => s.attendeeIds), before.map((s) => s.attendeeIds));
    expect(await sessions.resumeEpisode(roomId: room, titleId: title), 11);
    // Replaying the solo viewing changes nothing either.
    await library.recordSoloViewing(
      memberId: Fx.phil,
      roomId: room,
      titleId: title,
      episodes: {6, 7},
      idempotencyKey: 'solo-6-7',
    );
    expect(await toCatchUp(Fx.phil), {8, 9});
    expect(await library.viewings(Fx.phil, titleId: title), hasLength(2));
  });

  test('a gap is a set: with 6 and 8 watched solo, 7 and 9 remain, in two '
      'pieces', () async {
    await confirmSixToNine();
    await library.recordSoloViewing(
      memberId: Fx.phil,
      roomId: room,
      titleId: title,
      episodes: {6, 8},
      idempotencyKey: 'solo-6-8',
    );
    final catchUp = (await sessions.catchUps(Fx.phil)).single;
    expect(catchUp.episodes, {7, 9});
    expect(catchUp.ranges, [(first: 7, last: 7), (first: 9, last: 9)]);
  });

  test('S7 — an earlier complete viewing keeps its coverage and rating, '
      'apart from the room viewing, through the whole scenario', () async {
    Future<Viewing> earlier() async {
      final viewings = await library.viewings(Fx.phil, titleId: title);
      expect(viewings, hasLength(2));
      return viewings.firstWhere((viewing) => viewing.context is SoloContext);
    }

    final before = await earlier();
    expect(before.watched, hasLength(85));
    expect(before.rating, 9);
    await confirmSixToNine();
    await confirmTenWithEveryone();
    await library.recordSoloViewing(
      memberId: Fx.phil,
      roomId: room,
      titleId: title,
      episodes: {6, 7},
      idempotencyKey: 'solo-6-7',
    );
    final after = await earlier();
    expect(after.id, before.id);
    expect(after.watched, before.watched);
    expect(after.rating, 9);
    expect((await roomViewing(Fx.phil)).rating, isNull);
    // The earlier viewing covers 8 and 9, and still closes nothing.
    expect(await toCatchUp(Fx.phil), {8, 9});
  });

  test(
    'a rewatch reminder creates no viewing and is never a catch-up',
    () async {
      final reminder = (await library.rewatchReminders(Fx.phil)).single;
      expect(reminder, isA<RewatchReminder>());
      expect(reminder.titleId, Fx.eightySix);
      // Phil's only viewing of 86 is the one he finished in 2023.
      final viewings = await library.viewings(Fx.phil, titleId: Fx.eightySix);
      expect(viewings.single.context, isA<SoloContext>());
      await confirmSixToNine();
      final catchUps = await sessions.catchUps(Fx.phil);
      expect(catchUps.map((catchUp) => catchUp.titleId), [title]);
      expect(await library.rewatchReminders(Fx.lina), isEmpty);
    },
  );

  group('catching up from a gap (#24)', () {
    late SoloRepository solo;
    setUp(() => solo = container.read(soloRepositoryProvider));

    Future<SoloRecording> catchUp(CatchUp gap, Set<int> numbers, String key) =>
        solo.record(
          gap.titleId,
          episodeIds: {for (final n in numbers) gap.episodeIds[n]!},
          key: key,
          catchUpCycleId: gap.cycleId,
        );

    test('the #1 steps: 6 and 7 caught up against the room viewing leave '
        '8–9, then 9 leaves 8, then nothing', () async {
      await confirmSixToNine();
      await confirmTenWithEveryone();
      final gap = (await sessions.catchUps(Fx.phil)).single;
      expect(gap.cycleId, isNotEmpty);
      await catchUp(gap, {6, 7}, 'c-6-7');
      expect(await toCatchUp(Fx.phil), {8, 9});
      await catchUp(gap, {9}, 'c-9');
      expect(await toCatchUp(Fx.phil), {8});
      await catchUp(gap, {8}, 'c-8');
      expect(await sessions.catchUps(Fx.phil), isEmpty);
      expect(await sessions.resumeEpisode(roomId: room, titleId: title), 11);
    });

    test('6 and 8 leave 7 and 9, two pieces', () async {
      await confirmSixToNine();
      final gap = (await sessions.catchUps(Fx.phil)).single;
      await catchUp(gap, {6, 8}, 'c-6-8');
      final left = (await sessions.catchUps(Fx.phil)).single;
      expect(left.ranges, [(first: 7, last: 7), (first: 9, last: 9)]);
    });

    test('without the cycle, from a title, the gap stays', () async {
      await confirmSixToNine();
      final gap = (await sessions.catchUps(Fx.phil)).single;
      await solo.record(
        title,
        episodeIds: {gap.episodeIds[6]!, gap.episodeIds[7]!},
        key: 'alone-6-7',
      );
      expect(await toCatchUp(Fx.phil), {6, 7, 8, 9});
    });

    test('the same title in two rooms: only the gap opened shrinks', () async {
      await confirmSixToNine();
      await sessions.confirmNumbers(
        roomId: Fx.nousDeux,
        titleId: title,
        episodes: {1, 2},
        attendeeIds: {Fx.lina},
        idempotencyKey: 'nous-deux-1-2',
      );
      final gaps = await sessions.catchUps(Fx.phil);
      expect(gaps.map((g) => g.roomId).toSet(), {room, Fx.nousDeux});
      expect(gaps.map((g) => g.cycleId).toSet(), hasLength(2));
      await catchUp(gaps.firstWhere((g) => g.roomId == room), {6, 7}, 'c');
      final after = {
        for (final g in await sessions.catchUps(Fx.phil)) g.roomId: g.episodes,
      };
      expect(after, {
        room: {8, 9},
        Fx.nousDeux: {1, 2},
      });
    });

    test('sent again with the same key: nothing more; another selection '
        'with it is refused', () async {
      await confirmSixToNine();
      final gap = (await sessions.catchUps(Fx.phil)).single;
      final first = await catchUp(gap, {6}, 'same');
      final again = await catchUp(gap, {6}, 'same');
      expect(again.added, first.added);
      await expectLater(
        catchUp(gap, {7}, 'same'),
        throwsA(
          isA<DataFailure>().having((e) => e.kind, 'kind', FailureKind.refused),
        ),
      );
      await expectLater(
        solo.record(title, episodeIds: {gap.episodeIds[6]!}, key: 'same'),
        throwsA(
          isA<DataFailure>().having((e) => e.kind, 'kind', FailureKind.refused),
        ),
        reason: 'the same key without its cycle, as request_key_conflict',
      );
      expect(await toCatchUp(Fx.phil), {7, 8, 9});
    });

    test('the same key for the gap of another room is refused', () async {
      await confirmSixToNine();
      await sessions.confirmNumbers(
        roomId: Fx.nousDeux,
        titleId: title,
        episodes: {1, 2},
        attendeeIds: {Fx.lina},
        idempotencyKey: 'nous-deux-1-2',
      );
      final gaps = await sessions.catchUps(Fx.phil);
      final here = gaps.firstWhere((g) => g.roomId == room);
      final there = gaps.firstWhere((g) => g.roomId == Fx.nousDeux);
      await catchUp(here, {6}, 'same');
      await expectLater(
        catchUp(there, {1}, 'same'),
        throwsA(
          isA<DataFailure>().having((e) => e.kind, 'kind', FailureKind.refused),
        ),
      );
      expect(
        (await sessions.catchUps(Fx.phil))
            .firstWhere((g) => g.roomId == Fx.nousDeux)
            .episodes,
        {1, 2},
      );
    });

    test('no longer in the room: room_unavailable, nothing recorded', () async {
      await confirmSixToNine();
      final gap = (await sessions.catchUps(Fx.phil)).single;
      final store = container.read(fixtureStoreProvider);
      final me = store
          .members(room)
          .firstWhere((m) => m.id == Fx.phil)
          .membershipId;
      store.removeMember(room, me);
      await expectLater(
        catchUp(gap, {6}, 'gone'),
        throwsA(
          isA<DataFailure>()
              .having((e) => e.kind, 'kind', FailureKind.notFound)
              .having(isRoomUnavailable, 'room unavailable', isTrue),
        ),
      );
      expect(
        store.roomViewing(Fx.phil, room, title)?.watched ?? const {},
        isNot(contains(6)),
      );
    });
  });

  group('refused writes change nothing', () {
    Future<void> expectRefused(Future<Object?> write) async {
      // A rule says no, whichever: the server's own refusals included (#47).
      await expectLater(
        write,
        throwsA(
          isA<DataFailure>().having((f) => f.kind, 'kind', FailureKind.refused),
        ),
      );
      expect(await sessions.sessions(room), hasLength(1));
      expect((await roomViewing(Fx.phil)).watched, {1, 2, 3, 4, 5});
    }

    test('an attendee who is not a member of the room', () async {
      await expectRefused(
        sessions.confirmNumbers(
          roomId: Fx.nousDeux,
          titleId: title,
          episodes: {1},
          attendeeIds: {Fx.phil, Fx.noah},
          idempotencyKey: 'k',
        ),
      );
      expect(await sessions.sessions(Fx.nousDeux), isEmpty);
    });

    test('no attendee, no episode, or an episode outside the title', () async {
      await expectRefused(
        sessions.confirmNumbers(
          roomId: room,
          titleId: title,
          episodes: {6},
          attendeeIds: {},
          idempotencyKey: 'k1',
        ),
      );
      await expectRefused(
        sessions.confirmNumbers(
          roomId: room,
          titleId: title,
          episodes: {},
          attendeeIds: {Fx.lina},
          idempotencyKey: 'k2',
        ),
      );
      await expectRefused(
        sessions.confirmNumbers(
          roomId: room,
          titleId: title,
          episodes: {85, 86},
          attendeeIds: {Fx.lina},
          idempotencyKey: 'k3',
        ),
      );
    });

    test('a solo viewing by someone outside the room', () async {
      await expectRefused(
        library.recordSoloViewing(
          memberId: Fx.noah,
          roomId: Fx.nousDeux,
          titleId: title,
          episodes: {6},
          idempotencyKey: 'k4',
        ),
      );
      expect(
        const InvalidDataRequestError('x').toString(),
        'InvalidDataRequestError: x',
      );
    });

    test('an unknown room or title', () async {
      await expectLater(
        sessions.confirmNumbers(
          roomId: 'fx-room-none',
          titleId: title,
          episodes: {6},
          attendeeIds: {Fx.lina},
          idempotencyKey: 'k5',
        ),
        throwsA(isA<DataNotFoundError>()),
      );
      await expectLater(
        sessions.resumeEpisode(roomId: room, titleId: 'fx-title-none'),
        throwsA(isA<DataNotFoundError>()),
      );
    });
  });

  test('a member who starts a title in a room session gets a new room '
      'viewing; a film the room finished has no resume point', () async {
    await sessions.confirmNumbers(
      roomId: Fx.nousDeux,
      titleId: Fx.pancreas,
      episodes: {1},
      attendeeIds: {Fx.phil, Fx.lina},
      idempotencyKey: 'film',
    );
    final viewing = (await library.viewings(
      Fx.lina,
      titleId: Fx.pancreas,
    )).single;
    expect(viewing.context, isA<RoomContext>());
    expect(viewing.watched, {1});
    expect(
      await sessions.resumeEpisode(roomId: Fx.nousDeux, titleId: Fx.pancreas),
      isNull,
    );
  });
}
