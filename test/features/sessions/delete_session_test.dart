import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/data/corrections_repository.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/deletions_repository.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/fixtures/fixture_providers.dart';
import 'package:tied/data/fixtures/fixture_repositories.dart';
import 'package:tied/data/fixtures/fixture_store.dart';
import 'package:tied/data/playlist_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/features/history/history_provider.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';

/// Deleting a session (#256), from the correction page, on the fixtures: Les
/// Corbeaux watched Haikyu 1–5 with Lina, Noah and Phil (fx-session-1).
const _room = Fx.lesCorbeaux;
const _session = 'fx-session-1';
const _history = '/rooms/$_room/history';
String _admission(String member) => 'fx-membership-$_room-$member-0';

const _title = 'SUPPRIMER LA SÉANCE\u202f?';
final _delete = find.byKey(const ValueKey('correct-delete'));
final _confirm = find.byKey(const ValueKey('delete-confirm'));
final _keep = find.byKey(const ValueKey('delete-keep'));
Finder _cell(int n) => find.byKey(ValueKey('correct-episode-$n'));

/// Holds each correction until [hold] completes.
class _HeldCorrections implements CorrectionsRepository {
  _HeldCorrections(this.inner, this.hold);

  final CorrectionsRepository inner;
  final Completer<void> hold;

  @override
  Future<CorrectedSession> correct({
    required String sessionId,
    required Set<String> episodeIds,
    required Set<String> attendeeMembershipIds,
    required int expectedRevision,
    required String key,
  }) async {
    await hold.future;
    return inner.correct(
      sessionId: sessionId,
      episodeIds: episodeIds,
      attendeeMembershipIds: attendeeMembershipIds,
      expectedRevision: expectedRevision,
      key: key,
    );
  }

  @override
  Future<CorrectionPreview> preview({
    required String sessionId,
    required Set<String> episodeIds,
    required Set<String> attendeeMembershipIds,
    required int expectedRevision,
  }) => inner.preview(
    sessionId: sessionId,
    episodeIds: episodeIds,
    attendeeMembershipIds: attendeeMembershipIds,
    expectedRevision: expectedRevision,
  );

  @override
  Future<List<SessionCorrection>> corrections(String sessionId) =>
      inner.corrections(sessionId);
}

/// The fixtures, with a way to hold, fail or replace each call.
class _Deletions implements DeletionsRepository {
  _Deletions(this.inner);

  final DeletionsRepository inner;
  Completer<void>? hold;
  Object? deleteFails;
  bool deleteFailsAfter = false;
  Object? previewFails;
  DeletionPreview? previewIs;
  int deletes = 0;
  int previews = 0;

  @override
  Future<DeletionPreview> preview({
    required String sessionId,
    required int expectedRevision,
  }) async {
    previews++;
    if (previewFails case final failure?) throw failure;
    if (previewIs case final preview?) return preview;
    return inner.preview(
      sessionId: sessionId,
      expectedRevision: expectedRevision,
    );
  }

  @override
  Future<DeletedSessionResult> delete({
    required String sessionId,
    required int expectedRevision,
  }) async {
    deletes++;
    await hold?.future;
    if (deleteFails case final failure? when !deleteFailsAfter) throw failure;
    final done = await inner.delete(
      sessionId: sessionId,
      expectedRevision: expectedRevision,
    );
    // Gone through, and the answer lost on the way back.
    if (deleteFails case final failure?) throw failure;
    return done;
  }

  @override
  Future<List<DeletedSession>> deleted(String roomId) => inner.deleted(roomId);
}

Future<(ProviderContainer, FixtureStore, _Deletions)> _open(
  WidgetTester tester, {
  String page = '/correct/$_session',
  Size size = const Size(390, 1400),
}) async {
  late _Deletions deletions;
  await pumpApp(
    tester,
    language: AppLanguage.fr,
    location: '$_history$page',
    dataSource: DataSource.fixtures,
    session: MemorySessionGate(Fx.phil),
    size: size,
    overrides: [
      playlistShownProvider.overrideWithValue(true),
      deletionsRepositoryProvider.overrideWith(
        (ref) => deletions = _Deletions(
          FixtureDeletionsRepository(ref.watch(fixtureStoreProvider)),
        ),
      ),
    ],
  );
  final container = ProviderScope.containerOf(
    tester.element(find.byType(Scaffold).first),
  );
  container.read(deletionsRepositoryProvider);
  return (container, container.read(fixtureStoreProvider), deletions);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

DeletionPreview _preview({
  int? before = 10,
  int? after = 6,
  TitleState stateBefore = TitleState.toWatch,
  TitleState stateAfter = TitleState.toWatch,
  bool current = true,
  bool only = false,
}) => DeletionPreview(
  resumeBefore: before,
  resumeAfter: after,
  stateBefore: stateBefore,
  stateAfter: stateAfter,
  isCurrentTitle: current,
  wasOnlySession: only,
  people: const [],
);

String _words(WidgetTester tester) => [
  for (final text in tester.widgetList<RichText>(find.byType(RichText)))
    text.text.toPlainText(),
].join('|');

void main() {
  setUpAll(loadTiedFonts);

  testWidgets('"Garder la séance" closes it and the ticks stay as they were', (
    tester,
  ) async {
    await _open(tester);
    await _tap(tester, _cell(5));
    final before = _words(tester);
    await _tap(tester, _delete);
    expect(find.text(_title), findsOneWidget);
    await _tap(tester, _keep);
    expect(find.text(_title), findsNothing);
    expect(_words(tester), before);
  });

  testWidgets('"Supprimer": back to the history, without the session', (
    tester,
  ) async {
    final (container, store, _) = await _open(tester);
    await _tap(tester, _delete);
    expect(find.textContaining('Lina, Noah et toi'), findsOneWidget);
    expect(find.text('C’est définitif.'), findsOneWidget);
    await _tap(tester, _confirm);
    expect(find.text('CORRIGER LA SÉANCE'), findsNothing);
    expect(store.deletedSessions.keys, [_session]);
    final history = await container.read(roomHistoryProvider(_room).future);
    expect(history.sessions.map((s) => s.id), isNot(contains(_session)));
  });

  testWidgets('someone else deleted it meanwhile: said, never "Effets '
      'indisponibles" (condition 3)', (tester) async {
    final (_, store, _) = await _open(tester);
    store.deleteSession(sessionId: _session, expectedRevision: 1, by: Fx.lina);
    await _tap(tester, _delete);
    expect(find.text(_title), findsNothing);
    expect(find.text('Cette séance a été supprimée'), findsOneWidget);
    expect(find.text('Effets indisponibles'), findsNothing);
  });

  testWidgets('taken out of the session meanwhile: said, never stuck on '
      '"Suppression…" (condition 2)', (tester) async {
    final (_, store, deletions) = await _open(tester);
    await _tap(tester, _delete);
    // Lina takes Phil out: he is in the room, and may no longer delete it.
    store.correctSession(
      sessionId: _session,
      episodes: {1, 2, 3, 4, 5},
      admissions: {_admission(Fx.lina), _admission(Fx.noah)},
      expectedRevision: 1,
      key: 'lina',
      by: Fx.lina,
    );
    deletions.deleteFails = const DataFailure(FailureKind.notFound);
    await _tap(tester, _confirm);
    expect(find.text('Suppression…'), findsNothing);
    expect(find.text(_title), findsNothing);
    expect(find.text('Tu ne peux plus corriger cette séance'), findsOneWidget);
  });

  testWidgets('not confirmed, then "Fermer": the history is read again, and '
      'a deletion that went through leads back to it (condition 4)', (
    tester,
  ) async {
    final (_, _, deletions) = await _open(tester);
    deletions
      ..deleteFails = const DataFailure(FailureKind.offline)
      ..deleteFailsAfter = true;
    await _tap(tester, _delete);
    await _tap(tester, _confirm);
    expect(find.text('Suppression non confirmée'), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('delete-close')));
    expect(find.text('CORRIGER LA SÉANCE'), findsNothing);
  });

  testWidgets(
    'not confirmed, "Réessayer" sends again: already deleted is done',
    (tester) async {
      final (_, store, deletions) = await _open(tester);
      deletions
        ..deleteFails = const DataFailure(FailureKind.offline)
        ..deleteFailsAfter = true;
      await _tap(tester, _delete);
      await _tap(tester, _confirm);
      deletions.deleteFails = null;
      await _tap(tester, find.byKey(const ValueKey('delete-retry')));
      expect(find.text('CORRIGER LA SÉANCE'), findsNothing);
      expect(store.deletedSessions.keys, [_session]);
    },
  );

  testWidgets('while it deletes, a second press sends nothing and Android\'s '
      'back does not close it (condition 8)', (tester) async {
    final (_, _, deletions) = await _open(tester);
    final hold = Completer<void>();
    deletions.hold = hold;
    await _tap(tester, _delete);
    await tester.tap(_confirm);
    await tester.pump();
    await tester.tap(_confirm);
    await tester.pump();
    expect(deletions.deletes, 1);
    expect(find.text('Suppression…'), findsOneWidget);
    // Dragged down, it would pop past its PopScope.
    expect(
      tester.widget<BottomSheet>(find.byType(BottomSheet)).enableDrag,
      isFalse,
    );
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text(_title), findsOneWidget);
    hold.complete();
    await tester.pumpAndSettle();
    expect(find.text('CORRIGER LA SÉANCE'), findsNothing);
  });

  testWidgets(
    'effects unavailable: no "Supprimer", and "Réessayer" asks again',
    (tester) async {
      final (_, _, deletions) = await _open(tester);
      deletions.previewFails = const DataFailure(FailureKind.offline);
      await _tap(tester, _delete);
      expect(find.text('Effets indisponibles'), findsOneWidget);
      expect(_confirm, findsNothing);
      deletions.previewFails = null;
      await _tap(tester, find.byKey(const ValueKey('delete-retry')));
      expect(_confirm, findsOneWidget);
      expect(deletions.previews, 2);
    },
  );

  testWidgets('an archived room: no "Supprimer la séance"', (tester) async {
    final (container, store, _) = await _open(tester, page: '');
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
    container.invalidate(roomHistoryProvider(_room));
    await tester.pumpAndSettle();
    expect(_delete, findsNothing);
  });

  // The room line, for each row of the table of titles (docs/contracts).
  for (final (name, preview, said) in [
    (
      'the resume point moves',
      _preview(),
      'Le salon reprendra à l’épisode 6 10',
    ),
    (
      'the resume point stays',
      _preview(after: 10),
      'Le salon reprend toujours à l’épisode 10',
    ),
    (
      'a finished title reopens',
      _preview(before: null, after: 22, stateBefore: TitleState.finished),
      'Le titre n’est plus terminé',
    ),
    (
      'the only session',
      _preview(before: 4, after: 1, only: true),
      'C’est la seule séance du titre',
    ),
    (
      'not the room\'s title',
      _preview(current: false),
      'Pour reprendre Haikyu!!, il faudra le reproposer',
    ),
    (
      'still finished',
      _preview(
        before: null,
        after: null,
        stateBefore: TitleState.finished,
        stateAfter: TitleState.finished,
      ),
      'Le salon aura fini le titre',
    ),
  ]) {
    testWidgets('room line: $name', (tester) async {
      final (_, _, deletions) = await _open(tester);
      deletions.previewIs = preview;
      await _tap(tester, _delete);
      expect(_words(tester), contains(said));
    });
  }

  testWidgets('48 px targets, each named', (tester) async {
    final handle = tester.ensureSemantics();
    await _open(tester);
    await _tap(tester, _delete);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    handle.dispose();
  });

  testWidgets('320 px at 200 %: nothing overflows, both buttons reachable', (
    tester,
  ) async {
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '$_history/correct/$_session',
      dataSource: DataSource.fixtures,
      session: MemorySessionGate(Fx.phil),
      size: const Size(320, 2400),
      textScale: 2,
      overrides: [playlistShownProvider.overrideWithValue(true)],
    );
    await _tap(tester, _delete);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(_confirm);
    expect(_confirm.hitTestable(), findsOneWidget);
    expect(_keep.hitTestable(), findsOneWidget);
  });

  for (final (how, close) in [
    ('Android back', (WidgetTester t) => t.binding.handlePopRoute()),
    ('a tap outside', (WidgetTester t) async => t.tapAt(const Offset(195, 8))),
  ]) {
    testWidgets('not confirmed, then $how: read again as "Fermer" would '
        '(condition 4)', (tester) async {
      final (_, store, deletions) = await _open(
        tester,
        size: const Size(390, 900),
      );
      deletions
        ..deleteFails = const DataFailure(FailureKind.offline)
        ..deleteFailsAfter = true;
      await _tap(tester, _delete);
      await _tap(tester, _confirm);
      expect(find.text('Suppression non confirmée'), findsOneWidget);
      await close(tester);
      await tester.pumpAndSettle();
      expect(store.deletedSessions.keys, [_session]);
      expect(find.text(_title), findsNothing);
      expect(find.text('CORRIGER LA SÉANCE'), findsNothing);
    });
  }

  testWidgets('an episode that leaves a viewing and enters a catch-up: both '
      'are said, from the fixtures\' own preview', (tester) async {
    final (_, store, _) = await _open(tester);
    // Without Lina, the room saw 5 and 6 after: deleting 1 to 5 leaves her
    // 5 to catch up.
    store.confirmSession(
      roomId: _room,
      titleId: Fx.haikyu,
      episodes: {5, 6},
      attendeeIds: {Fx.noah, Fx.phil},
      idempotencyKey: 'other',
    );
    await _tap(tester, _delete);
    final said = _words(tester);
    expect(said, contains('Plus vus\u202f: épisodes 1 à 5'));
    expect(said, contains('Épisodes 5 à 6 à rattraper 6'));
  });

  testWidgets('corrected meanwhile: the page says who, with the session as '
      'it is now', (tester) async {
    final (_, store, _) = await _open(tester);
    await _tap(tester, _delete);
    store.correctSession(
      sessionId: _session,
      episodes: {1, 2, 3, 4},
      admissions: {
        _admission(Fx.lina),
        _admission(Fx.noah),
        _admission(Fx.phil),
      },
      expectedRevision: 1,
      key: 'noah',
      by: Fx.noah,
    );
    await _tap(tester, _confirm);
    expect(find.text(_title), findsNothing);
    expect(
      find.text('Noah a corrigé cette séance entre-temps'),
      findsOneWidget,
    );
    expect(store.deletedSessions, isEmpty);
  });

  testWidgets('archived meanwhile: the page says it, no button left', (
    tester,
  ) async {
    final (_, store, _) = await _open(tester);
    await _tap(tester, _delete);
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
    await _tap(tester, _confirm);
    expect(find.text('Ce salon est archivé'), findsOneWidget);
    expect(_delete, findsNothing);
  });

  testWidgets(
    'the viewing closed meanwhile: the page says it, no button left',
    (tester) async {
      final (_, _, deletions) = await _open(tester);
      deletions.deleteFails = const DeletionRefused(
        DeletionRefusal.cycleClosed,
      );
      await _tap(tester, _delete);
      await _tap(tester, _confirm);
      expect(find.text('Ce visionnage est terminé'), findsOneWidget);
      expect(_delete, findsNothing);
    },
  );

  testWidgets('without the right to correct: no "Supprimer la séance"', (
    tester,
  ) async {
    final (container, store, _) = await _open(tester, page: '');
    // Lina takes Phil out: he may no longer change it.
    store.correctSession(
      sessionId: _session,
      episodes: {1, 2, 3, 4, 5},
      admissions: {_admission(Fx.lina), _admission(Fx.noah)},
      expectedRevision: 1,
      key: 'lina',
      by: Fx.lina,
    );
    container.invalidate(roomHistoryProvider(_room));
    await tester.pumpAndSettle();
    GoRouter.of(tester.element(find.byType(Scaffold).first))
        .go('$_history/correct/$_session');
    await tester.pumpAndSettle();
    expect(find.text('CORRIGER LA SÉANCE'), findsOneWidget);
    expect(_delete, findsNothing);
  });

  testWidgets('once the page is stopped: no "Supprimer la séance"', (
    tester,
  ) async {
    final (_, store, _) = await _open(tester);
    store.deleteSession(sessionId: _session, expectedRevision: 1, by: Fx.lina);
    await _tap(tester, _delete);
    expect(find.text('Cette séance a été supprimée'), findsOneWidget);
    expect(_delete, findsNothing);
  });

  testWidgets('while the correction saves: "Supprimer la séance" is disabled', (
    tester,
  ) async {
    final hold = Completer<void>();
    await pumpApp(
      tester,
      language: AppLanguage.fr,
      location: '$_history/correct/$_session',
      dataSource: DataSource.fixtures,
      session: MemorySessionGate(Fx.phil),
      size: const Size(390, 1400),
      overrides: [
        playlistShownProvider.overrideWithValue(true),
        correctionsRepositoryProvider.overrideWith(
          (ref) => _HeldCorrections(
            FixtureCorrectionsRepository(ref.watch(fixtureStoreProvider)),
            hold,
          ),
        ),
      ],
    );
    await _tap(tester, _cell(5));
    await tester.ensureVisible(find.byKey(const ValueKey('correct-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('correct-save')));
    await tester.pump();
    expect(tester.widget<TextButton>(_delete).onPressed, isNull);
    hold.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('a catch-up that shrinks says what remains, never "Rien à '
      'rattraper" while some is left', (tester) async {
    final (container, store, _) = await _open(tester, page: '');
    // Noah misses 6 and 7, then 8 and 9.
    final first = store
        .confirmSession(
          roomId: _room,
          titleId: Fx.haikyu,
          episodes: {6, 7},
          attendeeIds: {Fx.lina, Fx.phil},
          idempotencyKey: 'six',
        )
        .session
        .id;
    store.confirmSession(
      roomId: _room,
      titleId: Fx.haikyu,
      episodes: {8, 9},
      attendeeIds: {Fx.lina, Fx.phil},
      idempotencyKey: 'eight',
    );
    container.invalidate(roomHistoryProvider(_room));
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(ValueKey('history-correct-$first')));
    await _tap(tester, _delete);
    final said = _words(tester);
    expect(said, contains('Épisodes 8 à 9 à rattraper 6 à 9'));
    expect(said, isNot(contains('Rien à rattraper')));
  });

  testWidgets('a catch-up that empties says "Rien à rattraper", with what it '
      'replaces struck through', (tester) async {
    final (container, store, _) = await _open(tester, page: '');
    // Noah misses only 6 and 7.
    final only = store
        .confirmSession(
          roomId: _room,
          titleId: Fx.haikyu,
          episodes: {6, 7},
          attendeeIds: {Fx.lina, Fx.phil},
          idempotencyKey: 'six',
        )
        .session
        .id;
    container.invalidate(roomHistoryProvider(_room));
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(ValueKey('history-correct-$only')));
    await _tap(tester, _delete);
    expect(_words(tester), contains('Rien à rattraper 6 à 7'));
  });
}
