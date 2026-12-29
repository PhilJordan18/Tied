import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:tied/app/screens/not_found_screen.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/fixtures/fixture_data.dart' show Fx;
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/sessions_repository.dart';
import 'package:tied/features/language/app_language.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import 'solo_support.dart';

Finder key(String name) => find.byKey(ValueKey(name));
final confirm = key('catch-up-confirm');
Finder cell(int n, [int season = 1]) => key('catch-up-$n-$season');

void main() {
  setUpAll(loadTiedFonts);

  late FakeSolo solo;
  late FakeGaps server;

  setUp(() {
    solo = FakeSolo();
    server = FakeGaps([
      gap(Fx.lesCorbeaux, [6, 7, 8, 9]),
    ]);
  });

  Future<void> open(
    WidgetTester tester, {
    String room = Fx.lesCorbeaux,
    String? cycle,
    AppLanguage language = AppLanguage.fr,
    Size size = const Size(390, 844),
    double textScale = 1,
    bool playlist = true,
  }) => pumpApp(
    tester,
    language: language,
    size: size,
    textScale: textScale,
    location: '/rooms/$room/catch-up/${cycle ?? 'cycle-$room'}?from=/',
    overrides: [
      playlistShownProvider.overrideWithValue(playlist),
      workRepositoryProvider.overrideWithValue(FakeWorks([12, 12])),
      soloRepositoryProvider.overrideWithValue(solo),
      sessionsRepositoryProvider.overrideWithValue(server),
    ],
  );

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  /// Whether the cell of episode [n] is filled.
  bool chosen(WidgetTester tester, int n) =>
      tester
          .widget<Material>(
            find.descendant(of: cell(n), matching: find.byType(Material)),
          )
          .type ==
      MaterialType.canvas;

  Finder says(String words) =>
      find.descendant(of: confirm, matching: find.text(words));

  testWidgets('only the gap, then what is left as read again', (tester) async {
    await open(tester);
    expect(find.text('Saison 1 · Les Corbeaux'), findsOneWidget);
    expect(find.text('Pour toi seulement'), findsOneWidget);
    for (final n in [6, 7, 8, 9]) {
      expect(cell(n), findsOneWidget);
    }
    expect(cell(5), findsNothing);
    expect(key('catch-up-all'), findsOneWidget);
    expect(says('Confirmer'), findsOneWidget);
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);

    await tap(tester, cell(6));
    expect(says('Confirmer l’épisode 6'), findsOneWidget);
    await tap(tester, cell(7));
    expect(says('Confirmer 6 à 7'), findsOneWidget);

    // The server keeps 8 and 9.
    server.gaps = [
      gap(Fx.lesCorbeaux, [8, 9]),
    ];
    await tap(tester, confirm);
    expect(solo.sent.single.episodes, {'6', '7'});
    expect(solo.cycles, ['cycle-${Fx.lesCorbeaux}']);
    expect(find.text('C’EST NOTÉ'), findsOneWidget);
    expect(find.text('RESTE · 8 À 9'), findsOneWidget);
    expect(says('Terminé'), findsOneWidget);
  });

  testWidgets('what is left is never guessed', (tester) async {
    await open(tester);
    await tap(tester, cell(6));
    server.laterFailure = const DataFailure(FailureKind.offline);
    await tap(tester, confirm);
    expect(find.text('C’EST NOTÉ'), findsOneWidget);
    expect(find.textContaining('Reste'), findsNothing);
  });

  testWidgets('all of it: up to date', (tester) async {
    await open(tester);
    await tap(tester, key('catch-up-all'));
    expect(says('Confirmer 6 à 9'), findsOneWidget);
    server.gaps = [];
    await tap(tester, confirm);
    expect(solo.sent.single.episodes, {'6', '7', '8', '9'});
    expect(find.text('TU ES À JOUR'), findsOneWidget);
    expect(find.textContaining('Reste'), findsNothing);
  });

  testWidgets('a retry sends the same key, episodes and viewing', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, cell(8));
    solo.failure = offline;
    await tap(tester, confirm);
    expect(says('Réessayer'), findsOneWidget);
    solo.failure = null;
    server.gaps = [
      gap(Fx.lesCorbeaux, [6, 7, 9]),
    ];
    await tap(tester, confirm);
    expect(solo.sent, hasLength(2));
    expect(solo.sent.last.key, solo.sent.first.key);
    expect(solo.sent.last.episodes, solo.sent.first.episodes);
    expect(solo.cycles, ['cycle-${Fx.lesCorbeaux}', 'cycle-${Fx.lesCorbeaux}']);
    expect(find.text('RESTE · 6 À 7 ET 9'), findsOneWidget);
  });

  for (final (name, failure, words) in [
    (
      'closed',
      const SessionRefused(SessionRefusal.cycleClosed),
      'Ce visionnage est terminé',
    ),
    (
      'archived',
      const SessionRefused(SessionRefusal.archived),
      'Ce salon est archivé',
    ),
    (
      'no longer in the room',
      DataFailure(
        FailureKind.notFound,
        PostgrestException(code: '42501', message: 'room_unavailable'),
      ),
      null,
    ),
  ]) {
    testWidgets('$name: told once, no retry', (tester) async {
      await open(tester);
      await tap(tester, cell(6));
      solo.failure = failure;
      await tap(tester, confirm);
      if (words != null) expect(find.text(words), findsOneWidget);
      expect(says('Terminé'), findsOneWidget);
      expect(find.text('Réessayer'), findsNothing);
      // The choice is locked: nothing else can be chosen or sent.
      await tap(tester, cell(7));
      expect(chosen(tester, 7), isFalse);
      expect(chosen(tester, 6), isTrue);
      expect(solo.sent, hasLength(1));
    });
  }

  testWidgets('two rooms, one title: the viewing of the room opened', (
    tester,
  ) async {
    server.gaps = [
      gap(Fx.lesCorbeaux, [6, 7]),
      gap(Fx.nousDeux, [3]),
    ];
    await open(tester, room: Fx.nousDeux);
    expect(find.text('Saison 1 · Nous deux'), findsOneWidget);
    expect(cell(6), findsNothing);
    await tap(tester, cell(3));
    await tap(tester, confirm);
    expect(solo.cycles, ['cycle-${Fx.nousDeux}']);
  });

  testWidgets('a viewing of another room is not offered', (tester) async {
    await open(tester, room: Fx.nousDeux, cycle: 'cycle-${Fx.lesCorbeaux}');
    expect(find.text('RIEN À RATTRAPER ICI'), findsOneWidget);
    expect(find.text('TU ES À JOUR'), findsNothing);
    expect(cell(6), findsNothing);
  });

  testWidgets('English', (tester) async {
    await open(tester, language: AppLanguage.en);
    expect(find.text('Season 1 · Les Corbeaux'), findsOneWidget);
    await tap(tester, cell(6));
    await tap(tester, cell(7));
    expect(says('Confirm 6–7'), findsOneWidget);
  });

  testWidgets('another choice after a failure goes with another key', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, cell(6));
    solo.failure = offline;
    await tap(tester, confirm);
    await tap(tester, cell(7));
    solo.failure = null;
    await tap(tester, confirm);
    expect(solo.sent, hasLength(2));
    expect(solo.sent.last.episodes, {'6', '7'});
    expect(solo.sent.last.key, isNot(solo.sent.first.key));
  });

  testWidgets('without the playlist, the page is not found', (tester) async {
    await open(tester, playlist: false);
    expect(find.byType(NotFoundScreen), findsOneWidget);
    expect(cell(6), findsNothing);
  });

  testWidgets('a cell is a button a screen reader can press', (tester) async {
    final handle = tester.ensureSemantics();
    await open(tester);
    expect(
      tester.getSemantics(
        find.descendant(of: cell(6), matching: find.byType(Semantics)).first,
      ),
      matchesSemantics(
        label: 'Épisode 6',
        isButton: true,
        hasSelectedState: true,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
    tester.semantics.tap(find.semantics.byLabel('Épisode 6'));
    await tester.pumpAndSettle();
    expect(says('Confirmer l’épisode 6'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('the main button keeps the focus when a note comes above', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, cell(6));
    final button = tester.widget<FilledButton>(confirm);
    button.focusNode!.requestFocus();
    await tester.pump();
    solo.failure = offline;
    await tap(tester, confirm);
    expect(says('Réessayer'), findsOneWidget);
    expect(tester.widget<FilledButton>(confirm).focusNode!.hasFocus, isTrue);
    solo.failure = null;
    await tap(tester, confirm);
    expect(tester.widget<FilledButton>(confirm).focusNode!.hasFocus, isTrue);
  });

  testWidgets('a gap over two seasons reads season by season', (tester) async {
    // Episodes 12 of season 1 and 1–2 of season 2.
    server.gaps = [
      gap(Fx.lesCorbeaux, [12, 13, 14]),
    ];
    await open(tester);
    expect(find.text('Les Corbeaux'), findsOneWidget);
    await tap(tester, key('catch-up-all'));
    expect(says('Confirmer S1 12, S2 1 à 2'), findsOneWidget);
  });

  for (final (width, scale) in [(320.0, 1.0), (390.0, 2.0)]) {
    testWidgets('fits at $width wide, text ×$scale', (tester) async {
      await open(tester, size: Size(width, 844), textScale: scale);
      await tap(tester, key('catch-up-all'));
      expect(tester.takeException(), isNull);
      expect(confirm, findsOneWidget);
    });
  }
}
