import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/data_errors.dart';
import '../../data/repository_providers.dart';
import '../../data/request_key.dart';
import '../../data/sessions_repository.dart';
import '../rooms/room_provider.dart';
import 'pending_session_store.dart';
import 'session_provider.dart';

/// Where waiting evenings are kept. `main` overrides it with the device store
/// opened before the first frame; without an override they last for the
/// process only.
final pendingSessionStoreProvider = Provider<PendingSessionStore>(
  (ref) => MemoryPendingSessionStore(),
);

/// The waiting evenings of the signed-in member, by room (#50).
final pendingSessionsProvider =
    NotifierProvider<PendingSessions, Map<String, PendingSession>>(
      PendingSessions.new,
    );

class PendingSessions extends Notifier<Map<String, PendingSession>> {
  String? get _member => ref.read(sessionGateProvider).currentMemberId;

  @override
  Map<String, PendingSession> build() {
    final member = ref.watch(sessionGateProvider).currentMemberId;
    if (member == null) return const {};
    return ref.read(pendingSessionStoreProvider).read(member);
  }

  /// Keeps [session] before it is sent. Returns false when the device could
  /// not keep it: the evening is still sent, without promising to keep it.
  Future<bool> keep(PendingSession session) async {
    // An answer after sign-out: that member's scope is gone (#50).
    if (!ref.mounted) return false;
    final member = _member;
    if (member == null) return false;
    try {
      await ref.read(pendingSessionStoreProvider).write(member, session);
    } on Object {
      return false;
    }
    state = {...state, session.roomId: session};
    return true;
  }

  /// Once the server has answered, whatever it said. With [key], only the
  /// evening sent with it: an answer that comes late leaves a newer one.
  Future<void> forget(String roomId, {String? key}) async {
    // An answer after sign-out: that member's scope is gone, and so is the
    // evening (#50).
    if (!ref.mounted) return;
    final member = _member;
    if (member == null) return;
    if (key != null && state[roomId]?.key != key) return;
    state = {...state}..remove(roomId);
    try {
      await ref.read(pendingSessionStoreProvider).remove(member, roomId);
    } on Object {
      // Left on the device: the next send gets the server's answer again.
    }
  }

  /// The key to send [draft] with (QA condition 3 of #50). The same content
  /// keeps the waiting evening's key. Other content gets a new key only once
  /// the server says the first key is not there; if it is, the evening was
  /// saved and [PendingKey.saved] says so. Throws [DataFailure] when the
  /// server does not answer: nothing changes then.
  Future<PendingKey> keyFor(PendingSession draft) async {
    final waiting = state[draft.roomId];
    if (waiting == null) return PendingKey.send(newRequestKey());
    if (waiting.sameContent(draft)) return PendingKey.send(waiting.key);
    final String? saved;
    try {
      saved = await ref
          .read(sessionsRepositoryProvider)
          .confirmation(roomId: draft.roomId, key: waiting.key);
    } on SessionRefused catch (refused) {
      if (refused.refusal != SessionRefusal.deleted) rethrow;
      // That evening's session is gone (#256): another content is another
      // evening, sent with its own key.
      return PendingKey.send(newRequestKey());
    }
    if (saved != null) {
      await forget(draft.roomId, key: waiting.key);
      return PendingKey.saved(saved);
    }
    return PendingKey.send(newRequestKey());
  }

  /// Only after the person agreed to sign out.
  Future<void> forgetAll() async {
    final member = _member;
    if (member == null) return;
    state = const {};
    await ref.read(pendingSessionStoreProvider).clear(member);
  }
}

/// What [PendingSessions.keyFor] decided: a key to send with, or the id of
/// the session the waiting evening already became.
sealed class PendingKey {
  const PendingKey();
  const factory PendingKey.send(String key) = PendingKeySend;
  const factory PendingKey.saved(String sessionId) = PendingKeySaved;
}

final class PendingKeySend extends PendingKey {
  const PendingKeySend(this.key);
  final String key;
}

final class PendingKeySaved extends PendingKey {
  const PendingKeySaved(this.sessionId);
  final String sessionId;
}

/// Where sending a waiting evening again stands, for its room's page.
enum PendingSendState {
  idle,
  sending,

  /// Tied could not be reached: the evening still waits, nothing is lost.
  noNetwork,

  /// The server has it, sent now or by the first attempt.
  saved,

  /// Someone confirmed meanwhile: the evening waits, to be reviewed.
  roomMoved,

  /// The server refused for good (archived, cycle closed, someone left).
  refused,

  /// Any other failure, [PendingSend.failure] says which: the evening
  /// still waits.
  failed,
}

/// Kept while the room's page shows it: "C’est noté" does not come back on
/// the next visit.
final pendingSendProvider = NotifierProvider.autoDispose
    .family<PendingSend, PendingSendState, String>(PendingSend.new);

class PendingSend extends Notifier<PendingSendState> {
  PendingSend(this.roomId);

  final String roomId;

  /// The refusal behind [PendingSendState.refused].
  SessionRefusal? refusal;

  /// The failure behind [PendingSendState.failed].
  DataFailure? failure;

  @override
  PendingSendState build() => PendingSendState.idle;

  /// Sends the waiting evening again, same key, same content (#46).
  Future<void> send() async {
    final pending = ref.read(pendingSessionsProvider)[roomId];
    if (pending == null || state == PendingSendState.sending) return;
    state = PendingSendState.sending;
    final waiting = ref.read(pendingSessionsProvider.notifier);
    try {
      await ref
          .read(sessionsRepositoryProvider)
          .confirmSession(
            roomId: pending.roomId,
            workId: pending.workId,
            cycleId: pending.cycleId,
            resumeOrdinal: pending.resumeOrdinal,
            episodeIds: pending.episodeIds,
            attendeeMembershipIds: pending.attendeeMembershipIds,
            key: pending.key,
          );
      await waiting.forget(roomId, key: pending.key);
      _answer(PendingSendState.saved);
    } on SessionRefused catch (refused) {
      switch (refused.refusal) {
        // The same key with other content: the first attempt is saved.
        case SessionRefusal.alreadySaved:
          await waiting.forget(roomId, key: pending.key);
          _answer(PendingSendState.saved);
        case SessionRefusal.progressChanged:
          _answer(PendingSendState.roomMoved);
        // Kept until the person has read, in the archive, that it is lost (#61).
        case SessionRefusal.archived:
          refusal = refused.refusal;
          _answer(PendingSendState.refused);
        case SessionRefusal.cycleClosed || SessionRefusal.attendeeLeft:
          refusal = refused.refusal;
          await waiting.forget(roomId, key: pending.key);
          _answer(PendingSendState.refused);
        // Kept until the card is closed (#256, QA condition 7): stopped in
        // between, the phone still says it next time.
        case SessionRefusal.deleted:
          _deleted();
      }
    } on DataFailure catch (failure) {
      _failed(failure);
    }
  }

  /// Erases the waiting evening, once the server has said whether its key
  /// arrived: arrived, it is said saved; absent, it goes; not known, it stays.
  Future<void> erase() async {
    final pending = ref.read(pendingSessionsProvider)[roomId];
    if (pending == null || state == PendingSendState.sending) return;
    state = PendingSendState.sending;
    try {
      final waiting = ref.read(pendingSessionsProvider.notifier);
      final saved = await ref
          .read(sessionsRepositoryProvider)
          .confirmation(roomId: roomId, key: pending.key);
      await waiting.forget(roomId, key: pending.key);
      if (saved != null) return _answer(PendingSendState.saved);
      if (ref.mounted) state = PendingSendState.idle;
    } on SessionRefused catch (refused) {
      refused.refusal == SessionRefusal.deleted ? _deleted() : _failed(refused);
    } on DataFailure catch (failure) {
      _failed(failure);
    }
  }

  /// Before "Modifier" (#50, rule 3): true when the server says the first
  /// key is not there, so the evening can be changed. Arrived, it is said
  /// saved; not known, it stays and nothing opens.
  Future<bool> mayEdit() async {
    final pending = ref.read(pendingSessionsProvider)[roomId];
    if (pending == null || state == PendingSendState.sending) return false;
    state = PendingSendState.sending;
    try {
      final waiting = ref.read(pendingSessionsProvider.notifier);
      final saved = await ref
          .read(sessionsRepositoryProvider)
          .confirmation(roomId: roomId, key: pending.key);
      if (saved != null) {
        await waiting.forget(roomId, key: pending.key);
        _answer(PendingSendState.saved);
        return false;
      }
      if (ref.mounted) state = PendingSendState.idle;
      return true;
    } on SessionRefused catch (refused) {
      refused.refusal == SessionRefusal.deleted ? _deleted() : _failed(refused);
      return false;
    } on DataFailure catch (failure) {
      _failed(failure);
      return false;
    }
  }

  /// Its session was deleted since (#256): said, and the evening stays until
  /// the person closes the card ([dismiss]).
  void _deleted() {
    refusal = SessionRefusal.deleted;
    _answer(PendingSendState.refused);
  }

  /// Closes the card of an evening whose session was deleted: only then does
  /// it leave the device.
  Future<void> dismiss() async {
    final pending = ref.read(pendingSessionsProvider)[roomId];
    if (pending != null) {
      await ref
          .read(pendingSessionsProvider.notifier)
          .forget(roomId, key: pending.key);
    }
    refusal = null;
    if (ref.mounted) state = PendingSendState.idle;
  }

  /// "Pas de réseau" for the network only; any other failure is said with
  /// the words of failure_text.dart.
  void _failed(DataFailure failure) {
    if (failure.kind == FailureKind.offline) {
      return _answer(PendingSendState.noNetwork);
    }
    this.failure = failure;
    _answer(PendingSendState.failed);
  }

  void _answer(PendingSendState answer) {
    if (!ref.mounted) return;
    state = answer;
    final reread = switch (answer) {
      PendingSendState.noNetwork => false,
      // notFound may mean the room closed: read again, its page takes over.
      PendingSendState.failed => failure?.kind == FailureKind.notFound,
      _ => true,
    };
    if (reread) {
      // Something was written or refused: the room reads its resume again.
      ref.invalidate(titleInProgressProvider(roomId));
      ref.read(readRoomAgainProvider)(roomId);
      ref.read(readPlaylistAgainProvider)(roomId);
    }
  }
}
