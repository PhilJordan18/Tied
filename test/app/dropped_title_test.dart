import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/app/tied_app.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/fixtures/fixture_providers.dart';
import 'package:tied/data/fixtures/fixture_repositories.dart';
import 'package:tied/data/fixtures/fixture_store.dart';
import 'package:tied/data/my_list_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';

import '../support/fonts.dart';
import 'support.dart';

Finder _key(String name) => find.byKey(ValueKey(name));
final _reminder = find.text('Pour toi · 6 à 9 à rattraper');

/// Changes the status, loses the answer, then cannot be read.
class _Lost extends FixtureMyListRepository {
  _Lost(super.store);

  bool _down = false;

  @override
  Future<void> change(String workId, ListStatus status) async {
    await super.change(workId, status);
    _down = true;
    throw const DataFailure(FailureKind.offline);
  }

  @override
  Future<ListEntry?> entry(String workId) async => _down
      ? throw const DataFailure(FailureKind.offline)
      : super.entry(workId);
}

/// A title dropped in "Ma liste" no longer calls its person back (#26).
void main() {
  setUpAll(loadTiedFonts);

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.pumpAndSettle();
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  /// Les Corbeaux watched 6 to 9 of Haikyu without the person.
  Future<FixtureStore> open(
    WidgetTester tester,
    String at, [
    List<Override> overrides = const [],
  ]) async {
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: at,
      size: const Size(390, 2000),
      destinations: null,
      session: MemorySessionGate(Fx.phil),
      overrides: [
        playlistShownProvider.overrideWithValue(true),
        roomTitlesAvailableProvider.overrideWithValue(true),
        ...overrides,
      ],
    );
    final store = ProviderScope.containerOf(
      tester.element(find.byType(TiedApp)),
    ).read(fixtureStoreProvider);
    store
      ..start(Fx.lesCorbeaux, 'fx-entry-1')
      ..confirmSession(
        roomId: Fx.lesCorbeaux,
        titleId: Fx.haikyu,
        episodes: {6, 7, 8, 9},
        attendeeIds: {Fx.lina, Fx.noah},
        idempotencyKey: 'a',
      );
    return store;
  }

  testWidgets('dropped, the room goes on without a reminder but on its own '
      'page; under way again, all is back', (tester) async {
    final store = await open(tester, AppPaths.myList);

    Future<void> change(String status) async {
      await tap(tester, nav('myList'));
      // The status it has now is the group it is in.
      final group = _key('list-${store.myList[Fx.haikyu]!.name}');
      await tap(tester, group);
      await tap(tester, _key('list-edit-${Fx.haikyu}'));
      await tap(tester, _key('status-$status'));
      expect(store.myList[Fx.haikyu]!.name, status);
    }

    Future<void> expectReminders(Matcher matcher) async {
      await tap(tester, nav('rooms'));
      expect(find.text('Les Corbeaux'), findsOneWidget);
      expect(_reminder, matcher, reason: 'on the list of rooms');
      await tap(tester, nav('home'));
      expect(find.text('LES CORBEAUX'), findsOneWidget);
      expect(find.text('REPRISE · ÉPISODE 10'), findsOneWidget);
      expect(_reminder, matcher, reason: 'on Home');
      expect(_key('home-catch-up'), matcher);
      expect(find.text('À RATTRAPER'), findsNothing);
    }

    await expectReminders(findsOneWidget);
    await change('dropped');
    await expectReminders(findsNothing);

    await tap(tester, _key('home-open'));
    expect(_reminder, findsOneWidget, reason: 'on the page of the room');
    expect(_key('room-catch-up'), findsOneWidget);

    await change('watching');
    await tap(tester, nav('rooms'));
    if (location(tester) != '/rooms') await tap(tester, nav('rooms'));
    await expectReminders(findsOneWidget);
  });

  testWidgets('dropped on its page and the answer lost: the list of rooms is '
      'read again all the same', (tester) async {
    await open(tester, AppPaths.title(Fx.haikyu), [
      myListRepositoryProvider.overrideWith(
        (ref) => _Lost(ref.watch(fixtureStoreProvider)),
      ),
    ]);
    await tap(tester, nav('rooms'));
    expect(_reminder, findsOneWidget);
    await tester.binding.handlePushRoute(AppPaths.title(Fx.haikyu));
    await tester.pumpAndSettle();
    await tap(tester, _key('my-list-button'));
    await tap(tester, _key('status-dropped'));
    Navigator.of(tester.element(_key('status-dropped'))).pop();
    await tester.pumpAndSettle();
    await tap(tester, nav('rooms'));
    expect(find.text('Les Corbeaux'), findsOneWidget);
    expect(_reminder, findsNothing);
  });
}
