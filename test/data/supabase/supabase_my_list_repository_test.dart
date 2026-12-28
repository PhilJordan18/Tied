import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/my_list_repository.dart';
import 'package:tied/data/supabase/supabase_history_repository.dart';
import 'package:tied/data/supabase/supabase_my_list_repository.dart';

import 'support.dart';

String _id(int n) =>
    'aaaaaaaa-bbbb-4ccc-8ddd-${n.toRadixString(16).padLeft(12, '0')}';

(SupabaseClient, List<http.Request>) _client(
  FutureOr<Object?> Function(http.Request request) answer,
) {
  final sent = <http.Request>[];
  final client = SupabaseClient(
    origin,
    'sb_publishable_test',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((request) async {
      sent.add(request);
      final body = await answer(request);
      return body is http.Response
          ? http.Response(
              body.body,
              body.statusCode,
              headers: body.headers,
              request: request,
            )
          : http.Response(
              jsonEncode(body),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
              request: request,
            );
    }),
  );
  addTearDown(client.dispose);
  return (client, sent);
}

(SupabaseMyListRepository, List<http.Request>) _on(
  FutureOr<Object?> Function(http.Request request) answer,
) {
  final (client, sent) = _client(answer);
  return (SupabaseMyListRepository(client), sent);
}

Map<String, Object?> _row(int n, {String status = 'planned', int? total = 5}) =>
    {
      'work_id': _id(n),
      'status': status,
      'seen_count': 2,
      'episode_count': total,
    };

List<String> _names(List<http.Request> sent) => [
  for (final request in sent) request.url.pathSegments.last,
];

final _down = http.Response('{}', 503);

Matcher _fails(FailureKind kind) =>
    throwsA(isA<DataFailure>().having((e) => e.kind, 'kind', kind));

void main() {
  test('the whole list: every status, an unknown number', () async {
    final (list, sent) = _on(
      (_) => [
        _row(1, status: 'watching', total: null),
        _row(2),
        _row(3, status: 'on_hold'),
        _row(4, status: 'completed'),
        _row(5, status: 'dropped'),
      ],
    );
    final all = await list.entries();
    expect(all.map((e) => e.status), ListStatus.values);
    expect(all.first, (
      workId: _id(1),
      status: ListStatus.watching,
      seen: 2,
      total: null,
    ));
    // Null must be sent: the function has no default.
    expect(jsonDecode(sent.single.body), {'p_work_id': null});
  });

  test('more than one page, a title that comes twice', () async {
    final (list, sent) = _on((request) {
      final from = int.parse(request.url.queryParameters['offset'] ?? '0');
      return [
        for (var i = 0; i < (from == 0 ? 1000 : 5); i++)
          _row(from == 0 ? i : 999 + i),
      ];
    });
    expect(await list.entries(), hasLength(1004));
    expect(sent, hasLength(2));
  });

  test('a page that fails or is not understood: no half list', () async {
    final (cut, _) = _on(
      (request) => (request.url.queryParameters['offset'] ?? '0') == '0'
          ? [for (var i = 0; i < 1000; i++) _row(i)]
          : http.Response('{"code":"42501","message":"x"}', 403),
    );
    await expectLater(cut.entries(), _fails(FailureKind.notFound));
    final (strange, _) = _on((_) => [_row(1, status: 'paused')]);
    await expectLater(strange.entries(), _fails(FailureKind.unexpected));
  });

  test('adding: written only when it is not there', () async {
    final (absent, sent) = _on(
      (r) => r.url.path.endsWith('list_library') ? <Object>[] : null,
    );
    await absent.add(_id(1), ListStatus.onHold);
    expect(_names(sent), ['list_library', 'set_library_status']);
    expect(jsonDecode(sent.first.body), {'p_work_id': _id(1)});
    expect(jsonDecode(sent.last.body), {
      'p_work_id': _id(1),
      'p_status': 'on_hold',
    });

    final (there, read) = _on((_) => [_row(1, status: 'completed')]);
    expect(await there.add(_id(1), ListStatus.planned), ListStatus.completed);
    expect(_names(read), ['list_library']);
  });

  test('adding: nothing is written when the list cannot be read', () async {
    final (list, sent) = _on((_) => _down);
    await expectLater(
      list.add(_id(1), ListStatus.planned),
      throwsA(isA<DataFailure>()),
    );
    expect(_names(sent), ['list_library']);
  });

  test('adding: nothing is written for whoever signed in meanwhile', () async {
    late final SupabaseClient client;
    final List<http.Request> sent;
    (client, sent) = _client((request) async {
      await client.auth.setInitialSession(jsonEncode(sessionJson('b')));
      return <Object>[];
    });
    await client.auth.setInitialSession(jsonEncode(sessionJson('a')));
    await expectLater(
      SupabaseMyListRepository(client).add(_id(1), ListStatus.planned),
      _fails(FailureKind.authExpired),
    );
    expect(_names(sent), ['list_library']);
  });

  test('a change and a removal are sent once, whatever happens', () async {
    final (list, sent) = _on((_) => _down);
    await expectLater(
      list.change(_id(1), ListStatus.dropped),
      throwsA(isA<DataFailure>()),
    );
    await expectLater(list.remove(_id(1)), throwsA(isA<DataFailure>()));
    expect(_names(sent), ['set_library_status', 'remove_from_library']);
  });

  test('a removal of a title that was not there is fine', () async {
    final (list, sent) = _on((_) => false);
    await list.remove(_id(1));
    expect(jsonDecode(sent.single.body), {'p_work_id': _id(1)});
  });

  test('names: read in groups, and one that fails fails them all', () async {
    final ids = {for (var i = 0; i < 250; i++) _id(i)};
    List<Map<String, Object?>> names(http.Request request) => [
      for (final id in ids)
        if (request.url.queryParameters['id']!.contains(id))
          {
            'id': id,
            'kind': 'series',
            'title': 'T',
            'airing': null,
            'poster_path': '/a.jpg',
          },
    ];
    final (client, sent) = _client(names);
    final works = await SupabaseHistoryRepository(client).works(ids);
    expect(works, hasLength(250));
    expect(works[_id(0)]!.titles.posterPath, '/a.jpg');
    expect(sent, hasLength(3));

    final (broken, _) = _client(
      (r) => r.url.queryParameters['id']!.contains(_id(150))
          ? http.Response('{"code":"42501","message":"x"}', 403)
          : names(r),
    );
    await expectLater(
      SupabaseHistoryRepository(broken).works(ids),
      _fails(FailureKind.notFound),
    );
  });
}
