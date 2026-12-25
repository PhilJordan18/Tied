import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/components/poster.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/data/work_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';
import 'playlist_support.dart';
import 'support.dart';

final fr = l10nOf(AppLanguage.fr);
final _confirm = find.byKey(const ValueKey('session-confirm'));

Future<void> _openIn(
  WidgetTester tester,
  FakePlaylists playlists,
  AppLanguage language,
) => _open(tester, playlists, language: language);

Future<void> _open(
  WidgetTester tester,
  FakePlaylists playlists, {
  Size size = const Size(375, 667),
  double textScale = 1,
  AppLanguage language = AppLanguage.fr,
}) {
  final server = FakeServer()
    ..addRoom('r1', 'Les Corbeaux', role: MemberRole.member, others: 2);
  return pumpApp(
    tester,
    language: language,
    location: '/rooms/r1',
    session: MemorySessionGate(server.viewer),
    size: size,
    textScale: textScale,
    overrides: [
      roomsRepositoryProvider.overrideWithValue(server),
      invitationsRepositoryProvider.overrideWithValue(server),
      joinRequestsRepositoryProvider.overrideWithValue(server),
      playlistRepositoryProvider.overrideWithValue(playlists),
      workRepositoryProvider.overrideWithValue(playlists),
      playlistShownProvider.overrideWithValue(true),
      roomTitlesAvailableProvider.overrideWithValue(false),
    ],
  );
}

/// "z" watched at episode [resume], "a" and "b" waiting, all with posters
/// unless [names] says otherwise.
FakePlaylists _room({
  int resume = 10,
  Map<String, WorkTitles>? names,
  bool playing = true,
}) {
  final playlists =
      FakePlaylists(
          names:
              names ??
              {
                for (final w in ['z', 'a', 'b'])
                  w: WorkTitles(title: 'Film $w', posterPath: '/$w.jpg'),
              },
        )
        ..add('r1', 'a')
        ..add('r1', 'b');
  if (playing) playlists.play('r1', 'z', resume: resume);
  return playlists;
}

/// The poster of the title in progress: the one that is not 38 wide.
Finder get _hero => find.byWidgetPredicate((w) => w is Poster && w.width > 38);
Finder get _rowPosters =>
    find.byWidgetPredicate((w) => w is Poster && w.width == 38);

void main() {
  setUpAll(loadTiedFonts);

  testWidgets('at 375 × 667 the poster is beside the title, and "Confirmer '
      'la séance" beside it, on the first screen', (tester) async {
    await _open(tester, _room());
    expect(tester.getSize(_hero), const Size(104, 156));
    expect(tester.widget<Poster>(_hero).file, '/z.jpg');
    final poster = tester.getRect(_hero);
    final title = tester.getRect(find.text('FILM Z'));
    final button = tester.getRect(_confirm);
    expect(title.left, greaterThanOrEqualTo(poster.right + 16));
    expect(button.left, greaterThanOrEqualTo(poster.right + 16));
    // The bottom bar starts at 619.
    expect(button.bottom, lessThan(619));
    // The history of #48 stays under the poster, full width.
    final history = tester.getRect(find.byKey(const ValueKey('room-history')));
    expect(history.top, greaterThanOrEqualTo(poster.bottom));
  });

  for (final (what, size, scale) in [
    ('text above 1.3', const Size(375, 667), 1.5),
    ('a screen under 360', const Size(320, 640), 1.0),
  ]) {
    testWidgets('with $what the poster goes above the title, same size', (
      tester,
    ) async {
      await _open(tester, _room(), size: size, textScale: scale);
      expect(tester.getSize(_hero), const Size(104, 156));
      final title = find.text('FILM Z');
      expect(
        tester.getRect(title).top,
        greaterThanOrEqualTo(tester.getRect(_hero).bottom),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('above 1.3 the small posters leave the rows; at 1 they are '
      'there, with the poster of each work', (tester) async {
    await _open(tester, _room(), textScale: 1.5);
    expect(_rowPosters, findsNothing);
    await _open(tester, _room());
    expect(
      [for (final p in tester.widgetList<Poster>(_rowPosters)) p.file],
      ['/a.jpg', '/b.jpg'],
    );
    expect(tester.getSize(_rowPosters.first), const Size(38, 57));
  });

  testWidgets('without a pill, the options beside the poster keep their '
      'whole 48 px target, and the pill would start under them', (
    tester,
  ) async {
    final playlists = _room(
      resume: 1,
      names: {
        'z': const WorkTitles(title: 'Supercalifragilisticexpialidocious'),
      },
    );
    await _open(tester, playlists);
    final options = find.byKey(const ValueKey('current-options'));
    final box = tester.getRect(options);
    expect(box.size, const Size(48, 48));
    // A tap at the bottom edge still lands on the button.
    final hit = tester.hitTestOnBinding(box.bottomCenter - const Offset(0, 2));
    expect(
      hit.path.any((entry) => entry.target == tester.renderObject(options)),
      isTrue,
    );
  });

  testWidgets('from the rail layout the poster is 180 × 270', (tester) async {
    await _open(tester, _room(), size: const Size(1280, 900));
    expect(tester.getSize(_hero), const Size(180, 270));
  });

  testWidgets('without a poster, the neutral tile at the same size; nothing '
      'in progress, no poster at all', (tester) async {
    await _open(tester, _room(names: {'z': const WorkTitles(title: 'Film z')}));
    expect(tester.widget<Poster>(_hero).file, isNull);
    expect(tester.getSize(_hero), const Size(104, 156));
    expect(
      find.descendant(of: _hero, matching: find.text('F')),
      findsOneWidget,
    );
    await _open(tester, _room(playing: false));
    expect(_hero, findsNothing);
  });

  testWidgets('the title of the room is heard once, the poster never', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _open(tester, _room());
    expect(find.bySemanticsLabel(RegExp(r'^Film z')), findsOneWidget);
    expect(find.bySemanticsLabel('F'), findsNothing);
    semantics.dispose();
  });

  double pillSize(WidgetTester tester, String label) {
    final text = tester.widget<Text>(find.text(label.toUpperCase()));
    return text.textScaler!.scale(22);
  }

  for (final language in AppLanguage.values) {
    testWidgets('at 375 "Reprise · épisode 10" stays on one line beside the '
        'options ($language)', (tester) async {
      await _openIn(tester, _room(), language);
      final labels = l10nOf(language);
      final label = find.text(labels.resumeEpisode(10).toUpperCase());
      final size = tester.widget<Text>(label).textScaler!.scale(22);
      expect(tester.getSize(label).height, lessThan(2 * size));
    });
  }

  testWidgets('at 360 the resume pill gets smaller, never under 18, before '
      'it takes two lines', (tester) async {
    await _open(tester, _room(), size: const Size(360, 800));
    final ten = pillSize(tester, fr.resumeEpisode(10));
    // About 197 px asked for 192 left (UI & Design): a little smaller.
    expect(ten, inInclusiveRange(18, 21.9));
    await _open(tester, _room(resume: 1000), size: const Size(360, 800));
    expect(pillSize(tester, fr.resumeEpisode(1000)), greaterThanOrEqualTo(18));
    expect(tester.takeException(), isNull);
  });

  double titleSize(WidgetTester tester, String title) {
    final text = tester.widget<Text>(find.text(title.toUpperCase()));
    return text.textScaler!.scale(45);
  }

  testWidgets('beside the poster the title gets smaller down to 34 before '
      'it wraps; one word wider than the room goes under 34, uncut', (
    tester,
  ) async {
    const long = 'Je veux manger ton pancréas';
    await _open(tester, _room(names: {'z': const WorkTitles(title: long)}));
    expect(titleSize(tester, long), closeTo(34, 0.5));
    const word = 'Supercalifragilisticexpialidocious';
    await _open(tester, _room(names: {'z': const WorkTitles(title: word)}));
    expect(titleSize(tester, word), lessThan(34));
    // On one line, inside the page: the word is never split.
    final shown = tester.getRect(find.text(word.toUpperCase()));
    expect(shown.height, lessThan(2 * titleSize(tester, word)));
    expect(shown.right, lessThanOrEqualTo(375 - 24 + 0.5));
  });

  testWidgets('a title moved in the list keeps its poster: no tile in '
      'between (QA, #204)', (tester) async {
    // The posters are already in memory, as after a first look.
    await tester.runAsync(() async {
      for (final w in ['a', 'b']) {
        for (final ratio in [1.0, 2.0, 3.0]) {
          final image = await createTestImage(width: 2, height: 3);
          PaintingBinding.instance.imageCache.putIfAbsent(
            NetworkImage(posterUri('/$w.jpg', 38, ratio).toString()),
            () => OneFrameImageStreamCompleter(
              SynchronousFuture(ImageInfo(image: image)),
            ),
          );
        }
      }
    });
    final playlists = _room();
    await _open(tester, playlists);
    bool allShown() => tester
        .widgetList<RawImage>(
          find.descendant(of: _rowPosters, matching: find.byType(RawImage)),
        )
        .every((raw) => raw.image != null);
    expect(allShown(), isTrue);
    final handle = find.byKey(const ValueKey('playlist-options-a'));
    await tester.ensureVisible(handle);
    await tester.pumpAndSettle();
    final finger = await tester.startGesture(tester.getCenter(handle));
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(0, 7.5));
      await tester.pump(const Duration(milliseconds: 16));
      expect(allShown(), isTrue, reason: 'while it moves');
    }
    await finger.up();
    await tester.pump();
    expect(allShown(), isTrue, reason: 'as it lands');
    await tester.pumpAndSettle();
    expect(playlists.moves, isNotEmpty);
    expect(allShown(), isTrue);
    PaintingBinding.instance.imageCache.clear();
  });
}
