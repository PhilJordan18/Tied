import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/supabase/supabase_profile_repository.dart';

import 'support.dart';

/// The repository on a server that gives [answer], and what it was sent.
(SupabaseProfileRepository, List<http.Request>) _on(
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
  return (SupabaseProfileRepository(client), sent);
}

http.Response _rows(List<Object?> rows) => http.Response(
  jsonEncode(rows),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Matcher _fails(FailureKind kind) =>
    throwsA(isA<DataFailure>().having((failure) => failure.kind, 'kind', kind));

void main() {
  test('reads the name of the session, and sends no identifier', () async {
    final (profiles, sent) = _on(
      () => _rows([
        {'id': 'm1', 'display_name': 'Zoé'},
      ]),
    );
    expect(await profiles.displayName(), 'Zoé');
    expect(sent.single.url.path, '/rest/v1/profiles');
    expect(sent.single.url.queryParameters, {'select': 'id,display_name'});
  });

  test('a profile without a name is null; no profile is a failure', () async {
    final (nameless, _) = _on(
      () => _rows([
        {'id': 'm1', 'display_name': null},
      ]),
    );
    expect(await nameless.displayName(), isNull);
    final (missing, _) = _on(() => _rows([]));
    await expectLater(missing.displayName(), _fails(FailureKind.unexpected));
  });

  test('writes through the function and returns what was written', () async {
    final (profiles, sent) = _on(
      () => _rows([
        {'id': 'm1', 'display_name': 'Noah'},
      ]),
    );
    expect(await profiles.setDisplayName(' Noah'), 'Noah');
    expect(sent.single.method, 'POST');
    expect(sent.single.url.path, '/rest/v1/rpc/set_my_display_name');
    expect(jsonDecode(sent.single.body), {'p_display_name': ' Noah'});
  });

  test('an update that returns no row is a failure', () async {
    final (profiles, _) = _on(() => _rows([]));
    await expectLater(
      profiles.setDisplayName('Noah'),
      _fails(FailureKind.unexpected),
    );
  });

  test('a refusal is attempted once', () async {
    final (profiles, sent) = _on(
      () => json(400, {'code': '22023', 'message': 'display_name_invalid'}),
    );
    await expectLater(
      profiles.setDisplayName('Noah'),
      _fails(FailureKind.refused),
    );
    expect(sent, hasLength(1));
  });
}
