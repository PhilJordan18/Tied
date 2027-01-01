import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/supabase/supabase_rewatch_repository.dart';

import 'support.dart';

const _a = 'aaaaaaaa-bbbb-4ccc-8ddd-000000000001';

(SupabaseRewatchRepository, List<http.Request>) _on(
  Object? body, {
  int status = 200,
}) {
  final sent = <http.Request>[];
  final client = SupabaseClient(
    origin,
    'sb_publishable_test',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((request) async {
      sent.add(request);
      return http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json; charset=utf-8'},
        request: request,
      );
    }),
  );
  addTearDown(client.dispose);
  return (SupabaseRewatchRepository(client), sent);
}

void main() {
  test('reads all the pins: the value is sent, null', () async {
    final (pins, sent) = _on([
      {'work_id': _a},
    ]);
    expect(await pins.pins(), {_a});
    expect(sent.single.url.pathSegments.last, 'list_rewatch_reminders');
    expect(jsonDecode(sent.single.body), {'p_work_id': null});
  });

  test('a row that is not what was agreed is a failure', () async {
    final (pins, _) = _on([
      {'id': _a},
    ]);
    await expectLater(pins.pins(), throwsA(isA<DataFailure>()));
  });

  test('pins and unpins; a pin that was not there is fine', () async {
    final (pins, sent) = _on(false);
    await pins.pin(_a);
    await pins.unpin(_a);
    expect(
      [for (final r in sent) r.url.pathSegments.last],
      ['add_rewatch_reminder', 'remove_rewatch_reminder'],
    );
    for (final r in sent) {
      expect(jsonDecode(r.body), {'p_work_id': _a});
    }
  });

  test('a write is sent once, whatever happens', () async {
    final (pins, sent) = _on({'message': 'down'}, status: 503);
    await expectLater(pins.pin(_a), throwsA(isA<DataFailure>()));
    await expectLater(pins.unpin(_a), throwsA(isA<DataFailure>()));
    expect(sent, hasLength(2));
  });

  test('an address that is no id sends nothing', () async {
    final (pins, sent) = _on(null);
    await expectLater(pins.pin('nope'), throwsA(isA<DataFailure>()));
    expect(sent, isEmpty);
  });
}
