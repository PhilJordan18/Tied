import 'package:flutter_test/flutter_test.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/fixtures/fixture_providers.dart';
import 'package:tied/data/fixtures/fixture_repositories.dart';
import 'package:tied/data/fixtures/fixture_store.dart';
import 'package:tied/data/history_repository.dart';
import 'package:tied/data/repository_providers.dart';

import 'support.dart';

void main() {
  test('6–9 confirmed without Phil: the session is there, the room resumes at '
      '10, and only Phil has something to catch up', () async {
    final container = containerOn(DataSource.fixtures);
    final history = container.read(historyRepositoryProvider);
    expect(history, isA<FixtureHistoryRepository>());
    const room = Fx.lesCorbeaux;
    final playlists = container.read(playlistRepositoryProvider);
    final haikyu = (await playlists.playlist(room))
        .firstWhere((entry) => entry.workId == Fx.haikyu);
    await playlists.start(room, haikyu.id);
    final now = (await playlists.current(room))!;
    final members = container.read(fixtureStoreProvider).members(room);
    await container
        .read(sessionsRepositoryProvider)
        .confirmSession(
          roomId: room,
          workId: Fx.haikyu,
          cycleId: now.cycleId,
          resumeOrdinal: 6,
          episodeIds: {
            for (var n = 6; n <= 9; n++) fixtureEpisodeId(Fx.haikyu, n),
          },
          attendeeMembershipIds: {
            for (final member in members)
              if (member.id != Fx.phil) member.membershipId,
          },
          key: 'k',
        );
    final [last, first] = await history.sessions(room, before: null);
    expect(last.episodes, [6, 7, 8, 9]);
    expect(last.attended, isFalse);
    expect(last.others, ['Lina', 'Noah']);
    expect(first.attended, isTrue);
    expect(first.others, ['Lina', 'Noah']);
    expect(last.cycleId, now.cycleId);
    expect(await history.resume(last.cycleId), 10);
    expect(await history.toCatchUp(last.cycleId, memberId: Fx.phil), [
      6,
      7,
      8,
      9,
    ]);
    expect(await history.toCatchUp(last.cycleId, memberId: Fx.lina), isEmpty);
    expect((await history.works({Fx.haikyu, Fx.pancreas})), hasLength(2));
    expect(
      [for (final s in await history.sessions(room, before: last.id)) s.id],
      [first.id],
    );
    await expectLater(
      history.sessions(room, before: 'gone'),
      throwsA(
        isA<DataFailure>().having((e) => e.kind, 'kind', FailureKind.notFound),
      ),
    );
    expect(HistoryRepository.pageSize, 50);
  });
}
