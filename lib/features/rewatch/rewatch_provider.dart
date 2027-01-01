import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/data_errors.dart';
import '../../data/history_repository.dart';
import '../../data/repository_providers.dart';
import '../../data/retry.dart' show operationBudget;
import '../../data/rewatch_repository.dart';

/// Every title the person pinned as "À revoir" (#25), for the page of a title
/// and for "Ma liste". After a failed read it keeps its last answer.
final rewatchProvider = AsyncNotifierProvider.autoDispose<Rewatch, Set<String>>(
  Rewatch.new,
  // Nothing is retried behind the person's back.
  retry: (_, _) => null,
);

class Rewatch extends AsyncNotifier<Set<String>> {
  /// One write at a time: the last one asked for has the last word.
  Future<void> _last = Future.value();

  @override
  Future<Set<String>> build() {
    final resumed = AppLifecycleListener(onResume: ref.invalidateSelf);
    ref.onDispose(resumed.dispose);
    return ref.watch(rewatchRepositoryProvider).pins();
  }

  /// Throws the [DataFailure] of a change that was not made.
  Future<void> set(String workId, {required bool pinned}) {
    final repository = ref.read(rewatchRepositoryProvider);
    final member = ref.read(sessionGateProvider).currentMemberId;
    bool same() =>
        ref.mounted && ref.read(sessionGateProvider).currentMemberId == member;

    final write = _last.then((_) async {
      // Another person may have signed in while it waited its turn.
      if (!same()) throw const DataFailure(FailureKind.authExpired);
      try {
        await (pinned ? repository.pin(workId) : repository.unpin(workId));
      } on DataFailure {
        // Only the answer may be lost: what the server holds says it.
        final now = same() ? await _held(repository) : null;
        if (now == null || !same()) rethrow;
        state = AsyncData(now);
        if (now.contains(workId) != pinned) rethrow;
        return;
      }
      if (!same()) return;
      if (state.value case final pins?) {
        state = AsyncData({
          for (final id in pins)
            if (id != workId) id,
          if (pinned) workId,
        });
      }
      // A read that began before the write must not have the last word.
      ref.invalidateSelf();
    });
    _last = write.then((_) {}, onError: (_) {});
    return write;
  }

  /// Null when it cannot be read: the first failure is then the one to tell.
  static Future<Set<String>?> _held(RewatchRepository repository) async {
    try {
      return await repository.pins();
    } on DataFailure {
      return null;
    }
  }
}

/// The names of the pinned titles, null for one Tied does not know any more.
final rewatchTitlesProvider =
    FutureProvider.autoDispose<Map<String, PastWork?>>((ref) async {
      final history = ref.watch(historyRepositoryProvider);
      final pins = await ref.watch(rewatchProvider.future);
      if (pins.isEmpty) return const {};
      // All the names or none: half a list would pass for the whole one.
      final works = await history
          .works(pins)
          .timeout(
            operationBudget,
            onTimeout: () => throw const DataFailure(FailureKind.timeout),
          );
      return {for (final id in pins) id: works[id]};
    }, retry: (_, _) => null);
