import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/l10n.dart';
import '../../support/touch.dart';
import 'playlist_support.dart';
import 'support.dart';

final fr = l10nOf(AppLanguage.fr);
final en = l10nOf(AppLanguage.en);
const _alternate = ValueKey('playlist-alternate');
const _apply = ValueKey('alternate-apply');
const _cancel = ValueKey('alternate-cancel');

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

/// Stocks of 5, 2 and 1: Lina's a–e, Noah's f and g, Sami's h. Entries e0–e7.
FakePlaylists _uneven() {
  final playlists = FakePlaylists();
  for (final (work, by) in [
    ('a', 'Lina'),
    ('b', 'Lina'),
    ('c', 'Lina'),
    ('d', 'Lina'),
    ('e', 'Lina'),
    ('f', 'Noah'),
    ('g', 'Noah'),
    ('h', 'Sami'),
  ]) {
    playlists.add('r1', work, by: by);
  }
  return playlists;
}

String _order(FakePlaylists playlists) =>
    playlists.lists['r1']!.map((e) => e.workId).join();

Future<void> _preview(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(_alternate));
  await tester.tap(find.byKey(_alternate));
  await tester.pumpAndSettle();
}

/// The buttons are under both lists: scrolled to first.
Future<void> _press(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(key));
}

void main() {
  testWidgets('5/2/1: the preview, then Apply, in the order A B C A B A A A', (
    tester,
  ) async {
    final playlists = _uneven();
    await _open(tester, playlists);
    await _preview(tester);

    expect(find.text(fr.alternateBefore.toUpperCase()), findsOneWidget);
    expect(find.text(fr.alternateAfter.toUpperCase()), findsOneWidget);
    // Noah's f goes from 6th to 2nd, Lina's b from 2nd to 4th.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('alternate-after-e5')),
        matching: find.text(fr.alternateUp(4)),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('alternate-after-e1')),
        matching: find.text(fr.alternateDown(2)),
      ),
      findsOneWidget,
    );
    // Nothing sent before Apply.
    expect(playlists.reorders, isEmpty);

    tester.takeAnnouncements();
    await _press(tester, _apply);
    await tester.pumpAndSettle();
    expect(_order(playlists), 'afhbgcde');
    expect(playlists.reorders.single.$1, [for (var i = 0; i < 8; i++) 'e$i']);
    expect([
      for (final said in tester.takeAnnouncements()) said.message,
    ], contains(fr.alternateDone));
    expect(find.text(fr.orderListChanged), findsNothing);
    final focus = FocusManager.instance.primaryFocus;
    expect(focus?.debugLabel, 'alternate');
  });

  testWidgets('Cancel sends nothing and gives the focus back', (tester) async {
    final playlists = _uneven();
    await _open(tester, playlists);
    await _preview(tester);
    await _press(tester, _cancel);
    await tester.pumpAndSettle();
    expect(playlists.reorders, isEmpty);
    expect(_order(playlists), 'abcdefgh');
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'alternate');
  });

  testWidgets('already in turn: it says so and offers no Apply', (
    tester,
  ) async {
    final playlists = FakePlaylists()
      ..add('r1', 'a', by: 'Lina')
      ..add('r1', 'b', by: 'Noah')
      ..add('r1', 'c', by: 'Lina');
    await _open(tester, playlists);
    await _preview(tester);
    expect(find.text(fr.alternateSame), findsOneWidget);
    expect(find.byKey(_apply), findsNothing);
    expect(find.text(fr.sheetClose), findsOneWidget);
  });

  testWidgets('one proposer only: nothing to change', (tester) async {
    final playlists = FakePlaylists()
      ..add('r1', 'a', by: 'Lina')
      ..add('r1', 'b', by: 'Lina');
    await _open(tester, playlists);
    await _preview(tester);
    expect(find.text(fr.alternateSame), findsOneWidget);
    expect(find.byKey(_apply), findsNothing);
  });

  testWidgets('back in the app during the read: it says so, with a retry', (
    tester,
  ) async {
    final playlists = _uneven();
    await _open(tester, playlists);
    final hold = playlists.holds['groups'] = Completer<void>();
    await tester.ensureVisible(find.byKey(_alternate));
    await tester.tap(find.byKey(_alternate));
    await tester.pump();
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.pump();
    }
    hold.complete();
    playlists.holds.remove('groups');
    await tester.pumpAndSettle();
    expect(find.byKey(_apply), findsNothing);
    expect(find.text(fr.orderNotChanged), findsOneWidget);
    await tester.tap(find.text(fr.loadErrorRetry));
    await tester.pumpAndSettle();
    expect(find.byKey(_apply), findsOneWidget);
  });

  testWidgets('a title proposed during the read: no sheet, it says so', (
    tester,
  ) async {
    final playlists = _uneven();
    await _open(tester, playlists);
    final hold = playlists.holds['groups'] = Completer<void>();
    await tester.ensureVisible(find.byKey(_alternate));
    await tester.tap(find.byKey(_alternate));
    await tester.pump();
    playlists.add('r1', 'i', by: 'Noah');
    hold.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(_apply), findsNothing);
    expect(find.text(fr.orderListChanged), findsOneWidget);
    expect(find.text('Film i'), findsOneWidget);
  });

  testWidgets('the list moved since the preview: nothing changes, it says so', (
    tester,
  ) async {
    final playlists = _uneven();
    await _open(tester, playlists);
    await _preview(tester);
    // Someone moves a title while the sheet is open.
    playlists.place('r1', 'e7', null);
    await _press(tester, _apply);
    await tester.pumpAndSettle();
    expect(_order(playlists), 'habcdefg');
    expect(find.text(fr.orderListChanged), findsOneWidget);
  });

  testWidgets('a lost answer after the order went through is a success', (
    tester,
  ) async {
    final playlists = _uneven();
    await _open(tester, playlists);
    await _preview(tester);
    final hold = playlists.holds['reorder'] = Completer<void>();
    await _press(tester, _apply);
    await tester.pump();
    final (base, order) = playlists.reorders.single;
    playlists.arrange('r1', base, order);
    playlists.failures['reorder'] = const DataFailure(FailureKind.offline);
    hold.complete();
    await tester.pumpAndSettle();
    expect(_order(playlists), 'afhbgcde');
    expect(find.text(fr.orderNotChanged), findsNothing);
  });

  testWidgets('who proposed what cannot be read: it says so, with a retry', (
    tester,
  ) async {
    final playlists = _uneven()
      ..failures['groups'] = const DataFailure(FailureKind.offline);
    await _open(tester, playlists);
    await tester.ensureVisible(find.byKey(_alternate));
    await tester.tap(find.byKey(_alternate));
    await tester.pumpAndSettle();
    expect(find.text(fr.orderNotChanged), findsOneWidget);
    expect(find.text(fr.loadErrorRetry), findsOneWidget);
    expect(find.byKey(_apply), findsNothing);
    // On the way to try again.
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'playlist-note-action',
    );
  });

  testWidgets('no button without the server part, nor for one title', (
    tester,
  ) async {
    final playlists = _uneven()..reorderable = false;
    await _open(tester, playlists);
    expect(find.byKey(_alternate), findsNothing);

    final one = FakePlaylists()..add('r1', 'a');
    await _open(tester, one);
    expect(find.byKey(_alternate), findsNothing);
  });

  testWidgets('the sheet opens on Cancel, and each row says who proposed it', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final playlists = _uneven();
    await _open(tester, playlists);
    await _preview(tester);
    final at = FocusManager.instance.primaryFocus!.context!;
    expect(at.findAncestorWidgetOfExactType<OutlinedButton>()?.key, _cancel);
    expect(
      find.bySemanticsLabel(
        RegExp(
          '^${RegExp.escape(fr.alternateRowSpoken(2, 'Film f', fr.playlistBy('Noah')))}'
          '.*${RegExp.escape(fr.alternateUp(4))}',
          dotAll: true,
        ),
      ),
      findsOneWidget,
    );
    handle.dispose();
  });

  testWidgets(
    '200 % text on 320 px: nothing overflows, every target is whole',
    (tester) async {
      final playlists = _uneven();
      await _open(tester, playlists, size: const Size(320, 700), textScale: 2);
      await tester.ensureVisible(find.byKey(_alternate));
      await tester.pumpAndSettle();
      expect(touchProblems(tester), isEmpty);
      await tester.tap(find.byKey(_alternate));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byKey(_cancel));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(touchProblems(tester), isEmpty);
    },
  );

  testWidgets('from 840 px the button shows its word', (tester) async {
    await _open(tester, _uneven(), size: const Size(1280, 800));
    expect(
      find.descendant(
        of: find.byKey(_alternate),
        matching: find.text(fr.alternate),
      ),
      findsOneWidget,
    );
    expect(touchProblems(tester), isEmpty);
  });

  testWidgets('in English, on a narrow phone', (tester) async {
    final playlists = _uneven();
    await _open(
      tester,
      playlists,
      language: AppLanguage.en,
      size: const Size(360, 780),
    );
    expect(find.byTooltip(en.alternate), findsOneWidget);
    await _preview(tester);
    expect(find.text(en.alternateUp(4)), findsOneWidget);
    expect(find.text(en.alternateDown(2)), findsWidgets);
    expect(find.text(en.alternateApply), findsOneWidget);
  });
}
