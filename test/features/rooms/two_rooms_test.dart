import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/history_repository.dart';
import 'package:tied/data/invitations_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/data/work_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/sessions/pending_session_store.dart';
import 'package:tied/features/sessions/pending_sessions.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';
import '../history/history_support.dart';
import '../home/home_support.dart';
import '../sessions/confirm_session_test.dart' show FakeSessions;
import 'playlist_support.dart';
import 'support.dart';

final fr = l10nOf(AppLanguage.fr);
const _offline = DataFailure(FailureKind.offline);

/// The past of each room, on its own server.
class _Pasts extends Fake implements HistoryRepository {
  _Pasts(this.rooms);
  final Map<String, FakeHistory> rooms;

  @override
  Future<List<PastSession>> sessions(
    String roomId, {
    required String? before,
  }) => rooms[roomId]!.sessions(roomId, before: before);

  @override
  Future<int?> resume(String cycleId) async => null;

  @override
  Future<List<int>> toCatchUp(
    String cycleId, {
    required String memberId,
  }) async => const [];

  @override
  Future<Map<String, PastWork>> works(Set<String> workIds) =>
      rooms['r1']!.works(workIds);
}

/// The evening of the first room, with the titles that the lists name.
class _Evening extends FakeSessions {
  @override
  Future<Map<String, WorkTitles>> titles(Set<String> workIds) async => {
    for (final id in workIds) id: WorkTitles(title: 'Film $id'),
  };
}

/// One person in two rooms. Everything of the first one has a name that the
/// second one does not have: Corbeaux, Lina, Film a and b, Titre a.
class _Two {
  _Two() {
    server
      ..addRoom('r1', 'Corbeaux')
      ..addRoom('r2', 'Dimanche');
    for (final (room, name) in [('r1', 'Lina'), ('r2', 'Zoé')]) {
      server.all[room]!.members.add(
        FakeServer.member(name, name, MemberRole.member),
      );
    }
    lists
      ..play('r1', 'a')
      ..add('r1', 'b')
      ..add('r1', 'c')
      ..play('r2', 'x', resume: 7)
      ..add('r2', 'y', by: 'Zoé')
      ..add('r2', 'z', by: 'Zoé');
  }

  /// Its creator let people in with a link in the first room only.
  final server = FakeServer()
    ..links['r1'] = [
      Invitation(
        id: 'link0',
        expiresAt: DateTime.utc(2026, 12, 29, 12),
        state: InvitationState.live,
      ),
    ];
  final lists = FakePlaylists();
  final pasts = {
    'r1': FakeHistory([
      past('s1', others: ['Lina']),
    ]),
    'r2': FakeHistory([
      past('s2', cycle: 'x1', others: ['Zoé']),
    ]),
  };
  final sessions = _Evening();

  Future<void> open(WidgetTester tester, String at) => pumpApp(
    tester,
    language: AppLanguage.fr,
    location: at,
    session: MemorySessionGate(server.viewer),
    size: const Size(390, 1600),
    settle: false,
    overrides: [
      roomsRepositoryProvider.overrideWithValue(server),
      invitationsRepositoryProvider.overrideWithValue(server),
      joinRequestsRepositoryProvider.overrideWithValue(server),
      playlistRepositoryProvider.overrideWithValue(lists),
      workRepositoryProvider.overrideWithValue(lists),
      historyRepositoryProvider.overrideWithValue(_Pasts(pasts)),
      playlistShownProvider.overrideWithValue(true),
      roomTitlesAvailableProvider.overrideWithValue(false),
    ],
  );

  /// Holds the next answers of the read [name], which already left.
  Completer<void> hold(String name) {
    final held = Completer<void>();
    _holds(name)[name] = held;
    return held;
  }

  /// From now on [name] is answered at once.
  void free(String name) => _holds(name).remove(name);

  Map<String, Completer<void>> _holds(String name) => switch (name) {
    'first' => pasts['r1']!.holds,
    'current' || 'playlist' || 'titles' || 'move' => lists.holds,
    _ => server.holds,
  };
}

void _go(WidgetTester tester, String path) =>
    GoRouter.of(tester.element(find.byType(Navigator).last)).go(path);

/// All that is written on the page, and all that a screen reader says of it.
String _all(WidgetTester tester) {
  final said = StringBuffer();
  void read(SemanticsNode node) {
    said.writeln(node.label);
    node.visitChildren((child) {
      read(child);
      return true;
    });
  }

  read(
    tester.binding.renderViews.single.owner!.semanticsOwner!.rootSemanticsNode!,
  );
  for (final text in tester.widgetList<Text>(find.byType(Text))) {
    said.writeln(text.data ?? text.textSpan?.toPlainText());
  }
  return said.toString();
}

final _ofTheFirst = RegExp(
  'Corbeaux|Lina|Film [abc]|Titre a|Frieren',
  caseSensitive: false,
);

void _onlyTheSecond(WidgetTester tester) {
  expect(_all(tester), isNot(contains(_ofTheFirst)));
  expect(find.text(fr.linkEndLong), findsNothing);
  expect(find.text(fr.loadErrorTitle), findsNothing);
  expect(find.text(fr.loadErrorRetry), findsNothing);
}

List<String> _announced(WidgetTester tester) => [
  for (final said in tester.takeAnnouncements()) said.message,
];

void main() {
  setUpAll(loadTiedFonts);

  group('an answer of a room that comes once another one is open', () {
    for (final (read, page, own) in [
      ('room', '', 'Dimanche'),
      ('members', '', 'Zoé'),
      ('newest', '', 'Dimanche'),
      ('waiting', '', 'Dimanche'),
      ('current', '', 'Film x'),
      ('playlist', '', 'Film y'),
      ('titles', '', 'Film y'),
      ('members', '/members', 'Zoé'),
      ('current', '/history', 'Titre x'),
      ('first', '/history', 'Titre x'),
    ]) {
      for (final fails in [false, true]) {
        testWidgets('$read${page.isEmpty ? '' : ' of $page'}, '
            '${fails ? 'an error' : 'late'}', (tester) async {
          final two = _Two();
          two.server.asked('r1', ['Lina B.']);
          final late = two.hold(read);
          await two.open(tester, '/rooms/r1$page');
          await tester.pump(const Duration(seconds: 1));
          two.free(read);
          _go(tester, '/rooms/r2$page');
          await tester.pumpAndSettle();
          tester.takeAnnouncements();
          _onlyTheSecond(tester);

          fails ? late.completeError(_offline) : late.complete();
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          _onlyTheSecond(tester);
          expect(_all(tester), contains(own));
          expect(_announced(tester), isEmpty);

          _go(tester, '/rooms/r1$page');
          await tester.pumpAndSettle();
          expect(_all(tester), contains(_ofTheFirst));
          if (page.isEmpty) expect(find.text(fr.linkEndLong), findsOneWidget);
          expect(_all(tester), isNot(contains(RegExp('Dimanche|Zoé'))));
          expect(find.text(fr.loadErrorRetry), findsNothing);
        });
      }
    }
  });

  group('an action in a room, answered once another one is open', () {
    for (final fails in [false, true]) {
      testWidgets('a move, ${fails ? 'not done' : 'done'}', (tester) async {
        final two = _Two();
        await two.open(tester, '/rooms/r1');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('playlist-options-c')));
        await tester.pumpAndSettle();
        final late = two.hold('move');
        await tester.tap(find.byKey(const ValueKey('playlist-first')));
        await tester.pump(const Duration(seconds: 1));
        expect(two.lists.moves, hasLength(1));
        _go(tester, '/rooms/r2');
        await tester.pumpAndSettle();
        tester.takeAnnouncements();

        fails ? late.completeError(_offline) : late.complete();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        _onlyTheSecond(tester);
        expect(find.text(fr.orderNotChanged), findsNothing);
        expect(_announced(tester), isEmpty);
        expect(two.lists.lists['r2']!.map((e) => e.workId), ['y', 'z']);
      });

      testWidgets('a link, ${fails ? 'not made' : 'made'}', (tester) async {
        final two = _Two();
        // Otherwise the page asks first whether to replace the one there.
        two.server.links.clear();
        await two.open(tester, '/rooms/r1');
        await tester.pumpAndSettle();
        final late = two.hold('create');
        await tester.tap(find.byKey(const ValueKey('link-create')));
        await tester.pump(const Duration(seconds: 1));
        expect(two.server.calls, contains('create'));
        _go(tester, '/rooms/r2');
        await tester.pumpAndSettle();
        tester.takeAnnouncements();

        fails ? late.completeError(_offline) : late.complete();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        _onlyTheSecond(tester);
        expect(heading(tester), 'Dimanche');
        expect(find.byKey(const ValueKey('link-create')), findsOneWidget);
        expect(_announced(tester), isEmpty);
      });

      testWidgets('an evening, ${fails ? 'not saved' : 'saved'}', (
        tester,
      ) async {
        final two = _Two();
        final server = two.server;
        await pumpApp(
          tester,
          language: AppLanguage.fr,
          location: '/rooms/r1/session',
          session: MemorySessionGate(server.viewer),
          size: const Size(390, 1600),
          overrides: [
            roomsRepositoryProvider.overrideWithValue(server),
            invitationsRepositoryProvider.overrideWithValue(server),
            joinRequestsRepositoryProvider.overrideWithValue(server),
            playlistRepositoryProvider.overrideWithValue(two.lists),
            workRepositoryProvider.overrideWithValue(two.sessions),
            sessionsRepositoryProvider.overrideWithValue(two.sessions),
            pendingSessionStoreProvider.overrideWithValue(
              MemoryPendingSessionStore(),
            ),
            playlistShownProvider.overrideWithValue(true),
            roomTitlesAvailableProvider.overrideWithValue(false),
          ],
        );
        Future<void> press(String words) async {
          final button = find.widgetWithText(FilledButton, words);
          await tester.ensureVisible(button);
          await tester.pumpAndSettle();
          await tester.tap(button);
        }

        await press(fr.sessionContinue);
        await tester.pumpAndSettle();
        final late = two.sessions.hold = Completer<void>();
        await press(fr.sessionConfirm);
        await tester.pump(const Duration(seconds: 1));
        expect(two.sessions.sent, hasLength(1));
        _go(tester, '/rooms/r2');
        await tester.pumpAndSettle();
        tester.takeAnnouncements();

        fails ? late.completeError(_offline) : late.complete();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        _onlyTheSecond(tester);
        expect(_announced(tester), isEmpty);
        expect(_all(tester), contains('Film y'));
        expect(find.text(fr.pendingTag), findsNothing);
      });
    }
  });

  testWidgets('a link to a room opens it over another one', (tester) async {
    final two = _Two();
    await two.open(tester, '/rooms/r1');
    await tester.pumpAndSettle();
    expect(heading(tester), 'Corbeaux');
    // What the platform sends when a link is opened.
    await tester.binding.handlePushRoute('/rooms/r2');
    await tester.pumpAndSettle();
    expect(location(tester), '/rooms/r2');
    expect(heading(tester), 'Dimanche');
    _onlyTheSecond(tester);
  });

  group('the longest name a room can have, at 320', () {
    // 120 characters: what `rooms.name` accepts.
    final names = {
      'no space': 'Corbeauxdudimanche' * 6 + 'Corbeauxdudi',
      'accents and emoji': 'Été à Orléans 🎌 ' * 7 + 'Noël été',
    };
    for (final MapEntry(key: kind, value: name) in names.entries) {
      for (final scale in [1.0, 2.0]) {
        for (final language in AppLanguage.values) {
          testWidgets('$kind, text x$scale (${language.name})', (tester) async {
            expect(name.runes, hasLength(120));
            final two = _Two();
            two.server
              ..all.clear()
              ..addRoom('r1', name, others: 3);
            for (final at in ['/rooms', '/rooms/r1', '/']) {
              await pumpApp(
                tester,
                language: language,
                location: at,
                session: MemorySessionGate(two.server.viewer),
                size: const Size(320, 640),
                textScale: scale,
                destinations: null,
                overrides: [
                  roomsRepositoryProvider.overrideWithValue(two.server),
                  invitationsRepositoryProvider.overrideWithValue(two.server),
                  joinRequestsRepositoryProvider.overrideWithValue(two.server),
                  playlistRepositoryProvider.overrideWithValue(two.lists),
                  workRepositoryProvider.overrideWithValue(two.lists),
                  resumesRepositoryProvider.overrideWithValue(
                    HomeResumes(
                      FakeHome()
                        ..cards = [
                          inRoom(name, work: 'a', resume: 6),
                          inRoom(name, work: 'b'),
                        ],
                    ),
                  ),
                  historyRepositoryProvider.overrideWithValue(
                    HomeHistory(FakeHome()),
                  ),
                  playlistShownProvider.overrideWithValue(true),
                  roomTitlesAvailableProvider.overrideWithValue(false),
                ],
              );
              expect(tester.takeException(), isNull, reason: at);
              final shown = find.byWidgetPredicate(
                (w) => w is Text && w.data?.toUpperCase() == name.toUpperCase(),
                skipOffstage: false,
              );
              expect(shown, findsWidgets, reason: at);
              for (final text in shown.evaluate()) {
                final box = text.findRenderObject()! as RenderBox;
                final left = box.localToGlobal(Offset.zero).dx;
                expect(left, greaterThanOrEqualTo(0), reason: at);
                expect(left + box.size.width, lessThanOrEqualTo(320));
                final paragraph =
                    find
                            .descendant(
                              of: find.byWidget(text.widget),
                              matching: find.byType(RichText),
                              skipOffstage: false,
                            )
                            .evaluate()
                            .first
                            .findRenderObject()!
                        as RenderParagraph;
                expect(paragraph.didExceedMaxLines, isFalse, reason: at);
              }
              // Under the name, the page still opens and acts.
              final next = switch (at) {
                '/rooms' => find.byKey(const ValueKey('room-card-r1')),
                '/' => find.byKey(const ValueKey('home-main')),
                _ => find.byKey(const ValueKey('room-members')),
              };
              await tester.ensureVisible(next);
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull, reason: at);
              await tester.tap(next);
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull, reason: at);
              expect(location(tester), isNot(at));
              await tester.pumpWidget(const SizedBox());
            }
          });
        }
      }
    }
  });
}
