import 'package:supabase_flutter/supabase_flutter.dart';

import '../data_errors.dart';
import '../profile_repository.dart';
import '../retry.dart';

/// The profile on Supabase (#15). Whose profile it is comes from the session,
/// on the server: no identifier is sent.
class SupabaseProfileRepository implements ProfileRepository {
  const SupabaseProfileRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<String?> displayName() => withRetry(
    () async => _name(
      await _client
          .from('profiles')
          .select('id,display_name')
          // `withRetry` is the only automatic retry (#76).
          .retry(enabled: false),
    ),
    idempotent: true,
  );

  /// Writing the same name twice has the effect of writing it once.
  @override
  Future<String> setDisplayName(String name) => withRetry(() async {
    final saved = _name(
      await _client
          .rpc<List<dynamic>>(
            'set_my_display_name',
            params: {'p_display_name': name},
          )
          .retry(enabled: false),
    );
    if (saved == null) {
      throw const DataFailure(FailureKind.unexpected);
    }
    return saved;
  }, idempotent: true);

  /// The name in the one row expected. No row is not "no name".
  static String? _name(List<dynamic> rows) => switch (rows) {
    [{'display_name': final String? name}] => name,
    _ => throw const DataFailure(FailureKind.unexpected),
  };
}
