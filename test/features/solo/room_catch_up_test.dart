import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/data/fixtures/fixture_providers.dart';
import 'package:tied/data/fixtures/fixture_repositories.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/sessions_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../rooms/playlist_support.dart';
import '../rooms/support.dart';
import 'solo_support.dart';

/// The fixtures, with the gaps the test sets.
class _Gaps extends FixtureSessionsRepository {
  _Gaps(super.store, this.gaps);

  final List<CatchUp> gaps;

  @override
  Future<List<CatchUp>> catchUps(String memberId) async => gaps;
}

/// On the room's page, the gap and Rattraper (#24).
void main() {
  setUpAll(loadTiedFonts);

  Future<void> open(WidgetTester tester, List<CatchUp> gaps) async {
    final server = FakeServer()..addRoom('r1', 'Les Corbeaux');
    final playlists = FakePlaylists()..play('r1', 'z', resume: 8);
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '/rooms/r1',
      session: MemorySessionGate(server.viewer),
      size: const Size(390, 1400),
      overrides: [
        roomsRepositoryProvider.overrideWithValue(server),
        invitationsRepositoryProvider.overrideWithValue(server),
        joinRequestsRepositoryProvider.overrideWithValue(server),
        playlistRepositoryProvider.overrideWithValue(playlists),
        workRepositoryProvider.overrideWithValue(playlists),
        playlistShownProvider.overrideWithValue(true),
        roomTitlesAvailableProvider.overrideWithValue(false),
        sessionsRepositoryProvider.overrideWith(
          (ref) => _Gaps(ref.watch(fixtureStoreProvider), gaps),
        ),
      ],
    );
  }

  final button = find.byKey(const ValueKey('room-catch-up'));

  testWidgets('a gap of the title in progress: its line and its button', (
    tester,
  ) async {
    await open(tester, [
      gap('r1', [6, 7], work: 'z'),
      gap('r2', [3], work: 'z'),
    ]);
    expect(find.text('Pour toi · 6 à 7 à rattraper'), findsOneWidget);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(location(tester), AppPaths.catchUp('r1', 'cycle-r1'));
  });

  testWidgets('a gap of another room or title: nothing', (tester) async {
    await open(tester, [
      gap('r2', [3], work: 'z'),
      gap('r1', [2], work: 'another'),
    ]);
    expect(button, findsNothing);
    expect(find.textContaining('à rattraper'), findsNothing);
  });
}
