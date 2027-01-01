import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/data_errors.dart';
import '../../data/history_repository.dart';
import '../../data/my_list_repository.dart';
import '../../data/repository_providers.dart';
import '../../data/retry.dart' show operationBudget;
import '../rooms/room_provider.dart' show readRoomsAgainProvider;

/// A title of the list and its names, null when Tied does not know it.
typedef ListedTitle = ({ListEntry entry, PastWork? work});

/// The person's whole list (#21). After a failed read it keeps its last
/// answer.
final myListProvider =
    AsyncNotifierProvider.autoDispose<MyList, List<ListedTitle>>(
      MyList.new,
      // Nothing is retried behind the person's back: the page has a button.
      retry: (_, _) => null,
    );

class MyList extends AsyncNotifier<List<ListedTitle>> {
  /// One write at a time, in the order they were asked for.
  Future<void> _last = Future.value();

  MyListRepository get _repository => ref.read(myListRepositoryProvider);

  @override
  Future<List<ListedTitle>> build() {
    final repository = ref.watch(myListRepositoryProvider);
    final history = ref.watch(historyRepositoryProvider);
    Future<List<ListedTitle>> read() async {
      final entries = await repository.entries();
      if (entries.isEmpty) return const [];
      // All the names or none: half a list would pass for the whole one.
      final works = await history.works({for (final e in entries) e.workId});
      return [for (final e in entries) (entry: e, work: works[e.workId])];
    }

    return read().timeout(
      operationBudget,
      onTimeout: () => throw const DataFailure(FailureKind.timeout),
    );
  }

  /// Throws the [DataFailure] of a change that was not made.
  Future<void> change(ListedTitle title, ListStatus status) {
    final id = title.entry.workId;
    return _write(
      () => _repository.change(id, status),
      made: (now) => now?.status == status,
      on: id,
      then: _with(title, status),
    );
  }

  Future<void> remove(ListedTitle title) {
    final id = title.entry.workId;
    return _write(
      () => _repository.remove(id),
      made: (now) => now == null,
      on: id,
      then: null,
    );
  }

  /// Undoes a removal, unless the title was put back elsewhere meanwhile.
  Future<void> putBack(ListedTitle title) {
    final id = title.entry.workId;
    return _write(
      () => _repository.add(id, title.entry.status),
      made: (now) => now != null,
      on: id,
      then: title,
    );
  }

  static ListedTitle _with(ListedTitle title, ListStatus status) => (
    entry: (
      workId: title.entry.workId,
      status: status,
      seen: title.entry.seen,
      total: title.entry.total,
    ),
    work: title.work,
  );

  Future<void> _write(
    Future<void> Function() send, {
    required bool Function(ListEntry? now) made,
    required String on,
    required ListedTitle? then,
  }) {
    final repository = _repository;
    final write = _last.then((_) async {
      // Another person may have signed in while it waited its turn.
      if (!ref.mounted) throw const DataFailure(FailureKind.authExpired);
      await sendOnce(ref, repository, on, send, made: made);
      if (!ref.mounted) return;
      if (state.value case final titles?) {
        state = AsyncData([
          for (final title in titles)
            if (title.entry.workId != on) title,
          ?then,
        ]);
      }
      // A read that began before the write must not have the last word.
      ref.invalidateSelf();
    });
    _last = write.then((_) {}, onError: (_) {});
    return write;
  }
}

/// Sends a write once. After a failure only its answer may be lost: what the
/// server holds then says whether it was [made]. The list of rooms is read
/// again either way: a dropped title has no reminder there (#26).
Future<void> sendOnce(
  Ref ref,
  MyListRepository repository,
  String workId,
  Future<void> Function() send, {
  required bool Function(ListEntry? now) made,
}) async {
  final readRooms = ref.read(readRoomsAgainProvider);
  try {
    await send();
  } on DataFailure {
    try {
      if (made(await repository.entry(workId))) return;
    } on DataFailure {
      // The first failure is the one to tell.
    }
    rethrow;
  } finally {
    readRooms();
  }
}

/// The title [workId] in the list, null too when that cannot be read.
Future<ListEntry?> entryOrNull(
  MyListRepository repository,
  String workId,
) async {
  try {
    return await repository.entry(workId);
  } on DataFailure {
    return null;
  }
}
