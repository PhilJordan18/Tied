import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/repository_providers.dart';
import 'package:tied/data/sessions_repository.dart';
import 'package:tied/features/rooms/room_provider.dart';
import 'package:tied/features/sessions/pending_session_store.dart';
import 'package:tied/features/sessions/pending_sessions.dart';
import 'package:tied/session/session_gate.dart';

/// Answers each send with the next of [answers]: a [ConfirmedSession], an
/// error to throw, or a future of either, for an answer that comes late.
class _Server implements SessionsRepository {
  final answers = <Object>[];
  final keys = <String>[];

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
    keys.add(key);
    var answer = answers.removeAt(0);
    if (answer is Future<Object>) answer = await answer;
    if (answer is ConfirmedSession) return answer;
    throw answer;
  }

  /// What `get_confirmation` answers: a session id, null, or an error.
  Object? found;

  @override
  Future<String?> confirmation({
    required String roomId,
    required String key,
  }) async {
    keys.add(key);
    if (found case final Exception failure) throw failure;
    return found as String?;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _saved = ConfirmedSession(
  id: 's1',
  cycleId: 'c1',
  confirmedAt: DateTime.utc(2026, 12, 25),
  episodeIds: const ['e6'],
  attendeeNames: const ['Lina'],
  resumeOrdinal: 7,
  alreadyRecorded: true,
);

PendingSession _evening(String key) => PendingSession(
  roomId: 'r1',
  roomName: 'Les Corbeaux',
  workId: 'w1',
  cycleId: 'c1',
  resumeOrdinal: 6,
  episodeIds: const {'e6'},
  episodeNumbers: const [6],
  film: false,
  attendeeMembershipIds: const {'m1'},
  key: key,
);

void main() {
  late _Server server;
  late MemoryPendingSessionStore store;
  late ProviderContainer container;

  setUp(() async {
    server = _Server();
    store = MemoryPendingSessionStore();
    await store.write('me', _evening('k1'));
    container = ProviderContainer(
      overrides: [
        sessionGateProvider.overrideWithValue(MemorySessionGate('me')),
        sessionsRepositoryProvider.overrideWithValue(server),
        pendingSessionStoreProvider.overrideWithValue(store),
        // The room re-read after an answer is not under test here.
        readRoomAgainProvider.overrideWithValue((_) {}),
        readPlaylistAgainProvider.overrideWithValue((_) {}),
      ],
    );
    addTearDown(container.dispose);
    // The room's page, which keeps the answer while it is shown.
    container.listen(pendingSendProvider('r1'), (_, _) {});
  });

  Future<PendingSendState> send() async {
    await container.read(pendingSendProvider('r1').notifier).send();
    return container.read(pendingSendProvider('r1'));
  }

  test('no network: the evening still waits; again: saved with the same '
      'key, then gone from the device', () async {
    server.answers
      ..add(const DataFailure(FailureKind.offline))
      ..add(_saved);
    expect(await send(), PendingSendState.noNetwork);
    expect(store.read('me'), contains('r1'));
    expect(await send(), PendingSendState.saved);
    expect(server.keys, ['k1', 'k1']);
    expect(store.read('me'), isEmpty);
    expect(container.read(pendingSessionsProvider), isEmpty);
  });

  test('an expired session erases nothing (QA condition 4)', () async {
    server.answers.add(const DataFailure(FailureKind.authExpired));
    await send();
    expect(store.read('me'), contains('r1'));
  });

  test('the same key with other content: the first attempt is the one '
      'saved', () async {
    server.answers.add(const SessionRefused(SessionRefusal.alreadySaved));
    expect(await send(), PendingSendState.saved);
    expect(store.read('me'), isEmpty);
  });

  test(
    'someone confirmed meanwhile: the evening waits, to be reviewed',
    () async {
      server.answers.add(const SessionRefused(SessionRefusal.progressChanged));
      expect(await send(), PendingSendState.roomMoved);
      expect(store.read('me'), contains('r1'));
    },
  );

  for (final (refusal, kept) in [
    (SessionRefusal.cycleClosed, false),
    (SessionRefusal.attendeeLeft, false),
    // Its page says that it is lost, until the person erases it (#61).
    (SessionRefusal.archived, true),
  ]) {
    test('refused for good, ${refusal.name}: said, the evening '
        '${kept ? 'stays' : 'goes'}', () async {
      server.answers.add(SessionRefused(refusal));
      expect(await send(), PendingSendState.refused);
      expect(
        container.read(pendingSendProvider('r1').notifier).refusal,
        refusal,
      );
      expect(store.read('me').containsKey('r1'), kept);
    });
  }

  group('its session deleted since (#256): said, and the evening stays until '
      'the card is closed (QA condition 7)', () {
    const deleted = SessionRefused(SessionRefusal.deleted);
    PendingSend notifier() =>
        container.read(pendingSendProvider('r1').notifier);

    test('sent again', () async {
      server.answers.add(deleted);
      expect(await send(), PendingSendState.refused);
      expect(notifier().refusal, SessionRefusal.deleted);
      expect(store.read('me'), contains('r1'));
      await notifier().dismiss();
      expect(store.read('me'), isEmpty);
      expect(container.read(pendingSendProvider('r1')), PendingSendState.idle);
    });

    test('erased', () async {
      server.found = deleted;
      await notifier().erase();
      expect(
        container.read(pendingSendProvider('r1')),
        PendingSendState.refused,
      );
      expect(notifier().refusal, SessionRefusal.deleted);
      expect(store.read('me'), contains('r1'));
    });

    test('"Modifier": nothing opens', () async {
      server.found = deleted;
      expect(await notifier().mayEdit(), isFalse);
      expect(notifier().refusal, SessionRefusal.deleted);
      expect(store.read('me'), contains('r1'));
    });

    test('another content: a new key, as another evening', () async {
      server.found = deleted;
      final key = await container
          .read(pendingSessionsProvider.notifier)
          .keyFor(
            PendingSession(
              roomId: 'r1',
              roomName: 'Les Corbeaux',
              workId: 'w1',
              cycleId: 'c1',
              resumeOrdinal: 6,
              episodeIds: const {'e6', 'e7'},
              episodeNumbers: const [6, 7],
              film: false,
              attendeeMembershipIds: const {'m1'},
              key: '',
            ),
          );
      expect((key as PendingKeySend).key, isNot('k1'));
    });
  });

  for (final kind in [
    FailureKind.notFound,
    FailureKind.tooManyRequests,
    FailureKind.authExpired,
    FailureKind.timeout,
    FailureKind.unexpected,
  ]) {
    test('${kind.name}: said with its own words, never "Pas de réseau"; '
        'the evening still waits', () async {
      server.answers.add(DataFailure(kind));
      expect(await send(), PendingSendState.failed);
      expect(
        container.read(pendingSendProvider('r1').notifier).failure?.kind,
        kind,
      );
      expect(store.read('me'), contains('r1'));
    });
  }

  test('an answer after signing out raises nothing and leaves nothing on '
      'the device', () async {
    final late = Completer<Object>();
    final signedIn = ProviderContainer(
      overrides: [
        sessionGateProvider.overrideWithValue(MemorySessionGate('me')),
        sessionsRepositoryProvider.overrideWithValue(server),
        pendingSessionStoreProvider.overrideWithValue(store),
        readRoomAgainProvider.overrideWithValue((_) {}),
        readPlaylistAgainProvider.overrideWithValue((_) {}),
      ],
    );
    signedIn.listen(pendingSendProvider('r1'), (_, _) {});
    server.answers.add(late.future);
    final sending = signedIn.read(pendingSendProvider('r1').notifier).send();
    await Future<void>.delayed(Duration.zero);
    // Sign-out, as the button does it: the evenings go, then the scope.
    await signedIn.read(pendingSessionsProvider.notifier).forgetAll();
    signedIn.dispose();
    late.complete(_saved);
    await sending;
    expect(store.read('me'), isEmpty);
  });

  test('nothing waiting: nothing is sent', () async {
    await store.remove('me', 'r1');
    container.invalidate(pendingSessionsProvider);
    expect(await send(), PendingSendState.idle);
    expect(server.keys, isEmpty);
  });

  group('erase asks the server first (QA condition 3)', () {
    Future<PendingSendState> erase() async {
      await container.read(pendingSendProvider('r1').notifier).erase();
      return container.read(pendingSendProvider('r1'));
    }

    test('absent: the evening goes, nothing said', () async {
      expect(await erase(), PendingSendState.idle);
      expect(server.keys, ['k1']);
      expect(store.read('me'), isEmpty);
    });

    test('it had arrived: said saved, then gone', () async {
      server.found = 's1';
      expect(await erase(), PendingSendState.saved);
      expect(store.read('me'), isEmpty);
    });

    test('no answer: never erased silently', () async {
      server.found = const DataFailure(FailureKind.offline);
      expect(await erase(), PendingSendState.noNetwork);
      expect(store.read('me'), contains('r1'));
    });
  });

  group('"Modifier" asks the server first (rule 3)', () {
    Future<(bool, PendingSendState)> edit() async {
      final open = await container
          .read(pendingSendProvider('r1').notifier)
          .mayEdit();
      return (open, container.read(pendingSendProvider('r1')));
    }

    test('absent: it opens, the evening still waits', () async {
      expect(await edit(), (true, PendingSendState.idle));
      expect(server.keys, ['k1']);
      expect(store.read('me'), contains('r1'));
    });

    test('it had arrived: said saved, nothing opens', () async {
      server.found = 's1';
      expect(await edit(), (false, PendingSendState.saved));
      expect(store.read('me'), isEmpty);
    });

    test('no answer: nothing opens, nothing lost', () async {
      server.found = const DataFailure(FailureKind.offline);
      expect(await edit(), (false, PendingSendState.noNetwork));
      expect(store.read('me'), contains('r1'));
    });
  });

  test('an answer that comes late leaves the newer evening', () async {
    final waiting = container.read(pendingSessionsProvider.notifier);
    await waiting.keep(_evening('k2'));
    await waiting.forget('r1', key: 'k1');
    expect(store.read('me')['r1']?.key, 'k2');
    await waiting.forget('r1', key: 'k2');
    expect(store.read('me'), isEmpty);
  });

  group('the key when the evening changes (QA condition 3)', () {
    PendingSession draft({Set<String> episodes = const {'e6'}}) =>
        PendingSession(
          roomId: 'r1',
          roomName: 'Les Corbeaux',
          workId: 'w1',
          cycleId: 'c1',
          resumeOrdinal: 6,
          episodeIds: episodes,
          episodeNumbers: const [6],
          film: false,
          attendeeMembershipIds: const {'m1'},
          key: '',
        );
    PendingSessions waiting() =>
        container.read(pendingSessionsProvider.notifier);

    test('same content: the same key, nothing asked', () async {
      final key = await waiting().keyFor(draft());
      expect((key as PendingKeySend).key, 'k1');
      expect(server.keys, isEmpty);
    });

    test('other content, the first key not there: a new key', () async {
      final key = await waiting().keyFor(draft(episodes: {'e6', 'e7'}));
      expect(server.keys, ['k1'], reason: 'the server was asked first');
      expect((key as PendingKeySend).key, isNot('k1'));
      expect(store.read('me'), contains('r1'), reason: 'kept until sent');
    });

    test('other content, the first key arrived: saved, no new key', () async {
      server.found = 's0';
      final key = await waiting().keyFor(draft(episodes: {'e6', 'e7'}));
      expect((key as PendingKeySaved).sessionId, 's0');
      expect(store.read('me'), isEmpty);
    });

    test('other content, no answer: no new key, nothing erased', () async {
      server.found = const DataFailure(FailureKind.offline);
      await expectLater(
        waiting().keyFor(draft(episodes: {'e6', 'e7'})),
        throwsA(isA<DataFailure>()),
      );
      expect(store.read('me'), contains('r1'));
    });

    test('nothing waiting: a new key, nothing asked', () async {
      await store.remove('me', 'r1');
      container.invalidate(pendingSessionsProvider);
      final key = await waiting().keyFor(draft());
      expect((key as PendingKeySend).key, isNotEmpty);
      expect(server.keys, isEmpty);
    });
  });
}
