import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tied/data/data_errors.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/rooms/room_order.dart';
import 'package:tied/features/rooms/room_provider.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/l10n.dart';
import '../../support/touch.dart';
import 'playlist_support.dart';
import 'support.dart';

final fr = l10nOf(AppLanguage.fr);
final en = l10nOf(AppLanguage.en);
const _lock = ValueKey('playlist-freeze');

Future<void> _open(
  WidgetTester tester,
  FakePlaylists playlists, {
  AppLanguage language = AppLanguage.fr,
  Size size = const Size(390, 844),
  double textScale = 1,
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

/// Titles "Film a", "Film b"…, entries e0, e1…, with their proposers.
FakePlaylists _list(List<String> by) {
  final playlists = FakePlaylists();
  for (final (i, name) in by.indexed) {
    playlists.add('r1', String.fromCharCode(97 + i), by: name);
  }
  return playlists;
}

String _order(FakePlaylists playlists) =>
    playlists.lists['r1']!.map((e) => e.workId).join();

Finder _moving(String title) =>
    find.descendant(of: find.byType(RoomOrder), matching: find.text(title));

Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

String _day(WidgetTester tester, DateTime at) =>
    MaterialLocalizations.of(tester.element(find.byKey(_lock)))
        .formatShortDate(at.toLocal());

void main() {
  testWidgets(
    'freeze, then unfreeze: who and when, and nothing moves meanwhile',
    (tester) async {
      final playlists = _list(['Lina', 'Noah', 'Lina']);
      await _open(tester, playlists);
      expect(_moving('Film a'), findsOneWidget);
      tester.takeAnnouncements();

      await _press(tester, find.byKey(_lock));
      expect(find.text(fr.freezeTitle), findsOneWidget);
      expect(
        find.text(
          fr.freezeBy('Phil', _day(tester, DateTime.utc(2027, 1, 1, 20))),
        ),
        findsOneWidget,
      );
      expect([
        for (final said in tester.takeAnnouncements()) said.message,
      ], contains(fr.freezeDone));
      // No handle and no drag: out of the list that moves.
      expect(_moving('Film a'), findsNothing);
      expect(find.text('Film a'), findsOneWidget);
      expect(find.byTooltip(fr.unfreeze), findsOneWidget);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'freeze');

      await _press(tester, find.byKey(_lock));
      expect(find.text(fr.freezeTitle), findsNothing);
      expect(
        find.text(
          fr.unfrozenBy('Phil', _day(tester, DateTime.utc(2027, 1, 2, 20))),
        ),
        findsOneWidget,
      );
      expect(_moving('Film a'), findsOneWidget);
    },
  );

  testWidgets('a title proposed since comes after, under its heading', (
    tester,
  ) async {
    final playlists = _list(['Lina', 'Noah']);
    playlists.fix('r1', ['e0', 'e1']);
    playlists.add('r1', 'c', by: 'Noah');
    await _open(tester, playlists);
    expect(find.text(fr.freezeAfter.toUpperCase()), findsOneWidget);
    // Alone after the sequence: nothing to move it past.
    expect(find.text('Film c'), findsOneWidget);
    final heading = tester.getTopLeft(find.text(fr.freezeAfter.toUpperCase()));
    expect(tester.getTopLeft(find.text('Film b')).dy, lessThan(heading.dy));
    expect(tester.getTopLeft(find.text('Film c')).dy, greaterThan(heading.dy));
  });

  testWidgets('"to the top" stops under the sequence', (tester) async {
    final playlists = _list(['Lina', 'Noah', 'Lina', 'Noah']);
    playlists.fix('r1', ['e0', 'e1', 'e2', 'e3']);
    playlists.freezes['r1']!.$2.removeAll(['e2', 'e3']);
    await _open(tester, playlists);
    await _press(tester, find.byKey(const ValueKey('playlist-options-d')));
    await _press(tester, find.byKey(const ValueKey('playlist-first')));
    expect(playlists.moves.last, ('e3', 'e1'));
    expect(_order(playlists), 'abdc');
  });

  testWidgets('the list moved before the freeze: nothing frozen, it says so', (
    tester,
  ) async {
    final playlists = _list(['Lina', 'Noah']);
    await _open(tester, playlists);
    playlists.add('r1', 'c');
    await _press(tester, find.byKey(_lock));
    expect(playlists.frozenOf('r1'), isEmpty);
    expect(find.text(fr.orderListChanged), findsOneWidget);
  });

  testWidgets('a late unfreeze does not undo a newer freeze', (tester) async {
    final playlists = _list(['Lina', 'Noah']);
    playlists.fix('r1', ['e0', 'e1']);
    await _open(tester, playlists);
    // Someone else unfreezes and freezes again meanwhile.
    playlists.unfix('r1', 'f0', by: 'Lina');
    playlists.fix('r1', ['e0', 'e1'], by: 'Lina');
    await _press(tester, find.byKey(_lock));
    expect(playlists.frozenOf('r1'), ['e0', 'e1']);
    expect(find.text(fr.orderListChanged), findsOneWidget);
  });

  testWidgets('alternating keeps the sequence first', (tester) async {
    final playlists = _list(['Lina', 'Lina', 'Lina', 'Noah']);
    playlists.fix('r1', ['e0', 'e1', 'e2', 'e3']);
    playlists.freezes['r1']!.$2.removeAll(['e1', 'e2', 'e3']);
    await _open(tester, playlists);
    await _press(tester, find.byKey(const ValueKey('playlist-alternate')));
    await _press(tester, find.byKey(const ValueKey('alternate-apply')));
    expect(playlists.reorders.single.$2, ['e0', 'e1', 'e3', 'e2']);
    expect(_order(playlists), 'abdc');
  });

  testWidgets('a frozen row says so; the banner is a heading', (tester) async {
    final handle = tester.ensureSemantics();
    final playlists = _list(['Lina', 'Noah']);
    playlists.fix('r1', ['e0', 'e1']);
    await _open(tester, playlists);
    await tester.ensureVisible(find.text('Film b'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('Film b')),
      isSemantics(
        value: fr.frozen,
        label: '2\nFilm b\n${fr.playlistBy('Noah')}',
      ),
    );
    expect(
      find.bySemanticsLabel(RegExp('^${RegExp.escape(fr.freezeTitle)}')),
      findsOneWidget,
    );
    handle.dispose();
  });

  testWidgets('freezing fails: the note, then Try again, then the lock', (
    tester,
  ) async {
    final playlists = _list(['Lina', 'Noah'])
      ..failures['freeze'] = const DataFailure(FailureKind.offline);
    await _open(tester, playlists);
    await _press(tester, find.byKey(_lock));
    expect(find.text(fr.orderNotChanged), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'playlist-note-action',
    );
    playlists.failures.remove('freeze');
    await _press(tester, find.text(fr.loadErrorRetry));
    expect(find.text(fr.freezeTitle), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'freeze');
  });

  /// Freezes, loses the answer and the read after it, then reads the page
  /// again behind the note, as a refresh would.
  Future<void> lostThenRead(
    WidgetTester tester,
    FakePlaylists playlists,
    void Function() meanwhile,
  ) async {
    final hold = playlists.holds['freeze'] = Completer<void>();
    await _press(tester, find.byKey(_lock));
    meanwhile();
    playlists.failures['freeze'] = const DataFailure(FailureKind.offline);
    playlists.failures['freezeState'] = const DataFailure(FailureKind.offline);
    hold.complete();
    await tester.pumpAndSettle();
    expect(find.text(fr.orderNotChanged), findsOneWidget);
    playlists.failures.clear();
    playlists.holds.clear();
    ProviderScope.containerOf(tester.element(find.byKey(_lock)))
        .invalidate(playlistProvider('r1'));
    await tester.pumpAndSettle();
    expect(find.text(fr.freezeTitle), findsOneWidget);
    expect(find.text(fr.orderNotChanged), findsOneWidget);
    await _press(tester, find.text(fr.loadErrorRetry));
  }

  testWidgets(
    'a freeze that went, its answer lost: Try again does not unfreeze',
    (tester) async {
      final playlists = _list(['Lina', 'Noah']);
      await _open(tester, playlists);
      await lostThenRead(
        tester,
        playlists,
        () => playlists.fix('r1', ['e0', 'e1']),
      );
      expect(playlists.calls.where((c) => c == 'unfreeze'), isEmpty);
      expect(playlists.frozenOf('r1'), ['e0', 'e1']);
      expect(find.text(fr.freezeTitle), findsOneWidget);
      expect(find.text(fr.orderNotChanged), findsNothing);
    },
  );

  testWidgets('frozen by someone else meanwhile: Try again keeps it frozen', (
    tester,
  ) async {
    final playlists = _list(['Lina', 'Noah']);
    await _open(tester, playlists);
    // Ours was lost before it arrived; Lina froze in between.
    await lostThenRead(
      tester,
      playlists,
      () => playlists.fix('r1', ['e0', 'e1'], by: 'Lina'),
    );
    expect(playlists.calls.where((c) => c == 'unfreeze'), isEmpty);
    expect(playlists.calls.where((c) => c == 'freeze'), hasLength(2));
    expect(playlists.frozenOf('r1'), ['e0', 'e1']);
    expect(find.textContaining('Par Lina'), findsOneWidget);
    expect(find.text(fr.orderNotChanged), findsNothing);
  });

  testWidgets('after a sequence of two, the first free title is 3, shown and '
      'said', (tester) async {
    final handle = tester.ensureSemantics();
    final playlists = _list(['Lina', 'Noah', 'Lina', 'Noah']);
    playlists.fix('r1', ['e0', 'e1', 'e2', 'e3']);
    playlists.freezes['r1']!.$2.removeAll(['e2', 'e3']);
    await _open(tester, playlists);
    await tester.ensureVisible(_moving('Film c'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(RoomOrder), matching: find.text('3')),
      findsOneWidget,
    );
    expect(
      tester.getSemantics(_moving('Film c')),
      isSemantics(label: '3\nFilm c\n${fr.playlistBy('Lina')}'),
    );
    tester.takeAnnouncements();
    await _press(tester, find.byKey(const ValueKey('playlist-options-d')));
    await _press(tester, find.byKey(const ValueKey('playlist-first')));
    expect([
      for (final said in tester.takeAnnouncements()) said.message,
    ], contains(fr.orderPosition('Film d', 3, 4)));
    handle.dispose();
  });

  testWidgets('without the server part, the freeze is never read', (
    tester,
  ) async {
    final playlists = _list(['Lina', 'Noah'])..freezable = false;
    await _open(tester, playlists);
    expect(playlists.calls, isNot(contains('freezeState')));
  });

  testWidgets('no lock without the server part, nor with nothing waiting', (
    tester,
  ) async {
    await _open(tester, _list(['Lina', 'Noah'])..freezable = false);
    expect(find.byKey(_lock), findsNothing);
    await _open(tester, FakePlaylists());
    expect(find.byKey(_lock), findsNothing);
  });

  for (final language in AppLanguage.values) {
    testWidgets(
      '${language.name}: 200 % text on 320 px, frozen: nothing overflows',
      (tester) async {
        final playlists = _list(['Lina', 'Noah', 'Lina']);
        playlists.fix('r1', ['e0', 'e1', 'e2']);
        playlists.add('r1', 'd', by: 'Noah');
        await _open(
          tester,
          playlists,
          language: language,
          size: const Size(320, 700),
          textScale: 2,
        );
        await tester.ensureVisible(find.byKey(_lock));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(touchProblems(tester), isEmpty);
      },
    );
  }

  testWidgets('in English, from 840 px: the lock with its word', (
    tester,
  ) async {
    final playlists = _list(['Lina', 'Noah']);
    await _open(
      tester,
      playlists,
      language: AppLanguage.en,
      size: const Size(1280, 800),
    );
    expect(
      find.descendant(of: find.byKey(_lock), matching: find.text(en.freeze)),
      findsOneWidget,
    );
    await _press(tester, find.byKey(_lock));
    expect(find.text(en.freezeTitle), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(_lock), matching: find.text(en.unfreeze)),
      findsOneWidget,
    );
  });
}
