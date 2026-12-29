import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/data/corrections_repository.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/fixtures/fixture_providers.dart';
import 'package:tied/data/fixtures/fixture_store.dart' show fixtureEpisodeId;
import 'package:tied/data/history_repository.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/sessions_repository.dart';

import '../support/confirm_numbers.dart';
import 'support.dart';

/// The rules Philippe decided for #51, on the fixtures: Les Corbeaux watched
/// Haikyu 1–5 together (fx-session-1).
void main() {
  late ProviderContainer container;
  late CorrectionsRepository corrections;
  late SessionsRepository sessions;
  late HistoryRepository history;

  const room = Fx.lesCorbeaux;
  const title = Fx.haikyu;
  const first = 'fx-session-1';
  String admission(String member) => 'fx-membership-$room-$member-0';
  Set<String> ep(Iterable<int> ns) => {
    for (final n in ns) fixtureEpisodeId(title, n),
  };

  setUp(() {
    container = containerOn(DataSource.fixtures);
    corrections = container.read(correctionsRepositoryProvider);
    sessions = container.read(sessionsRepositoryProvider);
    history = container.read(historyRepositoryProvider);
  });

  Future<Set<int>> gap(String member) async => {
    for (final c in await sessions.catchUps(member))
      if (c.roomId == room && c.titleId == title) ...c.episodes,
  };

  Future<PastSession> past(String id) async => (await history.sessions(
    room,
    before: null,
  )).firstWhere((s) => s.id == id);

  test(
    'Noah taken out: the announcement is what the correction does',
    () async {
      final preview = await corrections.preview(
        sessionId: first,
        episodeIds: ep([1, 2, 3, 4, 5]),
        attendeeMembershipIds: {admission(Fx.lina), admission(Fx.phil)},
        expectedRevision: 1,
      );
      // The preview keeps nothing.
      expect(await gap(Fx.noah), isEmpty);
      expect((await past(first)).revision, 1);

      final done = await corrections.correct(
        sessionId: first,
        episodeIds: ep([1, 2, 3, 4, 5]),
        attendeeMembershipIds: {admission(Fx.lina), admission(Fx.phil)},
        expectedRevision: 1,
        key: 'c1',
      );
      expect((done.revision, done.alreadyRecorded), (2, false));
      expect(preview.gaps.single.name, 'Noah');
      expect(preview.gaps.single.entering.toSet(), await gap(Fx.noah));
      expect(await gap(Fx.noah), {1, 2, 3, 4, 5});

      final session = await past(first);
      expect((session.corrections, session.correctedBy), (1, 'Phil'));
      expect(session.others, ['Lina']);
      expect(session.previousOthers, ['Lina', 'Noah']);
      expect(session.previousEpisodes, isNull);
      final [trace] = await corrections.corrections(first);
      expect(trace.revision, 2);
      expect(trace.othersAfter, ['Lina']);
      expect(trace.episodesBefore, isNull);
    },
  );

  test('a hole in the middle: the room still resumes after it', () async {
    await sessions.confirmNumbers(
      roomId: room,
      titleId: title,
      episodes: {6, 7, 8, 9},
      attendeeIds: {Fx.lina, Fx.noah, Fx.phil},
      idempotencyKey: 'k-6-9',
    );
    await corrections.correct(
      sessionId: first,
      episodeIds: ep([1, 2, 3, 4]),
      attendeeMembershipIds: {
        admission(Fx.lina),
        admission(Fx.noah),
        admission(Fx.phil),
      },
      expectedRevision: 1,
      key: 'c-hole',
    );
    expect(await sessions.resumeEpisode(roomId: room, titleId: title), 10);
    for (final member in [Fx.lina, Fx.noah, Fx.phil]) {
      expect(await gap(member), isNot(contains(5)));
    }
  });

  test('the same key again: the session as it is, nothing more', () async {
    Future<CorrectedSession> send(Set<int> episodes, int revision) =>
        corrections.correct(
          sessionId: first,
          episodeIds: ep(episodes),
          attendeeMembershipIds: {admission(Fx.lina), admission(Fx.phil)},
          expectedRevision: revision,
          key: 'same',
        );
    await send({1, 2, 3, 4, 5}, 1);
    final again = await send({1, 2, 3, 4, 5}, 1);
    expect((again.revision, again.alreadyRecorded), (2, true));
    await expectLater(
      send({1, 2}, 1),
      throwsA(
        isA<CorrectionRefused>().having(
          (e) => e.refusal,
          'refusal',
          CorrectionRefusal.keyConflict,
        ),
      ),
    );
  });

  test('corrected meanwhile: refused, nothing changes', () async {
    await expectLater(
      corrections.correct(
        sessionId: first,
        episodeIds: ep([1, 2, 3]),
        attendeeMembershipIds: {admission(Fx.phil)},
        expectedRevision: 2,
        key: 'late',
      ),
      throwsA(
        isA<CorrectionRefused>().having(
          (e) => e.refusal,
          'refusal',
          CorrectionRefusal.changed,
        ),
      ),
    );
    expect((await past(first)).episodes, [1, 2, 3, 4, 5]);
  });

  test(
    'someone who left stays in the session, their viewing untouched',
    () async {
      container
          .read(fixtureStoreProvider)
          .removeMember(room, admission(Fx.noah));
      await corrections.correct(
        sessionId: first,
        episodeIds: ep([1, 2, 3]),
        attendeeMembershipIds: {admission(Fx.lina), admission(Fx.phil)},
        expectedRevision: 1,
        key: 'c-left',
      );
      final session = await past(first);
      expect(session.former, ['Noah']);
      expect(session.attendeeIds.toSet(), {
        admission(Fx.lina),
        admission(Fx.phil),
      });
      final noah = container
          .read(fixtureStoreProvider)
          .roomViewing(Fx.noah, room, title);
      expect(noah?.watched, {1, 2, 3, 4, 5});
    },
  );

  test('nothing changed: no revision, no trace', () async {
    await corrections.correct(
      sessionId: first,
      episodeIds: ep([1, 2, 3, 4, 5]),
      attendeeMembershipIds: {
        admission(Fx.lina),
        admission(Fx.noah),
        admission(Fx.phil),
      },
      expectedRevision: 1,
      key: 'same-values',
    );
    expect((await past(first)).revision, 1);
    expect(await corrections.corrections(first), isEmpty);
  });
  test(
    'a session Phil missed, in a room he did not create: not found',
    () async {
      final missed = await sessions.confirmNumbers(
        roomId: room,
        titleId: title,
        episodes: {6},
        attendeeIds: {Fx.lina, Fx.noah},
        idempotencyKey: 'k-6',
      );
      expect((await past(missed.id)).canCorrect, isFalse);
      await expectLater(
        corrections.correct(
          sessionId: missed.id,
          episodeIds: ep([6, 7]),
          attendeeMembershipIds: {admission(Fx.lina), admission(Fx.noah)},
          expectedRevision: 1,
          key: 'not-mine',
        ),
        throwsA(
          isA<DataFailure>().having(
            (e) => e.kind,
            'kind',
            FailureKind.notFound,
          ),
        ),
      );
    },
  );

  test('a key belongs to its session: the same one elsewhere is new', () async {
    final second = await sessions.confirmNumbers(
      roomId: room,
      titleId: title,
      episodes: {6},
      attendeeIds: {Fx.lina, Fx.phil},
      idempotencyKey: 'k-6b',
    );
    for (final (id, eps) in [
      (first, [1, 2, 3, 4]),
      (second.id, [6, 7]),
    ]) {
      final done = await corrections.correct(
        sessionId: id,
        episodeIds: ep(eps),
        attendeeMembershipIds: {admission(Fx.lina), admission(Fx.phil)},
        expectedRevision: 1,
        key: 'shared',
      );
      expect((done.revision, done.alreadyRecorded), (2, false));
    }
  });
  test('an episode caught up alone stays seen after a correction', () async {
    final store = container.read(fixtureStoreProvider);
    // Noah missed 6 with the room and caught it up alone.
    await sessions.confirmNumbers(
      roomId: room,
      titleId: title,
      episodes: {6},
      attendeeIds: {Fx.lina, Fx.phil},
      idempotencyKey: 'k-6',
    );
    store.recordSoloViewing(
      memberId: Fx.noah,
      roomId: room,
      titleId: title,
      episodes: {6},
      idempotencyKey: 'solo-6',
    );
    await corrections.correct(
      sessionId: first,
      episodeIds: ep([1, 2, 3, 4, 5]),
      attendeeMembershipIds: {admission(Fx.lina), admission(Fx.phil)},
      expectedRevision: 1,
      key: 'noah-out',
    );
    expect(store.roomViewing(Fx.noah, room, title)?.watched, {6});
  });

  test('the creator, absent that evening, may correct', () async {
    // Phil created Nous deux; Lina watched alone.
    final alone = await sessions.confirmNumbers(
      roomId: Fx.nousDeux,
      titleId: title,
      episodes: {1},
      attendeeIds: {Fx.lina},
      idempotencyKey: 'k-lina',
    );
    final before = (await history.sessions(
      Fx.nousDeux,
      before: null,
    )).firstWhere((s) => s.id == alone.id);
    expect(before.canCorrect, isTrue);
    final done = await corrections.correct(
      sessionId: alone.id,
      episodeIds: ep([1, 2]),
      attendeeMembershipIds: {'fx-membership-${Fx.nousDeux}-${Fx.lina}-0'},
      expectedRevision: 1,
      key: 'creator',
    );
    expect(done.revision, 2);
  });

  test(
    'an archived room: canCorrect is false, and the correction refused',
    () async {
      final store = container.read(fixtureStoreProvider);
      final i = store.rooms.indexWhere((r) => r.room.id == room);
      final entry = store.rooms[i];
      store.rooms[i] = (
        room: Room(
          id: room,
          name: entry.room.name,
          archivedAt: DateTime.utc(2026, 12, 29),
        ),
        memberIds: entry.memberIds,
        since: entry.since,
      );
      expect((await past(first)).canCorrect, isFalse);
      await expectLater(
        corrections.correct(
          sessionId: first,
          episodeIds: ep([1, 2, 3]),
          attendeeMembershipIds: {admission(Fx.phil)},
          expectedRevision: 1,
          key: 'archived',
        ),
        throwsA(
          isA<CorrectionRefused>().having(
            (e) => e.refusal,
            'refusal',
            CorrectionRefusal.archived,
          ),
        ),
      );
    },
  );

  test(
    'the preview puts the viewings back too, not only the sessions',
    () async {
      final store = container.read(fixtureStoreProvider);
      final watched = {
        for (final m in [Fx.lina, Fx.noah, Fx.phil])
          m: store.roomViewing(m, room, title)?.watched,
      };
      await corrections.preview(
        sessionId: first,
        episodeIds: ep([1, 2]),
        attendeeMembershipIds: {admission(Fx.phil)},
        expectedRevision: 1,
      );
      for (final m in [Fx.lina, Fx.noah, Fx.phil]) {
        expect(store.roomViewing(m, room, title)?.watched, watched[m]);
      }
    },
  );
}
