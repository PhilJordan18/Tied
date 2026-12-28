import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/data/fixtures/fixture_data.dart' show Fx;
import 'package:tied/data/fixtures/fixture_providers.dart';
import 'package:tied/data/fixtures/fixture_repositories.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/sessions_repository.dart';
import 'package:tied/features/language/app_language.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import 'solo_support.dart';

/// The room of the fixtures, with the gaps the test sets.
class _Gaps extends FixtureSessionsRepository {
  _Gaps(super.store, this.gaps);

  final List<CatchUp> gaps;

  @override
  Future<List<CatchUp>> catchUps(String memberId) async => gaps;
}

/// On the room's page, the gap and Rattraper (#24).
void main() {
  setUpAll(loadTiedFonts);

  Future<void> open(WidgetTester tester, List<CatchUp> gaps) => pumpApp(
    tester,
    language: AppLanguage.fr,
    location: AppPaths.room(Fx.lesCorbeaux),
    overrides: [
      playlistShownProvider.overrideWithValue(true),
      sessionsRepositoryProvider.overrideWith(
        (ref) => _Gaps(ref.watch(fixtureStoreProvider), gaps),
      ),
    ],
  );

  final button = find.byKey(const ValueKey('room-catch-up'));

  testWidgets('a gap of the title in progress: its line and its button', (
    tester,
  ) async {
    await open(tester, [
      gap(Fx.lesCorbeaux, [6, 7], work: Fx.haikyu),
      gap(Fx.nousDeux, [3], work: Fx.haikyu),
    ]);
    expect(find.text('Pour toi · 6 à 7 à rattraper'), findsOneWidget);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(
      location(tester),
      AppPaths.catchUp(Fx.lesCorbeaux, 'cycle-${Fx.lesCorbeaux}'),
    );
  });

  testWidgets('a gap of another room or title: nothing', (tester) async {
    await open(tester, [
      gap(Fx.nousDeux, [3], work: Fx.haikyu),
      gap(Fx.lesCorbeaux, [2], work: 'another'),
    ]);
    expect(button, findsNothing);
    expect(find.textContaining('à rattraper'), findsNothing);
  });
}
