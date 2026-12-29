import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tied/data/archive_repository.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/supabase/supabase_archive_repository.dart';

import 'support.dart';

const _id = '3f0d2c1e-8f1a-4f0e-9c55-0a1b2c3d4e5f';
const _mine = '7f0d2c1e-8f1a-4f0e-9c55-0a1b2c3d4e5f';

/// The repository on a server that gives [answer], what it was sent, and the
/// client that says who is signed in.
(SupabaseArchiveRepository, List<http.Request>, SupabaseClient) _on(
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
  return (SupabaseArchiveRepository(client), sent, client);
}

http.Response _rows(List<Object?> rows) => http.Response(
  jsonEncode(rows),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, Object?> _row({
  String state = 'waiting',
  bool mine = false,
  String? agreedBy,
  bool agreedByMe = false,
}) => {
  'request_id': _id,
  'state': state,
  'requested_at': '2026-12-29T12:00:00Z',
  'requested_by_name': 'Lina',
  'requested_by_me': mine,
  'closed_at': null,
  'agreed_by_name': agreedBy,
  'agreed_by_me': agreedByMe,
};

Matcher _fails(FailureKind kind) =>
    throwsA(isA<DataFailure>().having((failure) => failure.kind, 'kind', kind));

/// Each write, once.
final _writes = <String, Future<void> Function(ArchiveRepository)>{
  'request_archive': (archive) => archive.ask(_id, _mine, requestKey: 'k'),
  'answer_archive_request': (archive) => archive.answer(_id, accept: true),
  'cancel_archive_request': (archive) => archive.cancel(_id),
  'archive_room': (archive) => archive.archiveAlone(_id, _mine),
};

void main() {
  test('reads the latest request, or that there is none', () async {
    var rows = <Object?>[_row()];
    final (archive, sent, _) = _on(() => _rows(rows));
    expect(await archive.latest(_id), (
      id: _id,
      state: ArchiveState.waiting,
      askedBy: 'Lina',
      mine: false,
      agreedBy: null,
      agreedByMe: false,
    ));
    expect(sent.single.url.path, '/rest/v1/rpc/get_archive_request');
    expect(jsonDecode(sent.single.body), {'p_room_id': _id});

    rows = [_row(state: 'agreed', mine: true, agreedBy: 'Noah')];
    final agreed = (await archive.latest(_id))!;
    expect(
      (agreed.state, agreed.mine, agreed.agreedBy, agreed.agreedByMe),
      (ArchiveState.agreed, true, 'Noah', false),
    );

    rows = [];
    expect(await archive.latest(_id), isNull);
  });

  for (final state in ['refused', 'cancelled']) {
    test('a request that ended as $state', () async {
      final (archive, _, _) = _on(() => _rows([_row(state: state)]));
      expect((await archive.latest(_id))!.state.name, state);
    });
  }

  for (final (what, row) in [
    ('a state this app does not know', _row(state: 'expired')),
    ('a row without who asked', _row()..remove('requested_by_name')),
  ]) {
    test('$what is a failure, never "no request"', () async {
      final (archive, _, _) = _on(() => _rows([row]));
      await expectLater(archive.latest(_id), _fails(FailureKind.unexpected));
    });
  }

  test('a server without the function fails, once', () async {
    final (archive, sent, _) = _on(
      () => json(404, {'code': 'PGRST202', 'message': 'no function'}),
    );
    await expectLater(archive.latest(_id), throwsA(isA<DataFailure>()));
    expect(sent, hasLength(1));
  });

  test('each write sends what the server expects, and no person', () async {
    final (archive, sent, _) = _on(() => _rows([]));
    for (final write in _writes.values) {
      await write(archive);
    }
    await archive.answer(_id, accept: false);
    expect(
      [
        for (final one in sent)
          [one.url.pathSegments.last, jsonDecode(one.body)],
      ],
      [
        [
          'request_archive',
          {'p_room_id': _id, 'p_membership_id': _mine, 'p_request_key': 'k'},
        ],
        [
          'answer_archive_request',
          {'p_request_id': _id, 'p_accept': true},
        ],
        [
          'cancel_archive_request',
          {'p_request_id': _id},
        ],
        [
          'archive_room',
          {'p_room_id': _id, 'p_membership_id': _mine},
        ],
        [
          'answer_archive_request',
          {'p_request_id': _id, 'p_accept': false},
        ],
      ],
    );
  });

  for (final MapEntry(key: name, value: write) in _writes.entries) {
    test('$name: an answer lost on the way is sent again as it was', () async {
      var lost = true;
      final (archive, sent, _) = _on(() {
        if (lost) {
          lost = false;
          throw http.ClientException('gone');
        }
        return _rows([]);
      });
      await write(archive);
      expect(sent, hasLength(2));
      expect(sent.first.body, sent.last.body);
    });

    test('$name: never sent again for whoever signed in meanwhile', () async {
      final (archive, sent, client) = _on(
        () => json(503, {'code': '503', 'message': 'down'}),
      );
      Future<void> signIn(String id) =>
          client.auth.recoverSession(jsonEncode(sessionJson(id)));
      await signIn(_mine);
      final failed = expectLater(write(archive), _fails(FailureKind.server));
      await signIn(_id);
      await failed;
      expect(sent, hasLength(1));
    });

    test('$name: a room closed to them is not found', () async {
      final (archive, sent, _) = _on(
        () => json(403, {'code': '42501', 'message': 'room_unavailable'}),
      );
      await expectLater(write(archive), _fails(FailureKind.notFound));
      expect(sent, hasLength(1));
    });
  }

  for (final (code, message, refusal) in [
    ('23514', 'archive_request_open', ArchiveRefusal.alreadyAsked),
    ('23514', 'archive_request_closed', ArchiveRefusal.requestOver),
    ('23514', 'no_member_to_answer', ArchiveRefusal.nobodyToAnswer),
    ('22023', 'member_unavailable', ArchiveRefusal.notNow),
    ('23514', 'members_remain', ArchiveRefusal.membersRemain),
    ('23514', 'room_archived', ArchiveRefusal.archived),
  ]) {
    test('$message is refused, and sent once', () async {
      final (archive, sent, _) = _on(
        () => json(400, {'code': code, 'message': message}),
      );
      await expectLater(
        archive.answer(_id, accept: true),
        throwsA(
          isA<ArchiveRefused>()
              .having((e) => e.refusal, 'refusal', refusal)
              .having((e) => e.kind, 'kind', FailureKind.refused),
        ),
      );
      expect(sent, hasLength(1));
    });
  }

  test('an address that is not an ID sends nothing', () async {
    final (archive, sent, _) = _on(() => _rows([]));
    await expectLater(archive.latest('x'), _fails(FailureKind.notFound));
    await expectLater(archive.cancel('x'), _fails(FailureKind.notFound));
    expect(sent, isEmpty);
  });
}
