import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/notifications_repository.dart';
import 'package:tied/data/supabase/supabase_notifications_repository.dart';

import 'support.dart';

late SupabaseClient _client;

(SupabaseNotificationsRepository, List<http.Request>) _on(
  FutureOr<http.Response> Function() answer,
) {
  final sent = <http.Request>[];
  final client = _client = SupabaseClient(
    origin,
    'sb_publishable_test',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((request) async {
      sent.add(request);
      final response = await answer();
      return http.Response(
        response.body,
        response.statusCode,
        headers: {'content-type': 'application/json; charset=utf-8'},
        request: request,
      );
    }),
  );
  addTearDown(client.dispose);
  return (SupabaseNotificationsRepository(client), sent);
}

Map<String, Object?> _row(
  String id, {
  Object? kind = 'removed_from_room',
  String? room,
  String? read,
  Object? created = '2026-12-28T10:00:00+00:00',
}) => {
  'id': id,
  'kind': kind,
  'room_name': 'Les Corbeaux',
  'room_id': room,
  'created_at': created,
  'read_at': read,
};

http.Response _rows(List<Object?> rows) => http.Response(jsonEncode(rows), 200);

Matcher _fails(FailureKind kind) =>
    throwsA(isA<DataFailure>().having((e) => e.kind, 'kind', kind));

void main() {
  test('both kinds are read, in the order of the server', () async {
    final (notices, sent) = _on(
      () => _rows([
        _row('a', kind: 'became_creator', room: 'r1'),
        _row('b', read: '2026-12-28T11:00:00+00:00'),
      ]),
    );
    expect(await notices.list(), [
      (
        id: 'a',
        kind: NotificationKind.becameCreator,
        roomName: 'Les Corbeaux',
        roomId: 'r1',
        at: DateTime.utc(2026, 12, 28, 10),
        read: false,
      ),
      (
        id: 'b',
        kind: NotificationKind.removedFromRoom,
        roomName: 'Les Corbeaux',
        roomId: null,
        at: DateTime.utc(2026, 12, 28, 10),
        read: true,
      ),
    ]);
    expect(sent.single.method, 'POST');
    expect(sent.single.url.path, endsWith('/rpc/list_notifications'));
  });

  test('the three kinds of an archive are read (#60)', () async {
    final (notices, _) = _on(
      () => _rows([
        for (final kind in [
          'archive_requested',
          'room_archived',
          'archive_refused',
        ])
          _row(kind, kind: kind, room: 'r1'),
      ]),
    );
    expect(
      [for (final one in await notices.list()) (one.kind, one.roomId)],
      [
        (NotificationKind.archiveRequested, 'r1'),
        (NotificationKind.roomArchived, 'r1'),
        (NotificationKind.archiveRefused, 'r1'),
      ],
    );
  });

  test('a kind this version does not know is left out', () async {
    final (notices, _) = _on(
      () => _rows([_row('a', kind: 'something_newer', room: 'r1'), _row('b')]),
    );
    expect([for (final one in await notices.list()) one.id], ['b']);
  });

  test('a row that is not what was agreed is a failure', () async {
    for (final row in [
      _row('a', kind: null),
      _row('a', created: 'yesterday'),
      {'kind': 'removed_from_room'},
    ]) {
      final (notices, _) = _on(() => _rows([row]));
      await expectLater(notices.list(), _fails(FailureKind.unexpected));
    }
  });

  test('marking sends the ids', () async {
    final (notices, sent) = _on(() => http.Response('', 204));
    await notices.markRead({'a', 'b'});
    expect(sent.single.url.path, endsWith('/rpc/mark_notifications_read'));
    expect(jsonDecode(sent.single.body), {
      'p_notification_ids': ['a', 'b'],
    });
  });

  test('without the functions, it is asked once', () async {
    final (notices, sent) = _on(
      () => http.Response(
        '{"code":"PGRST202","message":"none","details":null,"hint":null}',
        404,
      ),
    );
    await expectLater(notices.list(), _fails(FailureKind.unexpected));
    expect(sent, hasLength(1));
  });

  test('both are tried again when Tied is down', () async {
    var down = true;
    final (notices, sent) = _on(() {
      if (down) {
        down = false;
        return http.Response('{}', 503);
      }
      return _rows([]);
    });
    expect(await notices.list(), isEmpty);
    down = true;
    await notices.markRead({'a'});
    expect(sent, hasLength(4));
  });

  test('a marking is not sent again for the next person', () async {
    final (notices, sent) = _on(() async {
      await _client.auth.setInitialSession(jsonEncode(sessionJson('b')));
      return http.Response('{}', 503);
    });
    await _client.auth.setInitialSession(jsonEncode(sessionJson('a')));
    await expectLater(notices.markRead({'a'}), _fails(FailureKind.server));
    expect(_client.auth.currentUser?.id, 'b');
    expect(sent, hasLength(1));
  });
}
