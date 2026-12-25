import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/playlist_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/data/work_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/rooms/room_playlist.dart';
import 'package:tied/session/session_gate.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/tied_tokens.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';
import 'playlist_support.dart';
import 'support.dart';

final fr = l10nOf(AppLanguage.fr);
const _offline = DataFailure(FailureKind.offline);
final _withdraw = find.byKey(const ValueKey('playlist-withdraw'));
final _putBack = find.byKey(const ValueKey('playlist-note-action'));
final _propose = find.byKey(const ValueKey('playlist-propose'));
Finder _options(String work) => find.byKey(ValueKey('playlist-options-$work'));

Future<void> _open(
  WidgetTester tester,
  FakePlaylists playlists, {
  MemberRole role = MemberRole.member,
  int others = 2,
  AppLanguage language = AppLanguage.fr,
  Size size = const Size(390, 1400),
  double textScale = 1,
  AppearanceMode? mode,
  bool shown = true,
}) {
  final server = FakeServer()
    ..addRoom('r1', 'Les Corbeaux', role: role, others: others);
  return pumpApp(
    tester,
    language: language,
    location: '/rooms/r1',
    session: MemorySessionGate(server.viewer),
    size: size,
    textScale: textScale,
    stored: mode,
    overrides: [
      roomsRepositoryProvider.overrideWithValue(server),
      invitationsRepositoryProvider.overrideWithValue(server),
      joinRequestsRepositoryProvider.overrideWithValue(server),
      playlistRepositoryProvider.overrideWithValue(playlists),
      workRepositoryProvider.overrideWithValue(playlists),
      playlistShownProvider.overrideWithValue(shown),
      roomTitlesAvailableProvider.overrideWithValue(false),
    ],
  );
}

Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Mine is "a"; Lina's is "b".
FakePlaylists _two({bool creator = false}) => FakePlaylists()
  ..add('r1', 'a', by: 'Phil', mine: true)
  ..add('r1', 'b', canWithdraw: creator);

void main() {
  setUpAll(loadTiedFonts);

  for (final language in AppLanguage.values) {
    testWidgets('$language: the titles in order, with who proposed them', (
      tester,
    ) async {
      final labels = l10nOf(language);
      final playlists =
          FakePlaylists(
              names: const {
                'b': WorkTitles(title: 'Your Name', titleFr: 'Ton nom'),
                'c': WorkTitles(),
              },
            )
            ..add('r1', 'a', by: 'Phil', mine: true)
            ..add('r1', 'b')
            ..add('r1', 'c');
      await _open(tester, playlists, language: language);
      expect(find.text(labels.playlistTitle.toUpperCase()), findsOneWidget);
      expect(find.text(labels.playlistByYou), findsOneWidget);
      expect(find.text(labels.playlistBy('Lina')), findsNWidgets(2));
      expect(find.text(labels.titleUnknown), findsOneWidget);
      final names = [
        'Film a',
        language == AppLanguage.fr ? 'Ton nom' : 'Your Name',
        labels.titleUnknown,
      ];
      final tops = [
        for (final name in names) tester.getTopLeft(find.text(name)).dy,
      ];
      expect(tops, [...tops]..sort());
      expect(playlists.calls, ['playlist', 'titles']);
    });
  }

  testWidgets('nothing up next, and the way to propose', (tester) async {
    await _open(tester, FakePlaylists());
    expect(find.text(fr.playlistEmpty.toUpperCase()), findsOneWidget);
    await _press(tester, _propose);
    expect(
      GoRouter.of(tester.element(find.byType(TextField))).state.uri.path,
      '/discover',
    );
  });

  testWidgets('switched off, the page is as before and nothing is read', (
    tester,
  ) async {
    final playlists = _two();
    await _open(tester, playlists, shown: false);
    expect(find.text(fr.playlistTitle.toUpperCase()), findsNothing);
    expect(_propose, findsNothing);
    expect(playlists.calls, isEmpty);
  });

  testWidgets('one filled button: the invitation of a creator alone', (
    tester,
  ) async {
    await _open(tester, FakePlaylists(), role: MemberRole.creator, others: 0);
    expect(tester.widget(_propose), isA<OutlinedButton>());
    expect(find.byType(FilledButton), findsOneWidget);
  });

  testWidgets('one filled button: proposing, once there are others', (
    tester,
  ) async {
    await _open(tester, FakePlaylists(), role: MemberRole.creator);
    expect(tester.widget(_propose), isA<FilledButton>());
    expect(find.byType(FilledButton), findsOneWidget);
  });

  testWidgets('a member has options on their own title only', (tester) async {
    await _open(tester, _two());
    expect(_options('a'), findsOneWidget);
    expect(_options('b'), findsNothing);
  });

  testWidgets('by screen reader: withdraw mine, then put it back at the end', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final playlists = _two();
    await _open(tester, playlists);
    tester.semantics.tap(find.semantics.byLabel(fr.playlistOptions('Film a')));
    await tester.pumpAndSettle();
    expect(find.text('FILM A'), findsOneWidget);
    tester.semantics.tap(find.semantics.byLabel(fr.playlistWithdrawMine));
    await tester.pumpAndSettle();
    expect(playlists.lists['r1']!.map((e) => e.workId), ['b']);
    expect(find.text(fr.playlistWithdrawn('Film a')), findsOneWidget);
    tester.semantics.tap(find.semantics.byLabel(fr.playlistPutBack));
    await tester.pumpAndSettle();
    expect(playlists.lists['r1']!.map((e) => e.workId), ['b', 'a']);
    expect(find.text(fr.playlistWithdrawn('Film a')), findsNothing);
    handle.dispose();
  });

  testWidgets('by screen reader: the creator withdraws for someone else, and '
      'cannot put it back', (tester) async {
    final handle = tester.ensureSemantics();
    final playlists = _two(creator: true);
    await _open(tester, playlists, role: MemberRole.creator);
    tester.semantics.tap(find.semantics.byLabel(fr.playlistOptions('Film b')));
    await tester.pumpAndSettle();
    expect(find.text(fr.playlistWithdrawMine), findsNothing);
    tester.semantics.tap(find.semantics.byLabel(fr.playlistWithdrawOther));
    await tester.pumpAndSettle();
    expect(playlists.lists['r1']!.map((e) => e.workId), ['a']);
    expect(find.text(fr.playlistWithdrawn('Film b')), findsOneWidget);
    expect(_putBack, findsNothing);
    handle.dispose();
  });

  testWidgets('closing the sheet changes nothing', (tester) async {
    final playlists = _two();
    await _open(tester, playlists);
    await _press(tester, _options('a'));
    await _press(tester, find.text(fr.sheetClose));
    expect(_withdraw, findsNothing);
    expect(playlists.calls, isNot(contains('withdraw')));
  });

  testWidgets('not withdrawn, then tried again', (tester) async {
    final playlists = _two()..failures['withdraw'] = _offline;
    await _open(tester, playlists);
    await _press(tester, _options('a'));
    await _press(tester, _withdraw);
    expect(find.text(fr.playlistNotWithdrawn), findsOneWidget);
    expect(find.text('Film a'), findsOneWidget);
    playlists.failures.clear();
    await _press(tester, find.text(fr.loadErrorRetry));
    expect(find.text(fr.playlistWithdrawn('Film a')), findsOneWidget);
  });

  testWidgets('a lost answer: the title has gone, and the page says so', (
    tester,
  ) async {
    final playlists = _two()..holds['withdraw'] = Completer();
    await _open(tester, playlists);
    await _press(tester, _options('a'));
    await tester.tap(_withdraw);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(find.text(fr.playlistWithdrawing), findsOneWidget);
    playlists.lists['r1']!.removeAt(0);
    playlists.failures['withdraw'] = _offline;
    playlists.holds['withdraw']!.complete();
    await tester.pumpAndSettle();
    expect(find.text(fr.playlistNotWithdrawn), findsNothing);
    expect(find.text(fr.playlistWithdrawn('Film a')), findsOneWidget);
  });

  testWidgets('started meanwhile: the list is read again, no retry', (
    tester,
  ) async {
    final playlists = _two();
    await _open(tester, playlists);
    await _press(tester, _options('a'));
    playlists.failures['withdraw'] = const PlaylistRefused(
      PlaylistRefusal.notWithdrawable,
    );
    playlists.lists['r1']!.removeAt(0);
    await _press(tester, _withdraw);
    expect(find.text('Film a'), findsNothing);
    expect(find.text(fr.playlistNotPossible), findsOneWidget);
    expect(_putBack, findsNothing);
  });

  testWidgets('put back refused: someone else proposed it meanwhile', (
    tester,
  ) async {
    final playlists = _two();
    await _open(tester, playlists);
    await _press(tester, _options('a'));
    await _press(tester, _withdraw);
    playlists.add('r1', 'a');
    await _press(tester, _putBack);
    expect(find.text(fr.playlistAlreadyBy('Lina')), findsOneWidget);
    expect(_putBack, findsNothing);
    expect(find.text('Film a'), findsOneWidget);
  });

  testWidgets('put back does not reach the server, then does', (tester) async {
    final playlists = _two();
    await _open(tester, playlists);
    await _press(tester, _options('a'));
    await _press(tester, _withdraw);
    playlists.failures['propose'] = _offline;
    await _press(tester, _putBack);
    expect(find.text(fr.playlistNotProposed), findsOneWidget);
    playlists.failures.clear();
    await _press(tester, find.text(fr.loadErrorRetry));
    expect(find.text('Film a'), findsOneWidget);
    expect(find.text(fr.playlistNotProposed), findsNothing);
  });

  testWidgets('a list that cannot be read says so; the page stays', (
    tester,
  ) async {
    final playlists = _two()..failures['playlist'] = _offline;
    await _open(tester, playlists);
    expect(find.text('LES CORBEAUX'), findsOneWidget);
    expect(find.text(fr.playlistLoadError), findsOneWidget);
    playlists.failures.clear();
    await _press(tester, find.text(fr.loadErrorRetry));
    expect(find.text('Film a'), findsOneWidget);
  });

  testWidgets('the focus follows: the line, then the list', (tester) async {
    await _open(tester, _two());
    await _press(tester, _options('a'));
    await _press(tester, _withdraw);
    expect(
      Focus.of(tester.element(find.text(fr.playlistPutBack))).hasFocus,
      isTrue,
    );
  });

  testWidgets('beside the knot, the ribbons stop at the edge of their pane', (
    tester,
  ) async {
    await _open(tester, _two(), size: const Size(1280, 800));
    final row = tester.getRect(find.text('Film a'));
    final pane = tester.getRect(find.byType(RoomPlaylist)).left;
    // Just left of the pane of the form, and just inside it.
    final (knot, ribbon) = (Offset(700, row.top), Offset(pane - 8, row.top));
    final layer = tester.binding.renderViews.single.debugLayer! as OffsetLayer;
    final colors = await tester.runAsync(() async {
      final image = await layer.toImage(const Rect.fromLTWH(0, 0, 1280, 800));
      final bytes = (await image.toByteData())!;
      image.dispose();
      return [
        for (final at in [knot, ribbon])
          bytes.getUint32((at.dy.floor() * 1280 + at.dx.floor()) * 4) >> 8,
      ];
    });
    final surface = TiedPalette.of(AppearanceMode.noirEtBlanc).surface;
    final painted = surface.toARGB32() & 0xFFFFFF;
    expect(colors!.last, painted);
    expect(colors.first, isNot(painted));
  });

  for (final mode in AppearanceMode.values) {
    testWidgets('$mode: ten long titles at 320 px, text doubled', (
      tester,
    ) async {
      final playlists = FakePlaylists(
        names: {
          for (var i = 0; i < 10; i++)
            '$i': WorkTitles(
              title: 'Une très longue histoire de poubelles numéro $i',
            ),
        },
      );
      for (var i = 0; i < 10; i++) {
        playlists.add(
          'r1',
          '$i',
          by: 'Maximilienne-Alexandrine',
          canWithdraw: true,
        );
      }
      await _open(
        tester,
        playlists,
        role: MemberRole.creator,
        size: const Size(320, 640),
        textScale: 2,
        mode: mode,
      );
      await tester.ensureVisible(_options('9'));
      await tester.pumpAndSettle();
      expect(tester.getSize(_options('9')).shortestSide, greaterThan(47));
      await _press(tester, _options('9'));
      expect(_withdraw, findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
