import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/repository_providers.dart';
import '../../data/sessions_repository.dart';

/// Every gap of the signed-in person, one per room and title (#24). No hidden
/// retry: a page that needs it shows the error, or goes without it.
final catchUpsProvider = FutureProvider.autoDispose<List<CatchUp>>((ref) {
  final viewer = ref.watch(sessionGateProvider).currentMemberId;
  if (viewer == null) return const [];
  return ref.watch(sessionsRepositoryProvider).catchUps(viewer);
}, retry: (_, _) => null);

/// The gap of [roomId] for [workId] in [all], or null.
CatchUp? gapOf(List<CatchUp>? all, String roomId, String workId) => all
    ?.where((gap) => gap.roomId == roomId && gap.titleId == workId)
    .firstOrNull;
