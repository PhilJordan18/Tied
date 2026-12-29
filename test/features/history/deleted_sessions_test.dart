import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/deletions_repository.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/fixtures/fixture_providers.dart';
import 'package:tied/data/fixtures/fixture_repositories.dart';
import 'package:tied/data/fixtures/fixture_store.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:go_router/go_router.dart';
import 'package:tied/features/history/history_provider.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/rooms/room_provider.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';

/// The page of the sessions deleted from Les Corbeaux (#256).
const _room = Fx.lesCorbeaux;
String _admission(String member) => 'fx-membership-$_room-$member-0';

class _Failing implements DeletionsRepository {
  _Failing(this.inner);

  final DeletionsRepository inner;
  bool fails = true;

  @override
  Future<List<DeletedSession>> deleted(String roomId) async {
    if (fails) throw const DataFailure(FailureKind.offline);
    return inner.deleted(roomId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _open(
  WidgetTester tester, {
  void Function(FixtureStore store)? before,
  _Failing Function(DeletionsRepository inner)? wrap,
}) async {
  await pumpApp(
    tester,
    language: AppLanguage.fr,
    location: AppPaths.history(_room),
    dataSource: DataSource.fixtures,
    session: MemorySessionGate(Fx.phil),
    size: const Size(390, 1200),
    overrides: [
      playlistShownProvider.overrideWithValue(true),
      if (wrap != null)
        deletionsRepositoryProvider.overrideWith(
          (ref) =>
              wrap(FixtureDeletionsRepository(ref.watch(fixtureStoreProvider))),
        ),
    ],
  );
  final container = ProviderScope.containerOf(
    tester.element(find.byType(Scaffold).first),
  );
  before?.call(container.read(fixtureStoreProvider));
  container.invalidate(roomProvider(_room));
  container.invalidate(roomHistoryProvider(_room));
  GoRouter.of(tester.element(find.byType(Scaffold).first))
      .go(AppPaths.deleted(_room));
  await tester.pumpAndSettle();
}

void _deleteFirst(FixtureStore store) => store.deleteSession(
  sessionId: 'fx-session-1',
  expectedRevision: 1,
  by: Fx.lina,
);

void main() {
  setUpAll(loadTiedFonts);

  testWidgets(
    'a deleted session: its episodes, who deleted it, who was there',
    (tester) async {
      await _open(tester, before: _deleteFirst);
      expect(find.text('SÉANCES SUPPRIMÉES'), findsOneWidget);
      final row = find.byKey(const ValueKey('deleted-fx-session-1'));
      expect(row, findsOneWidget);
      expect(
        find.descendant(
          of: row,
          matching: find.textContaining('Supprimée par Lina'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.text('Lina, Noah et toi')),
        findsOneWidget,
      );
    },
  );

  testWidgets('who left the room since is said under it', (tester) async {
    await _open(
      tester,
      before: (store) {
        _deleteFirst(store);
        store.leaveRoom(_room, _admission(Fx.noah));
      },
    );
    expect(find.text('Noah a quitté le salon depuis'), findsOneWidget);
  });

  testWidgets('an archived room: still readable', (tester) async {
    await _open(
      tester,
      before: (store) {
        _deleteFirst(store);
        final i = store.rooms.indexWhere((r) => r.room.id == _room);
        final entry = store.rooms[i];
        store.rooms[i] = (
          room: Room(
            id: _room,
            name: entry.room.name,
            archivedAt: DateTime.utc(2026, 12, 29),
          ),
          memberIds: entry.memberIds,
          since: entry.since,
        );
      },
    );
    expect(find.byKey(const ValueKey('deleted-fx-session-1')), findsOneWidget);
  });

  testWidgets('unreadable: said, and "Réessayer" reads again', (tester) async {
    late _Failing failing;
    await _open(
      tester,
      before: _deleteFirst,
      wrap: (inner) => failing = _Failing(inner),
    );
    expect(find.text('SÉANCES INDISPONIBLES'), findsOneWidget);
    failing.fails = false;
    await tester.tap(find.byKey(const ValueKey('deleted-retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('deleted-fx-session-1')), findsOneWidget);
  });
}
