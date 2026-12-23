import 'package:supabase_flutter/supabase_flutter.dart';

import '../catalog_repository.dart' show TitleKind;
import '../data_errors.dart';
import '../retry.dart';
import '../title_search_repository.dart';

/// Search through the `catalog` Edge Function (#32,
/// `docs/catalog/access-layer.md`). The TMDB token stays on the server; the
/// signed-in session is sent by the SDK.
class SupabaseTitleSearchRepository implements TitleSearchRepository {
  const SupabaseTitleSearchRepository(this._client);

  final SupabaseClient _client;

  /// Title languages the function accepts, by interface language.
  static const _languages = {'fr': 'fr-FR', 'en': 'en-US'};

  @override
  Future<List<TitleSearchResult>> search(
    String query, {
    required String languageCode,
    Future<void>? cancel,
  }) {
    var cancelled = false;
    cancel?.then((_) => cancelled = true);
    return withRetry(
      () async {
        final response = await _client.functions.invoke(
          'catalog',
          method: HttpMethod.get,
          queryParameters: {
            'op': 'search',
            'query': query,
            'language': _languages[languageCode] ?? 'en-US',
          },
          abortSignal: cancel,
        );
        return _results(response.data);
      },
      idempotent: true,
      stillWanted: () => !cancelled,
    );
  }

  static List<TitleSearchResult> _results(Object? data) => switch (data) {
    {'data': {'results': final List<dynamic> results}} => [
      for (final row in results) ?_result(row),
    ],
    _ => throw const DataFailure(FailureKind.unexpected),
  };

  /// A row the app cannot read is left out rather than failing the search.
  static TitleSearchResult? _result(Object? row) => switch (row) {
    {
      'ref': {'kind': final String refKind, 'id': final String id},
      'kind': final String kind,
      'title': final String title,
    } =>
      TitleSearchResult(
        key: 'tmdb:$refKind:$id',
        title: title,
        originalTitle: switch (row['original_title']) {
          final String original when original != title => original,
          _ => null,
        },
        kind: kind == 'film' ? TitleKind.film : TitleKind.series,
        year: switch (row['date']) {
          final String date when date.length >= 4 => int.tryParse(
            date.substring(0, 4),
          ),
          _ => null,
        },
        posterUrl: switch (row['poster_url']) {
          final String url => Uri.tryParse(url),
          _ => null,
        },
        animation: row['animation'] == true,
      ),
    _ => null,
  };
}
