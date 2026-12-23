import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tied/data/catalog_repository.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/supabase/supabase_title_search_repository.dart';

import 'support.dart';

/// The repository on a function that gives [answer], and what it was sent.
(SupabaseTitleSearchRepository, List<http.Request>) _on(
  http.Response Function() answer,
) {
  final sent = <http.Request>[];
  final client = SupabaseClient(
    origin,
    'sb_publishable_test',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((request) async {
      sent.add(request);
      final response = answer();
      return http.Response.bytes(
        response.bodyBytes,
        response.statusCode,
        headers: response.headers,
        request: request,
      );
    }),
  );
  addTearDown(client.dispose);
  return (SupabaseTitleSearchRepository(client), sent);
}

http.Response _error(int status, String code) => json(status, {
  'error': {'code': code},
});

/// The shape of `docs/catalog/access-layer.md`.
final _found = json(200, {
  'data': {
    'results': [
      {
        'ref': {'provider': 'tmdb', 'kind': 'movie', 'id': '504253'},
        'kind': 'film',
        'title': 'Je veux manger ton pancréas',
        'original_title': '君の膵臓をたべたい',
        'date': '2018-09-01',
        'animation': true,
        'poster_url': 'https://image.tmdb.org/t/p/w342/p.jpg',
      },
      {
        'ref': {'provider': 'tmdb', 'kind': 'tv', 'id': '60863'},
        'kind': 'series',
        'title': 'Haikyu!!',
        'original_title': 'Haikyu!!',
        'date': null,
        'animation': false,
        'poster_url': null,
      },
      {'unreadable': true},
    ],
  },
  'attribution': {'source': 'TMDB'},
});

Matcher _fails(FailureKind kind) =>
    isA<DataFailure>().having((failure) => failure.kind, 'kind', kind);

void main() {
  test(
    'sends a GET search in the title language, and reads the rows',
    () async {
      final (search, sent) = _on(() => _found);
      final results = await search.search('pancréas', languageCode: 'fr');

      final request = sent.single;
      expect(request.method, 'GET');
      expect(request.url.path, '/functions/v1/catalog');
      expect(request.url.queryParameters, {
        'op': 'search',
        'query': 'pancréas',
        'language': 'fr-FR',
      });

      expect(results, hasLength(2), reason: 'an unreadable row is left out');
      final [film, series] = results;
      expect(film.key, 'tmdb:movie:504253');
      expect(film.title, 'Je veux manger ton pancréas');
      expect(film.originalTitle, '君の膵臓をたべたい');
      expect(film.kind, TitleKind.film);
      expect(film.year, 2018);
      expect(film.animation, isTrue);
      expect(
        film.posterUrl,
        Uri.parse('https://image.tmdb.org/t/p/w342/p.jpg'),
      );
      expect(series.kind, TitleKind.series);
      expect(series.originalTitle, isNull, reason: 'same as the title');
      expect(series.year, isNull);
      expect(series.posterUrl, isNull);
      expect(series.animation, isFalse);
    },
  );

  test('English titles are asked as en-US', () async {
    final (search, sent) = _on(() => _found);
    await search.search('x', languageCode: 'en');
    expect(sent.single.url.queryParameters['language'], 'en-US');
  });

  test('an answer without results is a failure, not "no title"', () async {
    final (search, _) = _on(() => json(200, {'data': {}}));
    await expectLater(
      search.search('x', languageCode: 'en'),
      throwsA(_fails(FailureKind.unexpected)),
    );
  });

  for (final (status, code, kind) in [
    (401, 'unauthenticated', FailureKind.authExpired),
    (404, 'not_found', FailureKind.notFound),
    (400, 'invalid_request', FailureKind.refused),
    (429, 'quota_exceeded', FailureKind.tooManyRequests),
  ]) {
    test('$status $code reads as ${kind.name}, called once', () async {
      final (search, sent) = _on(() => _error(status, code));
      await expectLater(
        search.search('x', languageCode: 'en'),
        throwsA(_fails(kind)),
      );
      expect(sent, hasLength(1), reason: 'never retried automatically');
    });
  }

  // Real time: the SDK decodes answers off the main isolate, which a
  // simulated clock never lets finish. The pauses of #76 total 2.5 s.
  test('a server failure is retried twice, as #76 says', () async {
    final (search, sent) = _on(() => _error(503, 'upstream_unavailable'));
    await expectLater(
      search.search('x', languageCode: 'en'),
      throwsA(_fails(FailureKind.server)),
    );
    expect(sent, hasLength(3));
  }, timeout: const Timeout(Duration(seconds: 20)));

  test('a cancelled search makes no further call', () async {
    final (search, sent) = _on(() => _error(503, 'upstream_unavailable'));
    final cancel = Completer<void>();
    final outcome = search.search(
      'x',
      languageCode: 'en',
      cancel: cancel.future,
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(sent, hasLength(1));
    cancel.complete();
    await expectLater(outcome, throwsA(isA<DataFailure>()));
    await Future<void>.delayed(const Duration(seconds: 3));
    expect(sent, hasLength(1));
  }, timeout: const Timeout(Duration(seconds: 20)));

  test('a request that never left reads as offline', () {
    expect(
      failureFrom(const FunctionsFetchException(details: 'down')).kind,
      FailureKind.offline,
    );
  });
}
