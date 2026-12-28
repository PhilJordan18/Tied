import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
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
Finder cell(int n) => key('catch-up-$n-1');

/// The gaps of Phil on a server the test controls. What a recording changes
/// is set by the test, as the server would after it.
class FakeGaps extends Fake implements SessionsRepository {
  FakeGaps(this.gaps);

  List<CatchUp> gaps;
  int reads = 0;

  /// Thrown instead of the reads after the first one.
  Object? laterFailure;

  @override
  Future<List<CatchUp>> catchUps(String memberId) async {
    if (reads++ > 0 && laterFailure != null) throw laterFailure!;
    return [...gaps];
  }
}

CatchUp gap(String room, Iterable<int> episodes, {String work = 'w1'}) =>
    CatchUp(
      memberId: Fx.phil,
      roomId: room,
      titleId: work,
      cycleId: 'cycle-$room',
      episodeIds: {for (final n in episodes) n: '$n'},
    );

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
  }) => pumpApp(
    tester,
    language: language,
    size: size,
    textScale: textScale,
    location: '/rooms/$room/catch-up/${cycle ?? 'cycle-$room'}?from=/',
    overrides: [
      playlistShownProvider.overrideWithValue(true),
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
    expect(find.text('C’est noté'), findsOneWidget);
    expect(find.text('Reste · 8 à 9'), findsOneWidget);
    expect(says('Terminé'), findsOneWidget);
  });

  testWidgets('what is left is never guessed', (tester) async {
    await open(tester);
    await tap(tester, cell(6));
    server.laterFailure = const DataFailure(FailureKind.offline);
    await tap(tester, confirm);
    expect(find.text('C’est noté'), findsOneWidget);
    expect(find.textContaining('Reste'), findsNothing);
  });

  testWidgets('all of it: up to date', (tester) async {
    await open(tester);
    await tap(tester, key('catch-up-all'));
    expect(says('Confirmer 6 à 9'), findsOneWidget);
    server.gaps = [];
    await tap(tester, confirm);
    expect(solo.sent.single.episodes, {'6', '7', '8', '9'});
    expect(find.text('Tu es à jour'), findsOneWidget);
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
    expect(solo.sent.last, solo.sent.first);
    expect(solo.cycles, ['cycle-${Fx.lesCorbeaux}', 'cycle-${Fx.lesCorbeaux}']);
    expect(find.text('Reste · 6, 7 et 9'), findsOneWidget);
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
      // The choice is locked: nothing else can be sent.
      await tap(tester, cell(7));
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
    expect(find.text('Tu es à jour'), findsOneWidget);
    expect(cell(6), findsNothing);
  });

  testWidgets('English', (tester) async {
    await open(tester, language: AppLanguage.en);
    expect(find.text('Season 1 · Les Corbeaux'), findsOneWidget);
    await tap(tester, cell(6));
    await tap(tester, cell(7));
    expect(says('Confirm 6–7'), findsOneWidget);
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
