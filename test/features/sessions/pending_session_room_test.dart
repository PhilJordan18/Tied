import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/data/sessions_repository.dart';
import 'package:tied/features/language/app_language.dart';
import 'package:tied/features/sessions/pending_session_store.dart';
import 'package:tied/features/sessions/pending_sessions.dart';
import 'package:tied/session/session_gate.dart';

import '../../app/support.dart';
import '../../support/fonts.dart';
import '../../support/l10n.dart';
import '../rooms/playlist_support.dart';
import '../rooms/support.dart';

final fr = l10nOf(AppLanguage.fr);

/// The server of the last [_open].
late FakeServer _server;
final _card = find.byKey(const ValueKey('pending-session-r1'));
final _sendButton = find.byKey(const ValueKey('pending-send-button'));

class _Sessions implements SessionsRepository {
  Object answer = const DataFailure(FailureKind.offline);
  Object? found;
  var sent = 0;

  @override
  Future<ConfirmedSession> confirmSession({
    required String roomId,
    required String workId,
    required String? cycleId,
    required int resumeOrdinal,
    required Set<String> episodeIds,
    required Set<String> attendeeMembershipIds,
    required String key,
  }) async {
    sent++;
    if (answer case final ConfirmedSession saved) return saved;
    throw answer;
  }

  @override
  Future<String?> confirmation({
    required String roomId,
    required String key,
  }) async {
    if (found case final Exception failure) throw failure;
    return found as String?;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<(MemoryPendingSessionStore, _Sessions)> _open(
  WidgetTester tester,
) async {
  final server = _server = FakeServer()
    ..addRoom('r1', 'Les Corbeaux', role: MemberRole.member, others: 2);
  final members = server.all['r1']!.members;
  final lina = members.firstWhere((member) => member.id != server.viewer);
  final store = MemoryPendingSessionStore();
  await store.write(
    server.viewer,
    PendingSession(
      roomId: 'r1',
      roomName: 'Les Corbeaux',
      workId: 'z',
      cycleId: 'c1',
      resumeOrdinal: 6,
      episodeIds: const {'e6', 'e7'},
      episodeNumbers: const [6, 7],
      film: false,
      attendeeMembershipIds: {lina.membershipId},
      key: 'k1',
    ),
  );
  final sessions = _Sessions();
  final playlists = FakePlaylists()
    ..add('r1', 'a')
    ..play('r1', 'z', resume: 6);
  await pumpApp(
    tester,
    language: AppLanguage.fr,
    location: '/rooms/r1',
    session: MemorySessionGate(server.viewer),
    size: const Size(390, 1400),
    overrides: [
      roomsRepositoryProvider.overrideWithValue(server),
      invitationsRepositoryProvider.overrideWithValue(server),
      joinRequestsRepositoryProvider.overrideWithValue(server),
      playlistRepositoryProvider.overrideWithValue(playlists),
      workRepositoryProvider.overrideWithValue(playlists),
      playlistShownProvider.overrideWithValue(true),
      roomTitlesAvailableProvider.overrideWithValue(false),
      sessionsRepositoryProvider.overrideWithValue(sessions),
      pendingSessionStoreProvider.overrideWithValue(store),
    ],
  );
  return (store, sessions);
}

void main() {
  setUpAll(loadTiedFonts);

  testWidgets('a waiting evening: "Send the session" in place of "Confirm", '
      'and the card says what and who', (tester) async {
    await _open(tester);
    expect(find.byKey(const ValueKey('session-confirm')), findsNothing);
    expect(
      find.descendant(of: _sendButton, matching: find.text(fr.pendingSend)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _card, matching: find.text(fr.sessionNotSaved)),
      findsOneWidget,
    );
    final members = find.descendant(
      of: _card,
      matching: find.textContaining('Épisodes 6 à 7 · '),
    );
    expect(members, findsOneWidget);
  });

  testWidgets('no network: the evening stays and says so; then saved: '
      '"C’est noté" and the usual button is back', (tester) async {
    final (store, sessions) = await _open(tester);
    await tester.tap(_sendButton);
    await tester.pumpAndSettle();
    expect(find.text(fr.pendingNoNetwork), findsOneWidget);
    expect(store.read(FakeServer().viewer), contains('r1'));
    sessions.answer = ConfirmedSession(
      id: 's1',
      cycleId: 'c1',
      confirmedAt: DateTime.utc(2026, 12, 25),
      episodeIds: const ['e6', 'e7'],
      attendeeNames: const [],
      resumeOrdinal: 8,
      alreadyRecorded: false,
    );
    await tester.tap(_sendButton);
    await tester.pumpAndSettle();
    expect(sessions.sent, 2);
    expect(find.text(fr.pendingSaved), findsOneWidget);
    expect(_card, findsNothing);
    expect(find.byKey(const ValueKey('session-confirm')), findsOneWidget);
  });

  testWidgets('its session deleted since (#256): the drawn card, and the '
      'evening goes only once the card is closed', (tester) async {
    final (store, sessions) = await _open(tester);
    sessions.answer = const SessionRefused(SessionRefusal.deleted);
    await tester.tap(_sendButton);
    await tester.pumpAndSettle();
    final deleted = find.byKey(const ValueKey('pending-deleted-r1'));
    expect(
      find.descendant(
        of: deleted,
        matching: find.text(fr.sessionDeletedFromRoom),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: deleted,
        matching: find.textContaining('Épisodes 6 à 7 · '),
      ),
      findsOneWidget,
    );
    expect(store.read(FakeServer().viewer), contains('r1'));
    await tester.tap(find.byKey(const ValueKey('pending-deleted-close-r1')));
    await tester.pumpAndSettle();
    expect(deleted, findsNothing);
    expect(store.read(FakeServer().viewer), isEmpty);
    expect(find.byKey(const ValueKey('session-confirm')), findsOneWidget);
  });

  testWidgets('the card opens Send, Erase and Close; erasing an evening the '
      'server never got removes it', (tester) async {
    final (store, _) = await _open(tester);
    await tester.ensureVisible(_card);
    await tester.tap(_card);
    await tester.pumpAndSettle();
    expect(find.text(fr.pendingSend), findsNWidgets(2));
    expect(find.text(fr.sheetClose), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pending-erase')));
    await tester.pumpAndSettle();
    expect(_card, findsNothing);
    expect(store.read(FakeServer().viewer), isEmpty);
  });

  testWidgets('Close shuts the sheet and the room stays', (tester) async {
    await _open(tester);
    await tester.ensureVisible(_card);
    await tester.tap(_card);
    await tester.pumpAndSettle();
    await tester.tap(find.text(fr.sheetClose));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pending-erase')), findsNothing);
    expect(_card, findsOneWidget);
    expect(_sendButton, findsOneWidget);
  });

  testWidgets('a 404 on sending, the room closed meanwhile: read again, its '
      'page takes over', (tester) async {
    final (_, sessions) = await _open(tester);
    sessions.answer = const DataFailure(FailureKind.notFound);
    _server.all.remove('r1');
    await tester.tap(_sendButton);
    await tester.pumpAndSettle();
    expect(find.text(fr.roomClosedBody), findsOneWidget);
    expect(find.text(fr.pendingUnconfirmed), findsOneWidget);
  });

  testWidgets('a 404 on sending, the room still there: said with the words '
      'of a 404, the room stays', (tester) async {
    final (store, sessions) = await _open(tester);
    sessions.answer = const DataFailure(FailureKind.notFound);
    await tester.tap(_sendButton);
    await tester.pumpAndSettle();
    expect(find.text(fr.roomClosedBody), findsNothing);
    expect(find.text(fr.errorNotFound), findsOneWidget);
    expect(find.text(fr.pendingNoNetwork), findsNothing);
    expect(_sendButton, findsOneWidget);
    expect(store.read(_server.viewer), contains('r1'));
  });
}
