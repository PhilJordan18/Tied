import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/config/data_source.dart';
import 'package:tied/data/corrections_repository.dart';
import 'package:tied/data/fixtures/fixture_data.dart';
import 'package:tied/data/fixtures/fixture_providers.dart';
import 'package:tied/data/fixtures/fixture_repositories.dart';
import 'package:tied/features/history/history_provider.dart';
import 'package:tied/features/history/history_ribbon.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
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

Future<ProviderContainer> _open(
  WidgetTester tester, {
  String page = '/correct/$_session',
  AppLanguage language = AppLanguage.fr,
  Size size = const Size(390, 1400),
  double textScale = 1,
  bool preview = true,
  Completer<void>? hold,
  CorrectionRefusal? refusal,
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
      if (refusal != null)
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
    expect(_inPerson(Fx.noah, 'à rattraper'), findsOneWidget);
    await _tap(tester, _cell(4));
    expect(_enabled(tester), isTrue);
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
