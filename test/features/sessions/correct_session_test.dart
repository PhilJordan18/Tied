import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/data/corrections_repository.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/history_repository.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/fixtures/fixture_providers.dart';
import 'package:tied/data/fixtures/fixture_repositories.dart';
import 'package:tied/features/history/history_provider.dart';
import 'package:tied/features/history/history_ribbon.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/sessions_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/rooms/room_provider.dart';
import 'package:tied/features/solo/catch_up_provider.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/confirm_numbers.dart';
import '../../support/fonts.dart';

/// Correcting a session (#51), on the fixtures: Les Corbeaux watched Haikyu
/// 1–5 with Lina, Noah and Phil (fx-session-1).
const _room = Fx.lesCorbeaux;
const _session = 'fx-session-1';
const _history = '/rooms/$_room/history';
String _admission(String member) => 'fx-membership-$_room-$member-0';

final _save = find.byKey(const ValueKey('correct-save'));
Finder _cell(int n) => find.byKey(ValueKey('correct-episode-$n'));
Finder _person(String member) =>
    find.byKey(ValueKey('correct-person-${_admission(member)}'));
Finder _inPerson(String member, String text) => find.descendant(
  of: _person(member),
  matching: find.textContaining(text, findRichText: true),
);

/// Fails the preview: everything else is the fixtures.
class _NoPreview implements CorrectionsRepository {
  _NoPreview(this.inner);

  final CorrectionsRepository inner;

  @override
  Future<CorrectedSession> correct({
    required String sessionId,
    required Set<String> episodeIds,
    required Set<String> attendeeMembershipIds,
    required int expectedRevision,
    required String key,
  }) => inner.correct(
    sessionId: sessionId,
    episodeIds: episodeIds,
    attendeeMembershipIds: attendeeMembershipIds,
    expectedRevision: expectedRevision,
    key: key,
  );

  @override
  Future<CorrectionPreview> preview({
    required String sessionId,
    required Set<String> episodeIds,
    required Set<String> attendeeMembershipIds,
    required int expectedRevision,
  }) async => throw StateError('no preview');

  @override
  Future<List<SessionCorrection>> corrections(String sessionId) =>
      inner.corrections(sessionId);
}

/// Saves only once [hold] completes.
class _Held extends _NoPreview {
  _Held(super.inner, this.hold);

  final Completer<void> hold;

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
  Future<CorrectedSession> correct({
    required String sessionId,
    required Set<String> episodeIds,
    required Set<String> attendeeMembershipIds,
    required int expectedRevision,
    required String key,
  }) async {
    await hold.future;
    return super.correct(
      sessionId: sessionId,
      episodeIds: episodeIds,
      attendeeMembershipIds: attendeeMembershipIds,
      expectedRevision: expectedRevision,
      key: key,
    );
  }
}

/// Refuses every save with [refusal].
class _Refusing extends _Held {
  _Refusing(CorrectionsRepository inner, this.refusal)
    : super(inner, Completer<void>()..complete());

  final CorrectionRefusal refusal;

  @override
  Future<CorrectedSession> correct({
    required String sessionId,
    required Set<String> episodeIds,
    required Set<String> attendeeMembershipIds,
    required int expectedRevision,
    required String key,
  }) async => throw CorrectionRefused(refusal);
}

/// Says the room is closed to the person, as `room_unavailable` does, for
/// someone who is still in it but may no longer correct the session.
class _Unavailable extends _Refusing {
  _Unavailable(CorrectionsRepository inner)
    : super(inner, CorrectionRefusal.changed);

  @override
  Future<CorrectedSession> correct({
    required String sessionId,
    required Set<String> episodeIds,
    required Set<String> attendeeMembershipIds,
    required int expectedRevision,
    required String key,
  }) async => throw const DataFailure(FailureKind.notFound);
}

/// Records the key of every save; the first one fails with [first].
class _Keys extends _Held {
  _Keys(CorrectionsRepository inner, this.first)
    : super(inner, Completer<void>()..complete());

  final Object first;
  final keys = <String>[];

  @override
  Future<CorrectedSession> correct({
    required String sessionId,
    required Set<String> episodeIds,
    required Set<String> attendeeMembershipIds,
    required int expectedRevision,
    required String key,
  }) async {
    keys.add(key);
    if (keys.length == 1) throw first;
    return super.correct(
      sessionId: sessionId,
      episodeIds: episodeIds,
      attendeeMembershipIds: attendeeMembershipIds,
      expectedRevision: expectedRevision,
      key: key,
    );
  }
}

/// The first preview answers only once [first] completes.
class _SlowFirstPreview extends _Held {
  _SlowFirstPreview(CorrectionsRepository inner, this.first)
    : super(inner, Completer<void>()..complete());

  final Completer<void> first;
  var _calls = 0;

  @override
  Future<CorrectionPreview> preview({
    required String sessionId,
    required Set<String> episodeIds,
    required Set<String> attendeeMembershipIds,
    required int expectedRevision,
  }) async {
    if (++_calls == 1) await first.future;
    return super.preview(
      sessionId: sessionId,
      episodeIds: episodeIds,
      attendeeMembershipIds: attendeeMembershipIds,
      expectedRevision: expectedRevision,
    );
  }
}

/// Records who every preview is asked for.
class _PreviewAsked extends _Held {
  _PreviewAsked(CorrectionsRepository inner)
    : super(inner, Completer<void>()..complete());

  final asked = <Set<String>>[];

  @override
  Future<CorrectionPreview> preview({
    required String sessionId,
    required Set<String> episodeIds,
    required Set<String> attendeeMembershipIds,
    required int expectedRevision,
  }) {
    asked.add(attendeeMembershipIds);
    return super.preview(
      sessionId: sessionId,
      episodeIds: episodeIds,
      attendeeMembershipIds: attendeeMembershipIds,
      expectedRevision: expectedRevision,
    );
  }
}

/// The fixtures' history, until [fail] is set: then every reading fails.
class _Unread implements HistoryRepository {
  late HistoryRepository inner;
  bool fail = false;

  /// The session is no longer in the history.
  bool hide = false;

  @override
  Future<List<PastSession>> sessions(
    String roomId, {
    required String? before,
  }) => fail
      ? Future.error(const DataFailure(FailureKind.offline))
      : inner
            .sessions(roomId, before: before)
            .then(
              (all) => [
                for (final one in all)
                  if (!hide || one.id != _session) one,
              ],
            );

  @override
  Future<int?> resume(String cycleId) => inner.resume(cycleId);

  @override
  Future<List<int>> toCatchUp(String cycleId, {required String memberId}) =>
      inner.toCatchUp(cycleId, memberId: memberId);

  @override
  Future<Map<String, PastWork>> works(Set<String> workIds) =>
      inner.works(workIds);
}

Future<ProviderContainer> _open(
  WidgetTester tester, {
  String page = '/correct/$_session',
  AppLanguage language = AppLanguage.fr,
  Size size = const Size(390, 1400),
  double textScale = 1,
  bool preview = true,
  Completer<void>? hold,
  CorrectionRefusal? refusal,
  bool unavailable = false,
  _Unread? history,
  CorrectionsRepository Function(CorrectionsRepository fixtures)? wrap,
}) async {
  await pumpApp(
    tester,
    language: language,
    location: '$_history$page',
    dataSource: DataSource.fixtures,
    session: MemorySessionGate(Fx.phil),
    size: size,
    textScale: textScale,
    overrides: [
      playlistShownProvider.overrideWithValue(true),
      if (history != null)
        historyRepositoryProvider.overrideWith(
          (ref) => history
            ..inner = FixtureHistoryRepository(ref.watch(fixtureStoreProvider)),
        ),
      if (wrap != null)
        correctionsRepositoryProvider.overrideWith(
          (ref) => wrap(
            FixtureCorrectionsRepository(ref.watch(fixtureStoreProvider)),
          ),
        )
      else if (unavailable)
        correctionsRepositoryProvider.overrideWith(
          (ref) => _Unavailable(
            FixtureCorrectionsRepository(ref.watch(fixtureStoreProvider)),
          ),
        )
      else if (refusal != null)
        correctionsRepositoryProvider.overrideWith(
          (ref) => _Refusing(
            FixtureCorrectionsRepository(ref.watch(fixtureStoreProvider)),
            refusal,
          ),
        )
      else if (hold != null)
        correctionsRepositoryProvider.overrideWith(
          (ref) => _Held(
            FixtureCorrectionsRepository(ref.watch(fixtureStoreProvider)),
            hold,
          ),
        )
      else if (!preview)
        correctionsRepositoryProvider.overrideWith(
          (ref) => _NoPreview(
            FixtureCorrectionsRepository(ref.watch(fixtureStoreProvider)),
          ),
        ),
    ],
  );
  return ProviderScope.containerOf(tester.element(find.byType(Scaffold).first));
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

bool _enabled(WidgetTester tester) =>
    tester.widget<FilledButton>(_save).onPressed != null;

void main() {
  setUpAll(loadTiedFonts);

  testWidgets('from the history: "Corriger" opens the session', (tester) async {
    await _open(tester, page: '');
    final correct = find.byKey(const ValueKey('history-correct-$_session'));
    expect(
      find.bySemanticsLabel(RegExp('^Corriger la séance, épisodes 1 à 5, ')),
      findsOneWidget,
    );
    await _tap(tester, correct);
    expect(find.text('CORRIGER LA SÉANCE'), findsOneWidget);
    expect(_enabled(tester), isFalse, reason: 'nothing changed yet');
  });

  testWidgets('deleted meanwhile (#256): the page says so and stops', (
    tester,
  ) async {
    await _open(tester, refusal: CorrectionRefusal.deleted);
    await _tap(tester, _person(Fx.noah));
    await _tap(tester, _save);
    expect(find.text('Cette séance a été supprimée'), findsOneWidget);
    expect(_enabled(tester), isFalse);
  });

  testWidgets('Android back while it saves stays on the page, then works', (
    tester,
  ) async {
    final hold = Completer<void>();
    await _open(tester, hold: hold);
    await _tap(tester, _person(Fx.noah));
    await tester.tap(_save);
    await tester.pump();
    expect(find.text('Enregistrement…'), findsOneWidget);
    // The episodes are locked, and said so.
    expect(
      tester.getSemantics(_cell(1)),
      isSemantics(isEnabled: false, hasTapAction: false),
    );
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('CORRIGER LA SÉANCE'), findsOneWidget);
    expect(find.text('Enregistrement…'), findsOneWidget);
    hold.complete();
    await tester.pumpAndSettle();
    expect(find.text('CORRIGER LA SÉANCE'), findsNothing, reason: 'saved');
  });

  testWidgets('Noah taken out: his gap, then the history says who and what '
      'it replaced', (tester) async {
    await _open(tester);
    await _tap(tester, _person(Fx.noah));
    expect(_inPerson(Fx.noah, 'Là'), findsOneWidget, reason: 'struck');
    expect(_inPerson(Fx.noah, 'épisodes 1 à 5 à rattraper'), findsOneWidget);
    expect(_enabled(tester), isTrue);
    // Back as it was: nothing to save.
    await _tap(tester, _person(Fx.noah));
    expect(_enabled(tester), isFalse);
    await _tap(tester, _person(Fx.noah));
    await _tap(tester, _save);
    expect(find.text('CORRIGER LA SÉANCE'), findsNothing);
    expect(find.text('Corrigée par Phil, aujourd’hui'), findsOneWidget);
    expect(find.text('Avant\u202f: Lina, Noah et toi'), findsOneWidget);
  });

  testWidgets('an episode out in the middle: the room won\'t have seen it', (
    tester,
  ) async {
    await _open(tester);
    await _tap(tester, _cell(3));
    expect(find.text('Le salon n’aura pas vu l’épisode 3'), findsOneWidget);
    expect(find.textContaining('Le salon reprendra'), findsOneWidget);
  });

  testWidgets('no episode left: said, and nothing to save', (tester) async {
    await _open(tester);
    for (final n in [1, 2, 3, 4, 5]) {
      await _tap(tester, _cell(n));
    }
    expect(find.text('Choisis au moins un épisode'), findsOneWidget);
    expect(_enabled(tester), isFalse);
  });

  testWidgets('effects unavailable: said, and saving still works', (
    tester,
  ) async {
    await _open(tester, preview: false);
    await _tap(tester, _cell(5));
    expect(find.text('Effets indisponibles'), findsOneWidget);
    expect(_enabled(tester), isTrue);
    await _tap(tester, _save);
    expect(find.textContaining('Corrigée par Phil'), findsOneWidget);
  });

  testWidgets('corrected meanwhile: their values and their name, nothing to '
      'save until something changes', (tester) async {
    final container = await _open(tester);
    await _tap(tester, _cell(5));
    container
        .read(fixtureStoreProvider)
        .correctSession(
          sessionId: _session,
          episodes: {1, 2, 3, 4},
          admissions: {_admission(Fx.lina), _admission(Fx.phil)},
          expectedRevision: 1,
          key: 'lina',
          by: Fx.lina,
        );
    await _tap(tester, _save);
    expect(
      find.text('Lina a corrigé cette séance entre-temps'),
      findsOneWidget,
    );
    expect(_enabled(tester), isFalse);
    // The focus is on the note, not lost with the button.
    final focused = FocusManager.instance.primaryFocus?.context;
    expect(
      find.descendant(
        of: find.byElementPredicate((e) => e == focused),
        matching: find.text('Lina a corrigé cette séance entre-temps'),
      ),
      findsOneWidget,
    );
    expect(_inPerson(Fx.noah, 'épisodes 1 à 4 à rattraper'), findsOneWidget);
    await _tap(tester, _cell(4));
    expect(_enabled(tester), isTrue);
  });

  testWidgets('someone leaves while it is corrected: said once, then saved '
      'without them, and the history no longer has them', (tester) async {
    final container = await _open(tester, page: '');
    await _tap(tester, find.byKey(const ValueKey('history-correct-$_session')));
    await _tap(tester, _cell(5));
    container.read(fixtureStoreProvider).leaveRoom(_room, _admission(Fx.noah));
    await _tap(tester, _save);
    expect(find.text('CORRIGER LA SÉANCE'), findsOneWidget);
    expect(_person(Fx.noah), findsNothing);
    await _tap(tester, _save);
    expect(find.text('CORRIGER LA SÉANCE'), findsNothing);
  });

  testWidgets('someone leaves, then "Annuler" and "Corriger" again: saved', (
    tester,
  ) async {
    final container = await _open(tester, page: '');
    await _tap(tester, find.byKey(const ValueKey('history-correct-$_session')));
    await _tap(tester, _cell(5));
    container.read(fixtureStoreProvider).leaveRoom(_room, _admission(Fx.noah));
    await _tap(tester, _save);
    await _tap(tester, find.byKey(const ValueKey('correct-cancel')));
    await _tap(tester, find.byKey(const ValueKey('history-correct-$_session')));
    // The history was read again: Noah is among those who left since.
    expect(find.text('A quitté le salon depuis'), findsOneWidget);
    await _tap(tester, _cell(5));
    await _tap(tester, _save);
    expect(find.text('CORRIGER LA SÉANCE'), findsNothing);
  });

  testWidgets('taken out of the session meanwhile: said, never stuck saving', (
    tester,
  ) async {
    final container = await _open(tester, unavailable: true);
    await _tap(tester, _cell(5));
    // Lina takes Phil out: he is in the room, and may no longer correct it.
    container
        .read(fixtureStoreProvider)
        .correctSession(
          sessionId: _session,
          episodes: {1, 2, 3, 4, 5},
          admissions: {_admission(Fx.lina), _admission(Fx.noah)},
          expectedRevision: 1,
          key: 'lina',
          by: Fx.lina,
        );
    await _tap(tester, _save);
    expect(find.text('Enregistrement…'), findsNothing);
    expect(find.text('Tu ne peux plus corriger cette séance'), findsOneWidget);
    expect(_enabled(tester), isFalse);
    final cancel = tester.widget<TextButton>(
      find.byKey(const ValueKey('correct-cancel')),
    );
    expect(cancel.onPressed, isNotNull);
  });

  testWidgets('corrected meanwhile, and past the history\'s first page: '
      'still said', (tester) async {
    final container = await _open(tester);
    await _tap(tester, _cell(5));
    final sessions = container.read(sessionsRepositoryProvider);
    for (var i = 0; i < 50; i++) {
      await sessions.confirmNumbers(
        roomId: _room,
        titleId: Fx.haikyu,
        episodes: {6 + i % 4},
        attendeeIds: {Fx.phil},
        idempotencyKey: 'later-$i',
      );
    }
    container
        .read(fixtureStoreProvider)
        .correctSession(
          sessionId: _session,
          episodes: {1, 2, 3, 4},
          admissions: {_admission(Fx.lina), _admission(Fx.phil)},
          expectedRevision: 1,
          key: 'lina',
          by: Fx.lina,
        );
    await _tap(tester, _save);
    expect(
      find.text('Lina a corrigé cette séance entre-temps'),
      findsOneWidget,
    );
    expect(_enabled(tester), isFalse);
  });

  testWidgets('corrected meanwhile, and the history cannot be read again: '
      '"Réessayer", which reads it again', (tester) async {
    final history = _Unread();
    final container = await _open(tester, history: history);
    final store = container.read(fixtureStoreProvider);
    await _tap(tester, _cell(5));
    store.correctSession(
      sessionId: _session,
      episodes: {1, 2, 3, 4},
      admissions: {_admission(Fx.lina), _admission(Fx.phil)},
      expectedRevision: 1,
      key: 'lina',
      by: Fx.lina,
    );
    history.fail = true;
    await _tap(tester, _save);
    final retry = find.byKey(const ValueKey('correct-retry'));
    expect(retry, findsOneWidget);
    history.fail = false;
    await _tap(tester, retry);
    expect(
      find.text('Lina a corrigé cette séance entre-temps'),
      findsOneWidget,
    );
  });

  testWidgets('"Réessayer" sends the same key again', (tester) async {
    late _Keys repository;
    await _open(
      tester,
      wrap: (fixtures) =>
          repository = _Keys(fixtures, const DataFailure(FailureKind.offline)),
    );
    await _tap(tester, _cell(5));
    await _tap(tester, _save);
    await _tap(tester, find.byKey(const ValueKey('correct-retry')));
    expect(find.text('CORRIGER LA SÉANCE'), findsNothing);
    expect(repository.keys, hasLength(2));
    expect(repository.keys.last, repository.keys.first);
  });

  testWidgets('a selection changed after a refusal takes a new key', (
    tester,
  ) async {
    late _Keys repository;
    await _open(
      tester,
      wrap: (fixtures) => repository = _Keys(
        fixtures,
        const CorrectionRefused(CorrectionRefusal.attendeeNotAllowed),
      ),
    );
    await _tap(tester, _cell(5));
    await _tap(tester, _save);
    await _tap(tester, _cell(4));
    await _tap(tester, _save);
    expect(repository.keys, hasLength(2));
    expect(repository.keys.last, isNot(repository.keys.first));
  });

  testWidgets('nobody ticked: said, and nothing to save', (tester) async {
    await _open(tester);
    for (final member in [Fx.lina, Fx.noah, Fx.phil]) {
      await _tap(tester, _person(member));
    }
    expect(find.text('Coche au moins une personne.'), findsOneWidget);
    expect(_enabled(tester), isFalse);
  });

  testWidgets('an older preview that answers last is not shown', (
    tester,
  ) async {
    final first = Completer<void>();
    await _open(tester, wrap: (fixtures) => _SlowFirstPreview(fixtures, first));
    await _tap(tester, _person(Fx.noah));
    await _tap(tester, _person(Fx.lina));
    String lina() => tester
        .widgetList<RichText>(
          find.descendant(
            of: _person(Fx.lina),
            matching: find.byType(RichText),
          ),
        )
        .map((text) => text.text.toPlainText())
        .join('|');
    final newest = lina();
    expect(newest, contains('épisodes 1 à 5'));
    first.complete();
    await tester.pumpAndSettle();
    expect(lina(), newest);
  });

  testWidgets('someone who joined after the session is not offered', (
    tester,
  ) async {
    final container = await _open(tester, page: '');
    final store = container.read(fixtureStoreProvider);
    final at = store.rooms.indexWhere((entry) => entry.room.id == _room);
    final entry = store.rooms[at];
    store.rooms[at] = (
      room: entry.room,
      memberIds: [...entry.memberIds, Fx.sami],
      since: DateTime.utc(2030),
    );
    container.invalidate(roomProvider(_room));
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const ValueKey('history-correct-$_session')));
    expect(_person(Fx.noah), findsOneWidget);
    expect(_person(Fx.sami), findsNothing);
  });

  testWidgets('an episode out that another session showed is no hole', (
    tester,
  ) async {
    final container = await _open(tester, page: '');
    await container
        .read(sessionsRepositoryProvider)
        .confirmNumbers(
          roomId: _room,
          titleId: Fx.haikyu,
          episodes: {3},
          attendeeIds: {Fx.phil},
          idempotencyKey: 'again-3',
        );
    container.invalidate(roomHistoryProvider(_room));
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const ValueKey('history-correct-$_session')));
    await _tap(tester, _cell(3));
    expect(find.textContaining('n’aura pas vu'), findsNothing);
  });

  testWidgets('"Annuler" waits while it saves', (tester) async {
    final hold = Completer<void>();
    await _open(tester, hold: hold);
    await _tap(tester, _cell(5));
    await tester.tap(_save);
    await tester.pump();
    final cancel = tester.widget<TextButton>(
      find.byKey(const ValueKey('correct-cancel')),
    );
    expect(cancel.onPressed, isNull);
    hold.complete();
    await tester.pumpAndSettle();
  });

  for (final (refusal, said) in [
    (CorrectionRefusal.archived, 'Ce salon est archivé'),
    (CorrectionRefusal.cycleClosed, 'Ce visionnage est terminé'),
  ]) {
    testWidgets('${refusal.name}: said, and it stops', (tester) async {
      await _open(tester, refusal: refusal);
      await _tap(tester, _cell(5));
      await _tap(tester, _save);
      expect(find.text(said), findsOneWidget);
      expect(_enabled(tester), isFalse);
    });
  }

  testWidgets('after saving, the catch-ups are read again', (tester) async {
    final container = await _open(tester);
    container.listen(catchUpsProvider, (_, _) {});
    int here(List<CatchUp> all) => all
        .where((one) => one.roomId == _room)
        .fold(0, (sum, one) => sum + one.episodeIds.length);
    final before = here(await container.read(catchUpsProvider.future));
    await _tap(tester, _person(Fx.phil));
    await _tap(tester, _save);
    final after = here(await container.read(catchUpsProvider.future));
    expect(after, greaterThan(before));
  });

  testWidgets('one correction: no link to the corrections', (tester) async {
    final container = await _open(tester, page: '');
    container
        .read(fixtureStoreProvider)
        .correctSession(
          sessionId: _session,
          episodes: {1, 2, 3, 4},
          admissions: {_admission(Fx.lina), _admission(Fx.phil)},
          expectedRevision: 1,
          key: 'lina',
          by: Fx.lina,
        );
    container.invalidate(roomHistoryProvider(_room));
    await tester.pumpAndSettle();
    expect(find.textContaining('Corrigée par Lina'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('history-corrections-$_session')),
      findsNothing,
    );
  });

  testWidgets('refused, and the session is no longer in the history: '
      'said deleted', (tester) async {
    final history = _Unread();
    await _open(tester, refusal: CorrectionRefusal.changed, history: history);
    await _tap(tester, _cell(5));
    history.hide = true;
    await _tap(tester, _save);
    expect(find.text('Cette séance a été supprimée'), findsOneWidget);
    expect(_enabled(tester), isFalse);
  });

  testWidgets('a preview that answers after the page took their values is '
      'not shown', (tester) async {
    final first = Completer<void>();
    final container = await _open(
      tester,
      wrap: (fixtures) => _SlowFirstPreview(fixtures, first),
    );
    await _tap(tester, _cell(5));
    container
        .read(fixtureStoreProvider)
        .correctSession(
          sessionId: _session,
          episodes: {1, 2, 3, 4},
          admissions: {_admission(Fx.lina), _admission(Fx.phil)},
          expectedRevision: 1,
          key: 'lina',
          by: Fx.lina,
        );
    await _tap(tester, _save);
    String page() => tester
        .widgetList<RichText>(find.byType(RichText))
        .map((text) => text.text.toPlainText())
        .join('|');
    final theirs = page();
    expect(theirs, contains('Lina a corrigé cette séance entre-temps'));
    first.complete();
    await tester.pumpAndSettle();
    expect(page(), theirs);
  });

  testWidgets('someone left: the preview is asked without them', (
    tester,
  ) async {
    late _PreviewAsked repository;
    final container = await _open(
      tester,
      wrap: (fixtures) => repository = _PreviewAsked(fixtures),
    );
    await _tap(tester, _cell(5));
    container.read(fixtureStoreProvider).leaveRoom(_room, _admission(Fx.noah));
    await _tap(tester, _save);
    await _tap(tester, _cell(4));
    expect(repository.asked.last, isNot(contains(_admission(Fx.noah))));
    expect(repository.asked.last, contains(_admission(Fx.lina)));
  });

  testWidgets('two corrections: the link, then all of them and the origin', (
    tester,
  ) async {
    final container = await _open(tester, page: '');
    final store = container.read(fixtureStoreProvider);
    for (final (revision, episodes) in [
      (1, {1, 2, 3, 4}),
      (2, {1, 2, 3}),
    ]) {
      store.correctSession(
        sessionId: _session,
        episodes: episodes,
        admissions: {
          _admission(Fx.lina),
          _admission(Fx.noah),
          _admission(Fx.phil),
        },
        expectedRevision: revision,
        key: 'k$revision',
        by: Fx.noah,
      );
    }
    container.invalidate(roomHistoryProvider(_room));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Voir les 2 corrections'));
    expect(find.text('CORRECTIONS'), findsOneWidget);
    expect(find.text('Corrigée par Noah'), findsNWidgets(2));
    expect(find.text('Au départ'), findsOneWidget);
    // The first correction replaced it, and the origin was it.
    expect(find.text('1\u00A0\u2060À\u2060\u00A05'), findsNWidgets(2));
    // What keeps a range whole is never said.
    expect(find.bySemanticsLabel(RegExp('[\u2060\u00A0]')), findsNothing);
  });

  testWidgets('a range wider than the ribbon gets smaller, never cut inside a '
      'number', (tester) async {
    const words = '101\u00A0\u2060À\u2060\u00A0103';
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: 84,
              child: BandWords(words, style: const TextStyle(fontSize: 28)),
            ),
          ),
        ),
      ),
    );
    final paragraph = tester.renderObject<RenderParagraph>(find.text(words));
    final lines = paragraph
        .getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: words.length),
        )
        .map((b) => b.top)
        .toSet();
    expect(lines, hasLength(1));
  });

  testWidgets('320 wide at 200 %: the room\'s name is whole beside "Annuler"', (
    tester,
  ) async {
    await _open(tester, size: const Size(320, 1600), textScale: 2);
    final name = tester.renderObject<RenderParagraph>(
      find.text('LES CORBEAUX'),
    );
    expect(name.didExceedMaxLines, isFalse, reason: 'no "…"');
  });

  testWidgets('320 wide at 200 %: "aujourd’hui" is never cut in two on the '
      'corrections', (tester) async {
    final container = await _open(
      tester,
      page: '',
      size: const Size(320, 1600),
      textScale: 2,
    );
    final store = container.read(fixtureStoreProvider);
    for (final revision in [1, 2]) {
      store.correctSession(
        sessionId: _session,
        episodes: {1, 2, 3, 4},
        admissions: {
          _admission(Fx.lina),
          if (revision == 1) _admission(Fx.noah),
          _admission(Fx.phil),
        },
        expectedRevision: revision,
        key: 'w$revision',
        by: Fx.noah,
      );
    }
    container.invalidate(roomHistoryProvider(_room));
    await tester.pumpAndSettle();
    await _tap(
      tester,
      find.byKey(const ValueKey('history-corrections-$_session')),
    );
    final today = find.text('aujourd’hui');
    expect(today, findsWidgets);
    for (final element in today.evaluate()) {
      final paragraph = element.renderObject! as RenderParagraph;
      expect(
        paragraph
            .getBoxesForSelection(
              const TextSelection(baseOffset: 0, extentOffset: 11),
            )
            .map((b) => b.top)
            .toSet(),
        hasLength(1),
        reason: 'one line',
      );
    }
  });

  for (final language in AppLanguage.values) {
    testWidgets('${language.name} at 320 wide and 200 %: the history and the '
        'page fit, and the old state is said', (tester) async {
      await _open(
        tester,
        page: '',
        language: language,
        size: const Size(320, 900),
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
      final correct = find.byKey(const ValueKey('history-correct-$_session'));
      await _tap(tester, correct);
      await _tap(tester, _person(Fx.noah));
      await _tap(tester, _cell(3));
      expect(tester.takeException(), isNull);
      if (language == AppLanguage.fr) {
        expect(
          find.bySemanticsLabel(RegExp('^Noah, Avant\u202f: là')),
          findsOneWidget,
        );
      }
    });
  }
}
