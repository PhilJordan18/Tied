import 'package:supabase_flutter/supabase_flutter.dart';

import '../data_errors.dart';
import '../my_list_repository.dart';
import '../retry.dart';
import 'rows.dart';

/// The list on Supabase (#21): the server knows whose it is.
class SupabaseMyListRepository implements MyListRepository {
  const SupabaseMyListRepository(this._client);

  final SupabaseClient _client;

  /// The API's default limit: a longer answer is cut without an error.
  static const _page = 1000;

  static const _words = {
    'watching': ListStatus.watching,
    'planned': ListStatus.planned,
    'on_hold': ListStatus.onHold,
    'completed': ListStatus.completed,
    'dropped': ListStatus.dropped,
  };

  static String _word(ListStatus status) =>
      _words.entries.firstWhere((word) => word.value == status).key;

  @override
  Future<List<ListEntry>> entries() => withRetry(() async {
    // By id: a title added while the pages are read can come twice. One
    // removed meanwhile can hide another until the next read.
    final found = <String, ListEntry>{};
    for (var from = 0; ; from += _page) {
      final rows = await _read(null, from: from);
      for (final entry in rows) {
        found[entry.workId] = entry;
      }
      if (rows.length < _page) return [...found.values];
    }
  }, idempotent: true);

  @override
  Future<ListEntry?> entry(String workId) => withRetry(
    () async => (await _read(checkedUuid(workId))).firstOrNull,
    idempotent: true,
  );

  Future<List<ListEntry>> _read(String? workId, {int from = 0}) async => rowsOf(
    await _client
        .rpc<List<dynamic>>('list_library', params: {'p_work_id': workId})
        .range(from, from + _page - 1)
        .retry(enabled: false),
    (row) => switch (row) {
      {
        'work_id': final String id,
        'status': final String word,
        'seen_count': final int seen,
        'episode_count': final int? total,
      }
          when _words.containsKey(word) =>
        (workId: id, status: _words[word]!, seen: seen, total: total),
      _ => null,
    },
  );

  @override
  Future<ListStatus> add(String workId, ListStatus status) {
    final member = _client.auth.currentUser?.id;
    return withRetry(() async {
      final there = (await _read(checkedUuid(workId))).firstOrNull;
      if (there != null) return there.status;
      // It must never go into the list of whoever signed in meanwhile.
      if (_client.auth.currentUser?.id != member) {
        throw const DataFailure(FailureKind.authExpired);
      }
      await _set(workId, status);
      return status;
    }, idempotent: false);
  }

  // The writes are sent once: after a lost answer, sent again by itself, one
  // could undo what another device did since.

  @override
  Future<void> change(String workId, ListStatus status) =>
      withRetry(() => _set(workId, status), idempotent: false);

  Future<void> _set(String workId, ListStatus status) => _client
      .rpc<void>(
        'set_library_status',
        params: {'p_work_id': checkedUuid(workId), 'p_status': _word(status)},
      )
      .retry(enabled: false);

  @override
  Future<void> remove(String workId) => withRetry(
    () => _client
        .rpc<void>(
          'remove_from_library',
          params: {'p_work_id': checkedUuid(workId)},
        )
        .retry(enabled: false),
    idempotent: false,
  );
}
