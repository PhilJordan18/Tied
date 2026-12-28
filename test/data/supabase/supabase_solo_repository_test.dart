import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/sessions_repository.dart';
import 'package:tied/data/solo_repository.dart';
import 'package:tied/data/supabase/supabase_solo_repository.dart';

import 'support.dart';

const _work = '7a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d';
const _alone = '11111111-2222-4333-8444-555555555555';
const _room = '22222222-3333-4444-8555-666666666666';
const _cycle = '33333333-4444-4555-8666-777777777777';

String _ep(int n) =>
    'aaaaaaaa-bbbb-4ccc-8ddd-${n.toRadixString(16).padLeft(12, '0')}';

late SupabaseClient _client;

(SupabaseSoloRepository, List<http.Request>) _on(
  http.Response Function(http.Request request) answer,
) {
  final sent = <http.Request>[];
  final client = SupabaseClient(
    origin,
    'sb_publishable_test',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((request) async {
      sent.add(request);
      final response = answer(request);
      return http.Response.bytes(
        response.bodyBytes,
        response.statusCode,
        headers: response.headers,
        request: request,
      );
    }),
  );
  _client = client;
  addTearDown(client.dispose);
  return (SupabaseSoloRepository(client), sent);
}

http.Response _rows(List<Object?> rows, {int from = 0, int? total}) =>
    http.Response(
      jsonEncode(rows),
      200,
      headers: {
        'content-type': 'application/json; charset=utf-8',
        'content-range':
            '${rows.isEmpty ? '*' : '$from-${from + rows.length - 1}'}'
            '/${total ?? rows.length}',
      },
    );

Map<String, Object?> _covered(String viewing, int n) => {
  'viewing_id': viewing,
  'episode_id': _ep(n),
};

bool _viewings(http.Request request) => request.url.path.endsWith('/viewings');

Matcher _fails(FailureKind kind) =>
    throwsA(isA<DataFailure>().having((e) => e.kind, 'kind', kind));

void main() {
  test('seen: every viewing, and the newest one alone apart', () async {
    final (solo, sent) = _on(
      (request) => _viewings(request)
          ? _rows([
              {'id': _alone},
            ])
          : _rows([
              _covered(_alone, 1),
              _covered(_alone, 2),
              _covered(_room, 2),
              _covered(_room, 3),
            ]),
    );
    final seen = await solo.seen(_work);
    expect(seen.all, {_ep(1), _ep(2), _ep(3)});
    expect(seen.alone, {_ep(1), _ep(2)});
    final asked = sent.singleWhere(_viewings).url.queryParameters;
    // The viewing that the server would join: newest, alone, not a catch-up.
    expect(asked['work_id'], 'eq.$_work');
    expect(asked['kind'], 'eq.solo');
    expect(asked['catch_up_target_viewing_id'], 'is.null');
    expect(asked['order'], startsWith('created_at.desc'));
    expect(asked['order'], contains('id.desc'));
    expect(asked['limit'], '1');
    final read = sent.singleWhere((r) => !_viewings(r)).url;
    expect(read.path, '/rest/v1/viewing_episode_coverage');
    expect(read.queryParameters['work_id'], 'eq.$_work');
  });

  test('seen: more than one page, and nothing at all', () async {
    final (solo, _) = _on((request) {
      if (_viewings(request)) return _rows([]);
      final from = int.parse(request.url.queryParameters['offset'] ?? '0');
      final size = from == 0 ? 1000 : 5;
      return _rows(
        [for (var i = 0; i < size; i++) _covered(_room, from + i)],
        from: from,
        total: 1005,
      );
    });
    final seen = await solo.seen(_work);
    expect(seen.all, hasLength(1005));
    expect(seen.alone, isEmpty);

    final (empty, _) = _on((_) => _rows([]));
    expect((await empty.seen(_work)).all, isEmpty);
  });

  test('seen: a cut or strange answer is a failure', () async {
    final (cut, _) = _on((r) => _viewings(r) ? _rows([]) : _rows([], total: 3));
    await expectLater(cut.seen(_work), _fails(FailureKind.unexpected));
    final (strange, _) = _on(
      (r) => _viewings(r)
          ? _rows([])
          : _rows([
              {'viewing_id': _alone, 'episode_id': null},
            ]),
    );
    await expectLater(strange.seen(_work), _fails(FailureKind.unexpected));
  });

  test('record: no cycle is sent, and only what the server says', () async {
    final (solo, sent) = _on(
      (_) => _rows([
        {
          'viewing_id': _alone,
          'episode_ids': [_ep(1), _ep(2), _ep(3)],
          'added_episode_ids': [_ep(3)],
          'already_recorded': false,
        },
      ]),
    );
    final saved = await solo.record(
      _work,
      episodeIds: {_ep(2), _ep(3)},
      key: 'k',
    );
    expect(sent.single.url.path, '/rest/v1/rpc/record_solo_viewing');
    expect(jsonDecode(sent.single.body), {
      'p_work_id': _work,
      'p_episode_ids': [_ep(2), _ep(3)],
      'p_request_key': 'k',
    });
    expect(saved.covered, {_ep(1), _ep(2), _ep(3)});
    expect(saved.added, {_ep(3)});
  });

  test('record: refused, unreachable then sent again, unreadable', () async {
    final (refused, once) = _on(
      (_) => http.Response(
        jsonEncode({'code': '23505', 'message': 'request_key_conflict: key'}),
        409,
        headers: {'content-type': 'application/json'},
      ),
    );
    Future<Object?> send(SupabaseSoloRepository solo) =>
        solo.record(_work, episodeIds: {_ep(1)}, key: 'k');
    await expectLater(send(refused), _fails(FailureKind.refused));
    expect(once, hasLength(1));

    var down = true;
    final (flaky, twice) = _on((_) {
      if (down) {
        down = false;
        return http.Response('{}', 503);
      }
      return _rows([
        {
          'viewing_id': _alone,
          'episode_ids': [_ep(1)],
          'added_episode_ids': <String>[],
          'already_recorded': true,
        },
      ]);
    });
    await send(flaky);
    expect(twice.map((r) => r.body).toSet(), hasLength(1), reason: 'one key');
    expect(twice, hasLength(2));

    final (strange, _) = _on(
      (_) => _rows([
        {'viewing_id': _alone, 'episode_ids': null},
      ]),
    );
    await expectLater(send(strange), _fails(FailureKind.unexpected));
    final (bad, none) = _on((_) => _rows([]));
    await expectLater(bad.seen('nope'), _fails(FailureKind.notFound));
    expect(none, isEmpty);
  });

  test('someone else signed in meanwhile: not sent again as them', () async {
    final (solo, sent) = _on((_) => http.Response('{}', 503));
    await _client.auth.setInitialSession(jsonEncode(sessionJson('a')));
    final outcome = expectLater(
      solo.record(_work, episodeIds: {_ep(1)}, key: 'k'),
      _fails(FailureKind.server),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await _client.auth.setInitialSession(jsonEncode(sessionJson('b')));
    await outcome;
    expect(sent, hasLength(1));
  });

  group('record a catch-up (#24)', () {
    http.Response refusal(String code, String message, int status) =>
        http.Response(
          jsonEncode({'code': code, 'message': message}),
          status,
          headers: {'content-type': 'application/json'},
        );
    Future<SoloRecording> send(SupabaseSoloRepository solo) => solo.record(
      _work,
      episodeIds: {_ep(6), _ep(7)},
      key: 'k',
      catchUpCycleId: _cycle,
    );
    final body = {
      'p_work_id': _work,
      'p_episode_ids': [_ep(6), _ep(7)],
      'p_request_key': 'k',
      'p_catch_up_cycle_id': _cycle,
    };

    test('the cycle of the gap is sent', () async {
      final (solo, sent) = _on(
        (_) => _rows([
          {
            'viewing_id': _alone,
            'episode_ids': [_ep(6), _ep(7)],
            'added_episode_ids': [_ep(6), _ep(7)],
            'already_recorded': false,
          },
        ]),
      );
      expect((await send(solo)).added, {_ep(6), _ep(7)});
      expect(jsonDecode(sent.single.body), body);
    });

    test('the room started the title again or was archived: told apart, '
        'sent once, never again without the cycle', () async {
      for (final (message, expected) in [
        ('cycle_closed: cycle $_cycle is closed', SessionRefusal.cycleClosed),
        ('room_archived: room $_room is archived', SessionRefusal.archived),
      ]) {
        final (solo, sent) = _on((_) => refusal('23514', message, 400));
        await expectLater(
          send(solo),
          throwsA(
            isA<SessionRefused>().having((e) => e.refusal, 'refusal', expected),
          ),
        );
        expect(sent.map((r) => jsonDecode(r.body)), [body]);
      }
    });

    test('no longer in the room: room_unavailable, sent once', () async {
      final (solo, sent) = _on(
        (_) => refusal('42501', 'room_unavailable', 403),
      );
      await expectLater(
        send(solo),
        throwsA(
          isA<DataFailure>()
              .having((e) => e.kind, 'kind', FailureKind.notFound)
              .having(isRoomUnavailable, 'room unavailable', isTrue),
        ),
      );
      expect(sent.map((r) => jsonDecode(r.body)), [body]);
    });

    test('an answer lost: sent again with the same key, episodes and '
        'cycle', () async {
      var down = true;
      final (solo, sent) = _on((_) {
        if (down) {
          down = false;
          return http.Response('{}', 503);
        }
        return _rows([
          {
            'viewing_id': _alone,
            'episode_ids': [_ep(6), _ep(7)],
            'added_episode_ids': <String>[],
            'already_recorded': true,
          },
        ]);
      });
      await send(solo);
      expect(sent.map((r) => jsonDecode(r.body)), [body, body]);
    });
  });
}
