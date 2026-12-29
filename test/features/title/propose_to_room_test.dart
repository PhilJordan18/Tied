import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/app/tied_app.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/playlist_repository.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/rooms/room_playlist.dart' show NoteBox;
import 'package:tied/features/rooms/room_provider.dart';
import 'package:tied/features/title/propose_to_room.dart';
import 'package:tied/l10n/app_localizations.dart';
import 'package:tied/session/session_gate.dart';
import 'package:tied/theme/appearance_mode.dart';
import 'package:tied/theme/tied_theme.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';
import '../rooms/playlist_support.dart';
import '../rooms/support.dart';

final fr = l10nOf(AppLanguage.fr);
const _offline = DataFailure(FailureKind.offline);
final _button = find.byKey(const ValueKey('propose-to-room'));
Finder _room(String id) => find.byKey(ValueKey('propose-room-$id'));

/// What the page was asked to open.
final _asked = <String>[];

Future<void> _open(
  WidgetTester tester,
  FakeServer server,
  FakePlaylists playlists, {
  AppLanguage language = AppLanguage.fr,
  Size size = const Size(390, 844),
  double textScale = 1,
  AppearanceMode mode = AppearanceMode.noirEtBlanc,
  FakeProfiles? profiles,
  bool shown = true,
}) async {
  _asked.clear();
  setWindow(tester, size, textScale: textScale);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionGateProvider.overrideWithValue(MemorySessionGate(server.viewer)),
        roomsRepositoryProvider.overrideWithValue(server),
        playlistRepositoryProvider.overrideWithValue(playlists),
        workRepositoryProvider.overrideWithValue(playlists),
        playlistShownProvider.overrideWithValue(shown),
        profileRepositoryProvider.overrideWithValue(
          profiles ?? FakeProfiles('Phil'),
        ),
      ],
      child: MaterialApp(
        theme: tiedTheme(mode),
        locale: language.locale,
        localizationsDelegates: TiedApp.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ProposeToRoom(
            workId: 'w',
            onNewRoom: () => _asked.add('room'),
            onNameNeeded: () => _asked.add('name'),
            onSignIn: () => _asked.add('sign-in'),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

FakeServer _twoRooms() => FakeServer()
  ..addRoom('r1', 'Les Corbeaux', others: 1)
  ..addRoom('r2', 'Nous deux', others: 1);

bool _enabled(WidgetTester tester, Finder finder) =>
    tester.widget<ButtonStyleButton>(finder).enabled;

void main() {
  setUpAll(loadTiedFonts);

  for (final language in AppLanguage.values) {
    testWidgets('$language, by screen reader: choose a room, and it is '
        'proposed there', (tester) async {
      final handle = tester.ensureSemantics();
      final labels = l10nOf(language);
      final playlists = FakePlaylists();
      await _open(tester, _twoRooms(), playlists, language: language);
      tester.semantics.tap(find.semantics.byLabel(labels.playlistProposeTo));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(labels.playlistWhichRoom), findsOneWidget);
      tester.semantics.tap(find.semantics.byLabel('Nous deux'));
      await tester.pumpAndSettle();
      expect(playlists.lists['r2']!.single.workId, 'w');
      expect(playlists.lists['r1'], isNull);
      expect(find.text(labels.playlistProposedIn('Nous deux')), findsOneWidget);
      expect(_room('r2'), findsNothing);
      handle.dispose();
    });
  }

  testWidgets('proposed: outlined, still there for another room, and it keeps '
      'the keyboard focus', (tester) async {
    await _open(tester, _twoRooms(), FakePlaylists());
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final height = tester.getSize(_button).height;
    await _press(tester, _room('r2'));
    expect(tester.widget(_button), isA<OutlinedButton>());
    expect(tester.getSize(_button).height, height);
    expect(Focus.of(tester.element(find.byIcon(Icons.check))).hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_enabled(tester, _room('r1')), isTrue);
  });

  testWidgets('a taken room says by whom, and cannot be chosen', (
    tester,
  ) async {
    final playlists = FakePlaylists()
      ..add('r1', 'w')
      // Someone else has the same name as the viewer.
      ..add('r2', 'w', by: 'Phil', mine: true);
    final server = _twoRooms()..addRoom('r3', 'Dimanche', others: 1);
    playlists.started['r3'] = 'Noah';
    await _open(tester, server, playlists);
    await _press(tester, _button);
    expect(find.text(fr.playlistAlreadyBy('Lina')), findsOneWidget);
    expect(find.text(fr.playlistAlreadyByYou), findsOneWidget);
    expect(find.text(fr.playlistAlreadyBy('Noah')), findsOneWidget);
    for (final id in ['r1', 'r2', 'r3']) {
      expect(_enabled(tester, _room(id)), isFalse);
    }
  });

  testWidgets('an archived room is not offered', (tester) async {
    final server = _twoRooms();
    server.all['r2'] = (
      room: Room(
        id: 'r2',
        name: 'Nous deux',
        archivedAt: DateTime(2026, 12, 24),
      ),
      members: server.all['r2']!.members,
    );
    await _open(tester, server, FakePlaylists());
    await _press(tester, _button);
    expect(_room('r1'), findsOneWidget);
    expect(_room('r2'), findsNothing);
  });

  testWidgets('no room yet: the way to create one', (tester) async {
    await _open(tester, FakeServer(), FakePlaylists());
    await _press(tester, _button);
    expect(find.bySemanticsLabel(fr.playlistNoRoom), findsOneWidget);
    await _press(tester, find.text(fr.roomCreate));
    expect(_asked, ['room']);
    expect(find.text(fr.roomCreate), findsNothing);
  });

  testWidgets('someone was faster: the room says who', (tester) async {
    final playlists = FakePlaylists();
    await _open(tester, _twoRooms(), playlists);
    await _press(tester, _button);
    playlists.add('r1', 'w');
    await _press(tester, _room('r1'));
    expect(find.text(fr.playlistAlreadyBy('Lina')), findsOneWidget);
    expect(_enabled(tester, _room('r1')), isFalse);
    expect(_enabled(tester, _room('r2')), isTrue);
    expect(find.text(fr.playlistNotProposed), findsNothing);
  });

  testWidgets('not proposed yet, then tried again in the same room', (
    tester,
  ) async {
    final playlists = FakePlaylists()..failures['propose'] = _offline;
    await _open(tester, _twoRooms(), playlists);
    await _press(tester, _button);
    await _press(tester, _room('r2'));
    // Boxed, not a caption of the room above it.
    expect(
      find.ancestor(
        of: find.text(fr.playlistNotProposed),
        matching: find.byType(NoteBox),
      ),
      findsOneWidget,
    );
    playlists.failures.clear();
    await _press(tester, find.text(fr.loadErrorRetry));
    expect(playlists.lists['r2'], hasLength(1));
    expect(find.text(fr.playlistProposedIn('Nous deux')), findsOneWidget);
  });

  testWidgets('the connection drops: not proposed, and the rooms stay', (
    tester,
  ) async {
    final playlists = FakePlaylists();
    await _open(tester, _twoRooms(), playlists);
    await _press(tester, _button);
    playlists.failures
      ..['propose'] = _offline
      ..['proposedIn'] = _offline;
    await _press(tester, _room('r2'));
    expect(find.text(fr.playlistNotProposed), findsOneWidget);
    expect(find.text(fr.playlistRoomsError), findsNothing);
    expect(_room('r2'), findsOneWidget);
  });

  testWidgets('one request at a time; closing meanwhile says nothing', (
    tester,
  ) async {
    final playlists = FakePlaylists()..holds['propose'] = Completer();
    await _open(tester, _twoRooms(), playlists);
    await _press(tester, _button);
    await tester.tap(_room('r1'));
    await tester.pump();
    expect(find.text(fr.playlistSending), findsOneWidget);
    expect(_enabled(tester, _room('r2')), isFalse);
    await tester.tap(find.text(fr.sheetCancel));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    playlists.holds['propose']!.complete();
    await tester.pumpAndSettle();
    expect(playlists.calls.where((call) => call == 'propose'), hasLength(1));
    expect(find.text(fr.playlistProposeTo), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('refused for good: a short line and no retry', (tester) async {
    final playlists = FakePlaylists()
      ..failures['propose'] = const PlaylistRefused(
        PlaylistRefusal.unavailable,
      );
    await _open(tester, _twoRooms(), playlists);
    await _press(tester, _button);
    await _press(tester, _room('r1'));
    expect(find.text(fr.playlistNotPossible), findsOneWidget);
    expect(find.text(fr.loadErrorRetry), findsNothing);
  });

  testWidgets('no display name: the page that asks for it', (tester) async {
    final playlists = FakePlaylists()
      ..failures['propose'] = const PlaylistRefused(
        PlaylistRefusal.displayNameRequired,
      );
    await _open(tester, _twoRooms(), playlists, profiles: FakeProfiles());
    await _press(tester, _button);
    await _press(tester, _room('r1'));
    expect(_asked, ['name']);
    expect(_room('r1'), findsNothing);
  });

  testWidgets('a session that ended: sign in again', (tester) async {
    final playlists = FakePlaylists()
      ..failures['propose'] = const DataFailure(FailureKind.authExpired);
    await _open(tester, _twoRooms(), playlists);
    await _press(tester, _button);
    await _press(tester, _room('r1'));
    await _press(tester, find.text(fr.errorSignInAgain));
    expect(_asked, ['sign-in']);
  });

  testWidgets('rooms that cannot be read, then can', (tester) async {
    final playlists = FakePlaylists()..failures['proposedIn'] = _offline;
    await _open(tester, _twoRooms(), playlists);
    await _press(tester, _button);
    expect(find.text(fr.playlistRoomsError), findsOneWidget);
    playlists.failures.clear();
    await _press(tester, find.text(fr.loadErrorRetry));
    expect(_room('r1'), findsOneWidget);
    expect(
      Focus.of(tester.element(find.text(fr.sheetCancel))).hasPrimaryFocus,
      isTrue,
    );
  });

  testWidgets('switched off, there is no button', (tester) async {
    await _open(tester, _twoRooms(), FakePlaylists(), shown: false);
    expect(_button, findsNothing);
  });

  for (final mode in AppearanceMode.values) {
    testWidgets('$mode: long names at 320 px, text doubled', (tester) async {
      final server = FakeServer();
      for (var i = 0; i < 6; i++) {
        server.addRoom('r$i', 'La compagnie des insomniaques $i', others: 1);
      }
      final playlists = FakePlaylists()
        ..add('r5', 'w', by: 'Maximilienne-Alexandrine');
      await _open(
        tester,
        server,
        playlists,
        size: const Size(320, 640),
        textScale: 2,
        mode: mode,
      );
      await _press(tester, _button);
      await tester.ensureVisible(_room('r5'));
      await tester.pumpAndSettle();
      await _press(tester, _room('r0'));
      expect(tester.takeException(), isNull);
      expect(playlists.lists['r0'], hasLength(1));
    });
  }

  testWidgets('the answer is lost, not the proposal: said as proposed', (
    tester,
  ) async {
    final playlists = _LostAnswer();
    await _open(tester, _twoRooms(), playlists);
    await _press(tester, _button);
    await _press(tester, _room('r2'));
    expect(find.text(fr.playlistProposedIn('Nous deux')), findsOneWidget);
    expect(_room('r2'), findsNothing);
  });

  testWidgets('a name is asked for while there is one: no trip to its page', (
    tester,
  ) async {
    final playlists = FakePlaylists()
      ..failures['propose'] = const PlaylistRefused(
        PlaylistRefusal.displayNameRequired,
      );
    await _open(tester, _twoRooms(), playlists);
    await _press(tester, _button);
    await _press(tester, _room('r2'));
    expect(_asked, isEmpty);
    expect(find.text(fr.playlistNotPossible), findsOneWidget);
  });

  testWidgets('the list of a room that is open is read again', (tester) async {
    final playlists = FakePlaylists();
    await _open(tester, _twoRooms(), playlists);
    final container = ProviderScope.containerOf(tester.element(_button));
    final room = container.listen(playlistProvider('r2'), (_, _) {});
    await tester.pumpAndSettle();
    expect(room.read().value!.entries, isEmpty);
    await _press(tester, _button);
    await _press(tester, _room('r2'));
    expect(room.read().value!.entries.single.workId, 'w');
  });
}

/// Takes the proposal, and its answer never comes.
class _LostAnswer extends FakePlaylists {
  @override
  Future<void> propose(String roomId, String workId) async {
    await super.propose(roomId, workId);
    throw _offline;
  }
}
