import 'package:supabase_flutter/supabase_flutter.dart';

import '../data_errors.dart';
import '../retry.dart';
import '../title_import_repository.dart';

/// `import` of the `catalog` Edge Function (#32 slice 2,
/// `docs/catalog/access-layer.md`). It is idempotent, so #76 may retry it.
class SupabaseTitleImportRepository implements TitleImportRepository {
  const SupabaseTitleImportRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<String> open(String key) async {
    final ref = switch (key.split(':')) {
      ['tmdb', final kind, final id] => {
        'provider': 'tmdb',
        'kind': kind,
        'id': id,
      },
      _ => throw const DataFailure(FailureKind.unexpected),
    };
    return _import({'ref': ref});
  }

  @override
  Future<void> refresh(String workId) => _import({'work_id': workId});

  Future<String> _import(Map<String, Object> body) => withRetry(() async {
    final response = await _client.functions.invoke(
      'catalog',
      method: HttpMethod.post,
      queryParameters: const {'op': 'import'},
      body: body,
    );
    return switch (response.data) {
      {'data': {'work_id': final String id}} => id,
      _ => throw const DataFailure(FailureKind.unexpected),
    };
  }, idempotent: true);
}
