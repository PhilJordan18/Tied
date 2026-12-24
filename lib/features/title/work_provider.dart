import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/repository_providers.dart';
import '../../data/work_repository.dart';

/// The work of a title page (#34). No hidden retry: the page shows the error
/// and its own Retry button.
final workProvider = FutureProvider.autoDispose.family<Work, String>(
  (ref, workId) => ref.watch(workRepositoryProvider).work(workId),
  retry: (_, _) => null,
);

/// The episode numbers of one fold, read when it is opened.
final episodeNumbersProvider = FutureProvider.autoDispose
    .family<List<int?>, WorkSegment>(
      (ref, segment) =>
          ref.watch(workRepositoryProvider).episodeNumbers(segment),
      retry: (_, _) => null,
    );
