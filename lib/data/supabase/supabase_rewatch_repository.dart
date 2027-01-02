import 'package:supabase_flutter/supabase_flutter.dart';

import '../retry.dart';
import '../rewatch_repository.dart';
import 'rows.dart';

/// The pins on Supabase (#25): the server knows whose they are.
class SupabaseRewatchRepository implements RewatchRepository {
  const SupabaseRewatchRepository(this._client);

  final SupabaseClient _client;

  // shortcut: the API cuts the answer at 1,000 pins, read by pages like the
  // list if someone ever gets near it.
  @override
  Future<Set<String>> pins() => withRetry(() async {
    final rows = await _client
        .rpc<List<dynamic>>(
          'list_rewatch_reminders',
          params: {'p_work_id': null},
        )
        .retry(enabled: false);
    return {
      ...rowsOf(
        rows,
        (row) => switch (row) {
          {'work_id': final String id} => id,
          _ => null,
        },
      ),
    };
  }, idempotent: true);

  // Sent once: after a lost answer, sent again by itself, one could undo what
  // another device did since.

  @override
  Future<void> pin(String workId) => _write('add_rewatch_reminder', workId);

  @override
  Future<void> unpin(String workId) =>
      _write('remove_rewatch_reminder', workId);

  Future<void> _write(String name, String workId) => withRetry(
    () => _client
        .rpc<void>(name, params: {'p_work_id': checkedUuid(workId)})
        .retry(enabled: false),
    idempotent: false,
  );
}
