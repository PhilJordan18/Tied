import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/join_requests_repository.dart';
import 'package:tied/data/supabase/supabase_join_requests_repository.dart';

import 'support.dart';

const _id = '3f0d2c1e-8f1a-4f0e-9c55-0a1b2c3d4e5f';
const _noah = JoinRequest(id: _id, displayName: 'Noah ');

(SupabaseJoinRequestsRepository, List<http.Request>) _on(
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
  return (SupabaseJoinRequestsRepository(client), sent);
}

http.Response _rows(List<Object?> rows) => http.Response(
  jsonEncode(rows),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Matcher _fails(FailureKind kind) =>
    throwsA(isA<DataFailure>().having((failure) => failure.kind, 'kind', kind));

void main() {
  test('reads who waits, in the order of the server', () async {
    final (requests, sent) = _on(
      () => _rows([
        {'id': _id, 'display_name': 'Noah', 'requested_at': 'x'},
        {'id': 'b', 'display_name': 'Zoé', 'requested_at': 'y'},
      ]),
    );
    final waiting = await requests.waiting(_id);
    expect(waiting.map((request) => request.displayName), ['Noah', 'Zoé']);
    expect(sent.single.url.path, '/rest/v1/rpc/list_join_requests');
    expect(jsonDecode(sent.single.body), {'p_room_id': _id});
  });

  for (final accept in [true, false]) {
    test('accept: $accept sends the name as it was read, and is tried '
        'again', () async {
      var calls = 0;
      final (requests, sent) = _on(
        () => ++calls == 1
            ? json(503, {'message': 'down'})
            : _rows([
                {'id': _id, 'outcome': accept ? 'accepted' : 'refused'},
              ]),
      );
      await requests.answer(_noah, accept: accept);
      expect(sent, hasLength(2));
      for (final request in sent) {
        expect(request.url.path, '/rest/v1/rpc/answer_join_request');
        expect(jsonDecode(request.body), {
          'p_request_id': _id,
          'p_accept': accept,
          'p_name_seen': 'Noah ',
        });
      }
    });
  }

  test('an outcome that is not the one asked for is a failure', () async {
    final (requests, _) = _on(
      () => _rows([
        {'id': _id, 'outcome': 'refused'},
      ]),
    );
    await expectLater(
      requests.answer(_noah, accept: true),
      _fails(FailureKind.unexpected),
    );
  });

  for (final (message, refusal) in [
    ('join_request_closed', JoinRefusal.closed),
    ('display_name_changed', JoinRefusal.nameChanged),
  ]) {
    test('$message has its own meaning and is tried once', () async {
      final (requests, sent) = _on(
        () => json(400, {'code': '23514', 'message': message}),
      );
      await expectLater(
        requests.answer(_noah, accept: true),
        throwsA(
          isA<JoinAnswerRefused>().having((e) => e.refusal, 'why', refusal),
        ),
      );
      expect(sent, hasLength(1));
    });
  }

  for (final (status, code, message, kind) in [
    (403, '42501', 'room_unavailable', FailureKind.notFound),
    (400, '23514', 'room_archived', FailureKind.refused),
    (401, '42501', 'not_authenticated', FailureKind.authExpired),
  ]) {
    test('$message reads as ${kind.name}', () async {
      final (requests, _) = _on(
        () => json(status, {'code': code, 'message': message}),
      );
      await expectLater(requests.waiting(_id), _fails(kind));
      await expectLater(requests.answer(_noah, accept: true), _fails(kind));
    });
  }

  test('an identifier that is not a UUID is not found, and nothing is '
      'sent', () async {
    final (requests, sent) = _on(() => _rows([]));
    await expectLater(requests.waiting('r1'), _fails(FailureKind.notFound));
    await expectLater(
      requests.answer(
        const JoinRequest(id: 'x', displayName: 'Noah'),
        accept: true,
      ),
      _fails(FailureKind.notFound),
    );
    expect(sent, isEmpty);
  });

  group('an invitation', () {
    Map<String, Object?> invitation(String state, [String? roomId]) => {
      'room_name': 'Ciné',
      'inviter_name': 'Lina',
      'expires_at': '2026-12-29T12:00:00Z',
      'state': state,
      'room_id': roomId,
    };

    for (final (state, roomId) in [
      ('none', null),
      ('waiting', null),
      ('member', _id),
    ]) {
      test('is read with its token in the body only: $state', () async {
        final (requests, sent) = _on(() => _rows([invitation(state, roomId)]));
        final preview = await requests.preview('tok');
        expect(preview.roomName, 'Ciné');
        expect(preview.inviterName, 'Lina');
        expect(preview.standing.name, state);
        expect(preview.roomId, roomId);
        expect(sent.single.url.toString(), isNot(contains('tok')));
        expect(sent.single.url.path, '/rest/v1/rpc/preview_invitation');
        expect(jsonDecode(sent.single.body), {'p_token': 'tok'});
      });
    }

    for (final rows in <List<Object?>>[
      [],
      [invitation('member')],
      [invitation('none', _id)],
      [invitation('other')],
    ]) {
      test('that is not what was agreed is a failure: $rows', () async {
        final (requests, _) = _on(() => _rows(rows));
        await expectLater(
          requests.preview('tok'),
          _fails(FailureKind.unexpected),
        );
      });
    }

    test('is asked for again after a lost answer, and says where the person '
        'stands', () async {
      var calls = 0;
      final (requests, sent) = _on(
        () => ++calls == 1
            ? json(503, {'message': 'down'})
            : _rows([
                {'state': 'waiting', 'room_id': null, 'request_id': _id},
              ]),
      );
      expect(await requests.ask('tok'), isNull);
      expect(sent, hasLength(2));
      expect(sent.last.url.path, '/rest/v1/rpc/request_to_join');
      expect(jsonDecode(sent.last.body), {'p_token': 'tok'});

      final (member, _) = _on(
        () => _rows([
          {'state': 'member', 'room_id': _id, 'request_id': null},
        ]),
      );
      expect(await member.ask('tok'), _id);
    });

    test('that opens nothing, and a missing name, have their own '
        'meaning', () async {
      final (closed, sent) = _on(
        () => json(403, {'code': '42501', 'message': 'invitation_unavailable'}),
      );
      final unavailable = throwsA(isA<InvitationUnavailable>());
      await expectLater(closed.preview('tok'), unavailable);
      await expectLater(closed.ask('tok'), unavailable);
      expect(sent, hasLength(2), reason: 'each tried once');
      final (nameless, _) = _on(
        () => json(400, {'code': '22023', 'message': 'display_name_required'}),
      );
      await expectLater(nameless.ask('tok'), throwsA(isA<JoinNameRequired>()));
      final (signedOut, _) = _on(
        () => json(403, {'code': '42501', 'message': 'not_authenticated'}),
      );
      await expectLater(
        signedOut.preview('tok'),
        _fails(FailureKind.authExpired),
      );
    });
  });

  test('reads the requests of the person', () async {
    final (requests, sent) = _on(
      () => _rows([
        {'id': _id, 'room_name': 'Ciné', 'requested_at': 'x'},
      ]),
    );
    final mine = await requests.mine();
    expect((mine.single.id, mine.single.roomName), (_id, 'Ciné'));
    expect(sent.single.url.path, '/rest/v1/rpc/my_join_requests');
  });
}
