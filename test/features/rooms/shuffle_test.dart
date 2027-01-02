import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/rooms/shuffle.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/l10n.dart';
import '../../support/touch.dart';
import 'playlist_support.dart';
import 'support.dart';

final fr = l10nOf(AppLanguage.fr);
final en = l10nOf(AppLanguage.en);
const _shuffle = ValueKey('playlist-shuffle');
const _apply = ValueKey('alternate-apply');
const _cancel = ValueKey('alternate-cancel');

/// Each draw picks the last place left: `List.shuffle` then changes nothing.
class _Still implements Random {
  int draws = 0;
  @override
  int nextInt(int max) {
    draws++;
    return max - 1;
  }

  @override
  bool nextBool() => false;
  @override
  double nextDouble() => 0;
}

Future<void> _open(
  WidgetTester tester,
  FakePlaylists playlists, {
  Random? random,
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
      shuffleRandomProvider.overrideWithValue(random ?? _Still()),
    ],
  );
}

/// Titles a, b, c, d by Lina and Noah in turn; entries e0–e3.
FakePlaylists _four() {
  final playlists = FakePlaylists();
  for (final (i, work) in ['a', 'b', 'c', 'd'].indexed) {
    playlists.add('r1', work, by: i.isEven ? 'Lina' : 'Noah');
  }
  return playlists;
}

String _order(FakePlaylists playlists) =>
    playlists.lists['r1']!.map((e) => e.workId).join();

Future<void> _press(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

void main() {
  group('shuffled', () {
    test('never the same order, and it ends', () {
      final still = _Still();
      expect(shuffled(['a', 'b', 'c'], still), ['b', 'c', 'a']);
      expect(still.draws, lessThan(10));
      expect(shuffled(['a', 'b'], still), ['b', 'a']);
      expect(shuffled(['a'], still), ['a']);
    });

    test('the same titles, each once', () {
      final ids = [for (var i = 0; i < 20; i++) 'e$i'];
      for (var seed = 0; seed < 50; seed++) {
        final order = shuffled(ids, Random(seed));
        expect(order.toSet(), ids.toSet());
        expect(order, hasLength(ids.length));
        expect(order, isNot(ids));
      }
    });
  });

  testWidgets('the preview, then Cancel: nothing written, focus back', (
    tester,
  ) async {
    final playlists = _four();
    await _open(tester, playlists);
    final before = [...playlists.calls];
    await _press(tester, _shuffle);
    expect(find.text(fr.shuffle), findsWidgets);
    expect(find.text(fr.alternateAfter.toUpperCase()), findsOneWidget);
    await _press(tester, _cancel);
    // Reads only: nobody else could see the preview.
    expect(
      playlists.calls.skip(before.length),
      everyElement(isIn(['playlist', 'current', 'freezeState', 'titles'])),
    );
    expect(_order(playlists), 'abcd');
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'shuffle');
  });

  testWidgets('Apply sends the list as shown and the order previewed', (
    tester,
  ) async {
    final playlists = _four();
    await _open(tester, playlists);
    tester.takeAnnouncements();
    await _press(tester, _shuffle);
    await _press(tester, _apply);
    expect(playlists.reorders.single, (
      ['e0', 'e1', 'e2', 'e3'],
      ['e1', 'e2', 'e3', 'e0'],
    ));
    expect(_order(playlists), 'bcda');
    expect([
      for (final said in tester.takeAnnouncements()) said.message,
    ], contains(fr.shuffleDone));
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'shuffle');
  });

  testWidgets('a frozen sequence stays first; only the titles after it move', (
    tester,
  ) async {
    final playlists = _four();
    playlists.fix('r1', ['e0', 'e1', 'e2', 'e3']);
    playlists.freezes['r1']!.$2.removeAll(['e2', 'e3']);
    await _open(tester, playlists);
    await _press(tester, _shuffle);
    await _press(tester, _apply);
    expect(playlists.reorders.single.$2, ['e0', 'e1', 'e3', 'e2']);
    expect(_order(playlists), 'abdc');
  });

  testWidgets('the list moved since the preview: nothing sent again', (
    tester,
  ) async {
    final playlists = _four();
    await _open(tester, playlists);
    await _press(tester, _shuffle);
    playlists.add('r1', 'e', by: 'Noah');
    await _press(tester, _apply);
    expect(find.text(fr.orderListChanged), findsOneWidget);
    expect(playlists.reorders, hasLength(1));
    expect(_order(playlists), 'abcde');
  });

  testWidgets('frozen meanwhile: refused, the sequence kept', (tester) async {
    final playlists = _four();
    await _open(tester, playlists);
    await _press(tester, _shuffle);
    playlists.fix('r1', ['e0', 'e1', 'e2', 'e3'], by: 'Lina');
    await _press(tester, _apply);
    expect(find.text(fr.orderListChanged), findsOneWidget);
    expect(_order(playlists), 'abcd');
  });

  testWidgets('Try again sends the same order on the same base, no new draw', (
    tester,
  ) async {
    final playlists = _four()
      ..failures['reorder'] = const DataFailure(FailureKind.offline);
    final random = _Still();
    await _open(tester, playlists, random: random);
    await _press(tester, _shuffle);
    await _press(tester, _apply);
    expect(find.text(fr.orderNotChanged), findsOneWidget);
    final draws = random.draws;
    playlists.failures.remove('reorder');
    await tester.ensureVisible(find.text(fr.loadErrorRetry));
    await tester.tap(find.text(fr.loadErrorRetry));
    await tester.pumpAndSettle();
    expect(random.draws, draws);
    expect(playlists.reorders, hasLength(2));
    expect(playlists.reorders.last, playlists.reorders.first);
    expect(_order(playlists), 'bcda');
  });

  testWidgets('no button without the server part, nor for one free title', (
    tester,
  ) async {
    await _open(tester, _four()..reorderable = false);
    expect(find.byKey(_shuffle), findsNothing);
    final one = _four();
    one.fix('r1', ['e0', 'e1', 'e2', 'e3']);
    one.freezes['r1']!.$2.remove('e3');
    await _open(tester, one);
    expect(find.byKey(_shuffle), findsNothing);
  });

  for (final language in AppLanguage.values) {
    testWidgets('${language.name}: 200 % text on 320 px, three buttons', (
      tester,
    ) async {
      await _open(
        tester,
        _four(),
        language: language,
        size: const Size(320, 700),
        textScale: 2,
      );
      await tester.ensureVisible(find.byKey(_shuffle));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(touchProblems(tester), isEmpty);
      expect(
        find.byTooltip(language == AppLanguage.fr ? fr.shuffle : en.shuffle),
        findsOneWidget,
      );
    });
  }
}
