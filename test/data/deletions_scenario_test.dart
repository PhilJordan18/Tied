import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/data/corrections_repository.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/deletions_repository.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/fixtures/fixture_providers.dart';
import 'package:tied/data/fixtures/fixture_store.dart';
import 'package:tied/data/history_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/data/sessions_repository.dart';

import '../support/confirm_numbers.dart';
import 'support.dart';

/// The rules of #256 on the fixtures: Les Corbeaux watched Haikyu 1–5 with
/// Lina, Noah and Phil (fx-session-1).
void main() {
  late ProviderContainer container;
  late DeletionsRepository deletions;
  late SessionsRepository sessions;
  late HistoryRepository history;
  late FixtureStore store;

  const room = Fx.lesCorbeaux;
  const title = Fx.haikyu;
  const first = 'fx-session-1';
  String admission(String member) => 'fx-membership-$room-$member-0';

  setUp(() {
    container = containerOn(DataSource.fixtures);
    deletions = container.read(deletionsRepositoryProvider);
    sessions = container.read(sessionsRepositoryProvider);
    history = container.read(historyRepositoryProvider);
    store = container.read(fixtureStoreProvider);
  });

  Future<List<String>> shown() async => [
    for (final s in await history.sessions(room, before: null)) s.id,
  ];
  Set<int> watched(String member) => {
    ...?store.roomViewing(member, room, title)?.watched,
  };

  test('the preview keeps nothing, and says what the deletion does', () async {
    final preview = await deletions.preview(
      sessionId: first,
      expectedRevision: 1,
    );
    expect(await shown(), contains(first));
    expect(preview.wasOnlySession, store.sessionsOf(room, title).length == 1);
    final done = await deletions.delete(sessionId: first, expectedRevision: 1);
    expect(done.alreadyDeleted, isFalse);
    expect(done.resumeOrdinal, preview.resumeAfter);
    expect(await shown(), isNot(contains(first)));
    for (final change in preview.people) {
      final member = store
          .members(room)
          .firstWhere((m) => m.membershipId == change.membershipId);
      expect(watched(member.id).intersection({...change.removed}), isEmpty);
    }
  });

  test('deleted again: already deleted, and listed once with who', () async {
    await deletions.delete(sessionId: first, expectedRevision: 1);
    final again = await deletions.delete(sessionId: first, expectedRevision: 1);
    expect(again.alreadyDeleted, isTrue);
    final listed = await deletions.deleted(room);
    expect(listed.single.id, first);
    expect(listed.single.deletedBy, 'Phil');
    expect(listed.single.episodes, [1, 2, 3, 4, 5]);
    expect(listed.single.attended, isTrue);
    expect(listed.single.others, ['Lina', 'Noah']);
  });

  test('what another session showed is given back', () async {
    await sessions.confirmNumbers(
      roomId: room,
      titleId: title,
      episodes: {1, 2},
      attendeeIds: {Fx.lina, Fx.noah, Fx.phil},
      idempotencyKey: 'again-1-2',
    );
    final preview = await deletions.preview(
      sessionId: first,
      expectedRevision: 1,
    );
    final lina = preview.people.firstWhere(
      (c) => c.membershipId == admission(Fx.lina),
    );
    expect(lina.removed, [3, 4, 5]);
    await deletions.delete(sessionId: first, expectedRevision: 1);
    expect(watched(Fx.lina), containsAll([1, 2]));
    expect(watched(Fx.lina), isNot(contains(3)));
  });

  test(
    'someone who left keeps their viewing, and is among the former',
    () async {
      final before = watched(Fx.noah);
      store.leaveRoom(room, admission(Fx.noah));
      await deletions.delete(sessionId: first, expectedRevision: 1);
      expect(watched(Fx.noah), before);
      final listed = (await deletions.deleted(room)).single;
      expect(listed.former, ['Noah']);
      expect(listed.others, contains('Noah'));
    },
  );

  test('refusals in the server\'s order', () async {
    await expectLater(
      deletions.delete(sessionId: first, expectedRevision: 2),
      throwsA(
        isA<DeletionRefused>().having(
          (e) => e.refusal,
          'refusal',
          DeletionRefusal.changed,
        ),
      ),
    );
    await deletions.delete(sessionId: first, expectedRevision: 1);
    await expectLater(
      deletions.preview(sessionId: first, expectedRevision: 1),
      throwsA(
        isA<DeletionRefused>().having(
          (e) => e.refusal,
          'refusal',
          DeletionRefusal.deleted,
        ),
      ),
    );
    await expectLater(
      container
          .read(correctionsRepositoryProvider)
          .preview(
            sessionId: first,
            episodeIds: const {},
            attendeeMembershipIds: const {},
            expectedRevision: 2,
          ),
      throwsA(
        isA<CorrectionRefused>().having(
          (e) => e.refusal,
          'refusal',
          CorrectionRefusal.deleted,
        ),
      ),
    );
  });

  test('an archived room refuses', () async {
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
    await expectLater(
      deletions.delete(sessionId: first, expectedRevision: 1),
      throwsA(
        isA<DeletionRefused>().having(
          (e) => e.refusal,
          'refusal',
          DeletionRefusal.archived,
        ),
      ),
    );
  });

  test('an evening sent again after its deletion is not saved again', () async {
    final saved = await sessions.confirmNumbers(
      roomId: room,
      titleId: title,
      episodes: {6},
      attendeeIds: {Fx.phil},
      idempotencyKey: 'evening',
    );
    await deletions.delete(sessionId: saved.id, expectedRevision: 1);
    final count = store.sessions.length;
    final deleted = throwsA(
      isA<SessionRefused>().having(
        (e) => e.refusal,
        'refusal',
        SessionRefusal.deleted,
      ),
    );
    await expectLater(
      sessions.confirmNumbers(
        roomId: room,
        titleId: title,
        episodes: {6},
        attendeeIds: {Fx.phil},
        idempotencyKey: 'evening',
      ),
      deleted,
    );
    await expectLater(
      sessions.confirmation(roomId: room, key: 'evening'),
      deleted,
    );
    expect(store.sessions.length, count);
  });

  test(
    'someone not of the session, nor its creator, is not told more',
    () async {
      final noahs = await sessions.confirmNumbers(
        roomId: room,
        titleId: title,
        episodes: {6},
        attendeeIds: {Fx.noah},
        idempotencyKey: 'noah',
      );
      await expectLater(
        deletions.delete(sessionId: noahs.id, expectedRevision: 1),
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
}
