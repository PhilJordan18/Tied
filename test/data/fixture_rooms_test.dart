import 'package:flutter_test/flutter_test.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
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
    expect(playlist.map((entry) => entry.titleId), [Fx.haikyu, Fx.pancreas]);
    expect(playlist.first.proposedBy, Fx.lina);
    expect(
      (await playlists.playlist(Fx.nousDeux)).single.titleId,
      Fx.eightySix,
    );

    await expectLater(
      rooms.room('fx-room-none'),
      throwsA(isA<DataNotFoundError>()),
    );
    await expectLater(
      playlists.playlist('fx-room-none'),
      throwsA(isA<DataNotFoundError>()),
    );
  });
}
