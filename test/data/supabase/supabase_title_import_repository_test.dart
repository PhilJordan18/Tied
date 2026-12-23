import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/supabase/supabase_title_import_repository.dart';

import 'support.dart';

const _work = '0b6f7f0e-4f4e-4c8a-9a51-2f7b8f0c1d2e';

/// The repository on a function that gives [answer], and what it was sent.
(SupabaseTitleImportRepository, List<http.Request>) _on(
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
  return (SupabaseTitleImportRepository(client), sent);
}

final _imported = json(200, {
  'data': {'work_id': _work, 'created': true},
});

Matcher _fails(FailureKind kind) =>
    isA<DataFailure>().having((failure) => failure.kind, 'kind', kind);

void main() {
  test(
    'opening a search result posts its reference and reads the work id',
    () async {
      final (import, sent) = _on(() => _imported);
      expect(await import.open('tmdb:tv:100001'), _work);

      final request = sent.single;
      expect(request.method, 'POST');
      expect(request.url.path, '/functions/v1/catalog');
      expect(request.url.queryParameters, {'op': 'import'});
      expect(jsonDecode(request.body), {
        'ref': {'provider': 'tmdb', 'kind': 'tv', 'id': '100001'},
      });
    },
  );

  test('refreshing a work sends only its Tied id', () async {
    final (import, sent) = _on(() => _imported);
    await import.refresh(_work);
    expect(jsonDecode(sent.single.body), {'work_id': _work});
  });

  test('a key it cannot read is never sent', () async {
    final (import, sent) = _on(() => _imported);
    await expectLater(
      import.open('fx-title-86'),
      throwsA(_fails(FailureKind.unexpected)),
    );
    expect(sent, isEmpty);
  });

  test('an answer without a work id is a failure', () async {
    final (import, _) = _on(() => json(200, {'data': {}}));
    await expectLater(
      import.open('tmdb:movie:400001'),
      throwsA(_fails(FailureKind.unexpected)),
    );
  });

  for (final (status, code, kind) in [
    (404, 'not_found', FailureKind.notFound),
    (409, 'under_review', FailureKind.refused),
    (422, 'too_large', FailureKind.refused),
    (401, 'unauthenticated', FailureKind.authExpired),
  ]) {
    test('$status $code reads as ${kind.name}, called once', () async {
      final (import, sent) = _on(
        () => json(status, {
          'error': {'code': code},
        }),
      );
      await expectLater(import.open('tmdb:tv:100001'), throwsA(_fails(kind)));
      expect(sent, hasLength(1));
    });
  }

  // Real time, as for search: the pauses of #76 total 2.5 s.
  test('import is idempotent, so a server failure is retried', () async {
    var calls = 0;
    final (import, _) = _on(
      () => ++calls < 3
          ? json(503, {
              'error': {'code': 'upstream_unavailable'},
            })
          : _imported,
    );
    expect(await import.open('tmdb:tv:100001'), _work);
    expect(calls, 3);
  });
}
