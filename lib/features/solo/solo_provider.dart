import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/repository_providers.dart';
import '../../data/solo_repository.dart';
import '../../data/work_repository.dart';

/// Every numbered episode of a title, in order, and what the person has seen.
typedef SoloView = ({List<WorkEpisode> episodes, SoloSeen seen});

/// No hidden retry: the recording page has its own button, and the page of the
/// title goes without the marks.
final soloProvider = FutureProvider.autoDispose.family<SoloView, String>((
  ref,
  workId,
) async {
  final episodes = ref.watch(workRepositoryProvider).episodes(workId);
  final seen = ref.watch(soloRepositoryProvider).seen(workId);
  // Lets the DataFailure of a call through, as `.wait` would not.
  await Future.wait(<Future<Object?>>[episodes, seen]);
  return (episodes: await episodes, seen: await seen);
}, retry: (_, _) => null);
