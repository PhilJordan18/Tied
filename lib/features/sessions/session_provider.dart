import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/data_errors.dart';
import '../../data/repository_providers.dart';
import '../../data/sessions_repository.dart';
import '../../data/work_repository.dart';

/// The state of the title in progress, as `get_current_title` computes it.
enum TitleProgress {
  /// A next episode exists, or none is known yet.
  watching,

  /// No next episode, and the title is still airing.
  upToDate,

  /// No next episode, and the title is not airing, or nobody knows.
  finished,
}

/// The title in progress in a room, as #40 reads it: what #47 sends back.
typedef TitleInProgress = ({
  String workId,

  /// Null before the first session of the title.
  String? cycleId,

  /// Null when there is no next episode.
  int? resumeOrdinal,
  TitleProgress state,
});

/// The title in progress of a room, or null when there is none.
///
/// shortcut: until the client read of #40 is on `dev`, nothing provides it
/// here and tests override it; the pull request of #47 waits for that read,
/// then maps `playlistProvider(roomId).current` (CurrentTitle: workId,
/// cycleId, resume, state; only `toWatch` is watching, `unknown` is not).
final titleInProgressProvider = FutureProvider.autoDispose
    .family<TitleInProgress?, String>(
      (ref, roomId) => throw const DataSourceNotAvailableError(
        repository: 'currentTitle',
        deliveredBy: '#40',
      ),
      retry: (_, _) => null,
    );

/// Everything the confirmation screen reads before it can be used.
typedef SessionSetup = ({
  TitleInProgress title,
  Work work,

  /// Every numbered episode, in order; never empty.
  List<WorkEpisode> episodes,
  CycleProgress progress,

  /// The admissions to check by default; empty means everyone.
  Set<String> lastAttendees,
});

/// What a room can confirm now, or null when it has nothing to confirm: no
/// title in progress, or one that is finished or up to date (Philippe,
/// 2026-12-25, question 2 of #47).
final sessionSetupProvider = FutureProvider.autoDispose
    .family<SessionSetup?, String>((ref, roomId) async {
      final title = await ref.watch(titleInProgressProvider(roomId).future);
      if (title == null || title.state != TitleProgress.watching) return null;
      final works = ref.watch(workRepositoryProvider);
      final sessions = ref.watch(sessionsRepositoryProvider);
      final workCall = works.work(title.workId);
      final episodesCall = works.episodes(title.workId);
      final progressCall = sessions.cycleProgress(title.cycleId);
      final attendeesCall = sessions.lastAttendees(roomId);
      await Future.wait(<Future<Object?>>[
        workCall,
        episodesCall,
        progressCall,
        attendeesCall,
      ]);
      final episodes = await episodesCall;
      if (episodes.isEmpty) return null;
      return (
        title: title,
        work: await workCall,
        episodes: episodes,
        progress: await progressCall,
        lastAttendees: await attendeesCall,
      );
    }, retry: (_, _) => null);

/// The resume point the screen sends (#46): the one read, the first ordinal
/// when no cycle exists yet, and 0 when a cycle has no next episode. It comes
/// from the cycle, never from the playlist, so a film watched again in a new
/// cycle sends that cycle's start.
int resumeToSend(TitleInProgress title, List<WorkEpisode> episodes) =>
    title.resumeOrdinal ?? (title.cycleId == null ? episodes.first.ordinal : 0);
