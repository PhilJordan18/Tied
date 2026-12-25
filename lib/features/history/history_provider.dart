import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/data_errors.dart';
import '../../data/history_repository.dart';
import '../../data/playlist_repository.dart';
import '../../data/repository_providers.dart';

/// The past sessions of a room, as far as they were read.
class RoomHistory {
  RoomHistory({
    required this.current,
    required this.missed,
    required this.sessions,
    required this.works,
    required this.resumes,
    required this.more,
  });

  /// The title in progress, or null.
  final CurrentTitle? current;

  /// What the person reading has to catch up in [current].
  final List<int> missed;

  /// Newest first.
  final List<PastSession> sessions;
  final Map<String, PastWork> works;

  /// The next episode of every viewing but the current one.
  final Map<String, int?> resumes;

  /// Whether older sessions may exist.
  final bool more;

  /// The sessions of each viewing: the current one first, then in the order in
  /// which they appear.
  late final Map<String, List<PastSession>> viewings = () {
    final found = <String, List<PastSession>>{};
    final now = current?.cycleId;
    if (now != null && sessions.any((one) => one.cycleId == now)) {
      found[now] = [];
    }
    for (final session in sessions) {
      (found[session.cycleId] ??= []).add(session);
    }
    return found;
  }();

  /// Where the room is with an earlier viewing: from the viewing itself, never
  /// from how the title left the playlist.
  TitleState stateOf(PastSession session) => resumes[session.cycleId] != null
      ? TitleState.toWatch
      : works[session.workId]?.airing ?? false
      ? TitleState.upToDate
      : TitleState.finished;
}

/// What came of asking for older sessions.
enum OlderSessions {
  added,

  /// The last session was not there any more: read again from the start.
  restarted,
}

final roomHistoryProvider = AsyncNotifierProvider.autoDispose
    .family<RoomHistoryNotifier, RoomHistory, String>(
      RoomHistoryNotifier.new,
      retry: (_, _) => null,
    );

class RoomHistoryNotifier extends AsyncNotifier<RoomHistory> {
  RoomHistoryNotifier(this.roomId);

  final String roomId;

  HistoryRepository get _history => ref.read(historyRepositoryProvider);

  @override
  Future<RoomHistory> build() {
    ref
      ..watch(historyRepositoryProvider)
      ..watch(playlistRepositoryProvider);
    return _start();
  }

  Future<RoomHistory> _start() async {
    final currentCall = ref.read(playlistRepositoryProvider).current(roomId);
    final sessionsCall = _history.sessions(roomId, before: null);
    await Future.wait(<Future<Object?>>[currentCall, sessionsCall]);
    final current = await currentCall;
    // Before the next calls: one that fails must find someone waiting.
    final page = await sessionsCall;
    final cycle = current?.cycleId;
    final member = ref.read(sessionGateProvider).currentMemberId;
    final missedCall = cycle == null || member == null
        ? Future.value(const <int>[])
        : _history.toCatchUp(cycle, memberId: member);
    final restCall = _with(
      page,
      RoomHistory(
        current: current,
        missed: const [],
        sessions: const [],
        works: const {},
        resumes: const {},
        more: false,
      ),
    );
    await Future.wait(<Future<Object?>>[missedCall, restCall]);
    final rest = await restCall;
    return RoomHistory(
      current: current,
      missed: await missedCall,
      sessions: rest.sessions,
      works: rest.works,
      resumes: rest.resumes,
      more: rest.more,
    );
  }

  /// [known] and a [page] that follows it. Each title and each viewing is asked
  /// for once.
  Future<RoomHistory> _with(List<PastSession> page, RoomHistory known) async {
    final works = {
      ?known.current?.workId,
      for (final session in page) session.workId,
    }..removeAll(known.works.keys);
    final cycles = {for (final session in page) session.cycleId}
      ..removeAll(known.resumes.keys)
      ..remove(known.current?.cycleId);
    final worksCall = works.isEmpty
        ? Future.value(const <String, PastWork>{})
        : _history.works(works);
    final resumesCall = Future.wait([
      for (final cycle in cycles)
        _history.resume(cycle).then((next) => MapEntry(cycle, next)),
    ]);
    await Future.wait(<Future<Object?>>[worksCall, resumesCall]);
    return RoomHistory(
      current: known.current,
      missed: known.missed,
      sessions: [...known.sessions, ...page],
      works: {...known.works, ...await worksCall},
      resumes: {...known.resumes, ...Map.fromEntries(await resumesCall)},
      more: page.length >= HistoryRepository.pageSize,
    );
  }

  /// Reads the sessions before the last one. When it fails, what is shown stays
  /// and the failure is thrown. Null when the page was read again meanwhile.
  Future<OlderSessions?> older() async {
    final known = state.requireValue;
    RoomHistory next;
    var outcome = OlderSessions.added;
    try {
      next = await _with(
        await _history.sessions(roomId, before: known.sessions.last.id),
        known,
      );
    } on DataFailure catch (failure) {
      if (failure.kind != FailureKind.notFound) rethrow;
      if (!ref.mounted) return null;
      // Closed to the person, or that session has left: only the first page
      // tells which.
      next = await _start();
      outcome = OlderSessions.restarted;
    }
    if (!ref.mounted || !identical(state.value, known)) return null;
    state = AsyncData(next);
    return outcome;
  }
}
