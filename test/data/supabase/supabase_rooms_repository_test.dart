import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/invitations_repository.dart';
import 'package:tied/data/rooms_repository.dart';
import 'package:tied/data/supabase/supabase_invitations_repository.dart';
import 'package:tied/data/supabase/supabase_rooms_repository.dart';

import 'support.dart';

const _id = '3f0d2c1e-8f1a-4f0e-9c55-0a1b2c3d4e5f';
const _token = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNO-_';

/// The repositories on a server that gives [answer], and what it was sent.
(SupabaseRoomsRepository, SupabaseInvitationsRepository, List<http.Request>)
_on(http.Response Function() answer) {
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
  return (
    SupabaseRoomsRepository(client),
    SupabaseInvitationsRepository(client),
    sent,
  );
}

http.Response _rows(List<Object?> rows) => http.Response(
  jsonEncode(rows),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Matcher _fails(FailureKind kind) =>
    throwsA(isA<DataFailure>().having((failure) => failure.kind, 'kind', kind));

Matcher _refuses(RoomRefusal refusal) =>
    throwsA(isA<RoomRefused>().having((e) => e.refusal, 'refusal', refusal));

void main() {
  test('reads the rooms and sends no person', () async {
    final (rooms, _, sent) = _on(
      () => _rows([
        {'id': _id, 'name': 'Les Corbeaux', 'archived_at': null},
        {'id': _id, 'name': 'Old', 'archived_at': '2026-12-24T20:00:00Z'},
      ]),
    );
    expect(
      [
        for (final room in await rooms.rooms('someone'))
          (room.name, room.archived),
      ],
      [('Les Corbeaux', false), ('Old', true)],
    );
    expect(sent.single.url.path, '/rest/v1/rooms');
    expect(sent.single.url.queryParameters['select'], 'id,name,archived_at');
    expect('${sent.single.url}', isNot(contains('someone')));
  });

  test('one room says since when it is archived, as the list does', () async {
    Object? at = '2026-12-24T20:00:00Z';
    final (rooms, _, sent) = _on(
      () => _rows([
        {'id': _id, 'name': 'Old', 'archived_at': at},
      ]),
    );
    final when = DateTime.utc(2026, 12, 24, 20);
    expect((await rooms.room(_id)).archivedAt, when);
    expect((await rooms.rooms('someone')).single.archivedAt, when);
    for (final one in sent) {
      expect(one.url.queryParameters['select'], 'id,name,archived_at');
    }

    at = null;
    expect((await rooms.room(_id)).archived, isFalse);
    // Never taken for a room in use.
    for (final unreadable in ['soon', 3]) {
      at = unreadable;
      await expectLater(rooms.room(_id), _fails(FailureKind.unexpected));
    }
  });

  test('a room that no row describes is not found', () async {
    final (rooms, _, _) = _on(() => _rows([]));
    await expectLater(rooms.room(_id), _fails(FailureKind.notFound));
  });

  test('an identifier that is not a UUID is not found, and nothing is '
      'sent', () async {
    final (rooms, invitations, sent) = _on(() => _rows([]));
    for (final call in [
      () => rooms.room('new-room'),
      () => rooms.members('new-room'),
      () => invitations.create('new-room'),
      () => invitations.newest('new-room'),
      () => invitations.revoke('new-room'),
    ]) {
      await expectLater(call(), _fails(FailureKind.notFound));
    }
    expect(sent, isEmpty);
  });

  test('the role of each member comes from the server', () async {
    final (rooms, _, sent) = _on(
      () => _rows([
        for (final (id, role) in [('m1', 'creator'), ('m2', 'member')])
          {
            'membership_id': 'x',
            'member_id': id,
            'display_name': 'Zoé',
            'role': role,
            'started_at': '2026-12-22T08:00:00+00:00',
          },
      ]),
    );
    final members = await rooms.members(_id);
    expect(members.map((member) => member.role), [
      MemberRole.creator,
      MemberRole.member,
    ]);
    expect(members.first.since, DateTime.utc(2026, 12, 22, 8));
    expect(sent.single.url.path, '/rest/v1/rpc/list_room_members');
    expect(jsonDecode(sent.single.body), {'p_room_id': _id});
  });

  test('a role nobody agreed on is a failure, not a guess', () async {
    final (rooms, _, _) = _on(
      () => _rows([
        {
          'member_id': 'm1',
          'membership_id': _id,
          'display_name': 'Zoé',
          'role': 'owner',
          'started_at': '2026-12-22T08:00:00+00:00',
        },
      ]),
    );
    await expectLater(rooms.members(_id), _fails(FailureKind.unexpected));
  });

  test('creates a room with the key, and tries again with the same '
      'one', () async {
    var calls = 0;
    final (rooms, _, sent) = _on(
      () => ++calls == 1
          ? json(503, {'message': 'down'})
          : _rows([
              {'id': _id, 'name': 'Ciné', 'created_at': 'x'},
            ]),
    );
    final room = await rooms.createRoom(name: 'Ciné', requestKey: 'k1');
    expect(room.id, _id);
    expect(sent, hasLength(2));
    for (final request in sent) {
      expect(request.url.path, '/rest/v1/rpc/create_room');
      expect(jsonDecode(request.body), {
        'p_request_key': 'k1',
        'p_name': 'Ciné',
      });
    }
  });

  for (final (code, message, refusal) in [
    ('22023', 'display_name_required', RoomRefusal.displayNameRequired),
    ('23505', 'request_key_conflict', RoomRefusal.alreadyCreated),
    ('22023', 'room_name_invalid', RoomRefusal.nameInvalid),
  ]) {
    test('$message has its own meaning and is tried once', () async {
      final (rooms, _, sent) = _on(
        () => json(400, {'code': code, 'message': message}),
      );
      await expectLater(
        rooms.createRoom(name: 'Ciné', requestKey: 'k1'),
        _refuses(refusal),
      );
      expect(sent, hasLength(1));
    });
  }

  for (final (status, code, message, kind) in [
    (403, '42501', 'room_unavailable', FailureKind.notFound),
    (400, '23514', 'room_archived', FailureKind.refused),
    (401, '42501', 'not_authenticated', FailureKind.authExpired),
    (400, '22023', 'request_key_required', FailureKind.refused),
    (400, '22023', 'request_key_too_long', FailureKind.refused),
  ]) {
    test('$message reads as ${kind.name}', () async {
      final (rooms, invitations, _) = _on(
        () => json(status, {'code': code, 'message': message}),
      );
      await expectLater(
        rooms.createRoom(name: 'Ciné', requestKey: 'k1'),
        _fails(kind),
      );
      await expectLater(invitations.create(_id), _fails(kind));
      await expectLater(invitations.revoke(_id), _fails(kind));
    });
  }

  test('creating a link is never tried again', () async {
    final (_, invitations, sent) = _on(() => json(503, {'message': 'down'}));
    await expectLater(invitations.create(_id), _fails(FailureKind.server));
    expect(sent, hasLength(1));
  });

  test('a new link gives its token; the error of a strange answer does not '
      'hold it', () async {
    Map<String, Object?> row(Object? expiresAt) => {
      'id': _id,
      'token': _token,
      'created_at': '2026-12-22T08:00:00+00:00',
      'expires_at': expiresAt,
    };
    final (_, invitations, sent) = _on(
      () => _rows([row('2026-12-29T08:00:00+00:00')]),
    );
    final link = await invitations.create(_id);
    expect(link.token, _token);
    expect(link.expiresAt, DateTime.utc(2026, 12, 29, 8));
    expect('$link', isNot(contains(_token)));
    expect(sent.single.url.path, '/rest/v1/rpc/create_invitation');

    final (_, broken, _) = _on(() => _rows([row(null)]));
    Object? thrown;
    try {
      await broken.create(_id);
    } on Object catch (error) {
      thrown = error;
    }
    expect(thrown, isA<DataFailure>());
    expect('$thrown', isNot(contains(_token)));
  });

  test('a cut-off answer does not put its link in the error', () async {
    final (_, invitations, _) = _on(
      () => http.Response('[{"id":"$_id","token":"$_token"', 200),
    );
    await expectLater(
      invitations.create(_id),
      throwsA(
        isA<DataFailure>()
            .having((failure) => failure.kind, 'kind', FailureKind.unexpected)
            .having((failure) => '$failure', 'text', isNot(contains(_token))),
      ),
    );
  });

  test('the newest link is the first of the list, or none', () async {
    Map<String, Object?> row(String id, String state) => {
      'id': id,
      'created_at': '2026-12-22T08:00:00+00:00',
      'expires_at': '2026-12-29T08:00:00+00:00',
      'state': state,
    };
    final (_, invitations, _) = _on(
      () => _rows([row('b', 'live'), row('a', 'revoked')]),
    );
    final newest = (await invitations.newest(_id))!;
    expect((newest.id, newest.state), ('b', InvitationState.live));
    final (_, none, _) = _on(() => _rows([]));
    expect(await none.newest(_id), isNull);
    final (_, ended, sent) = _on(() => _rows([row(_id, 'revoked')]));
    expect((await ended.revoke(_id)).live, isFalse);
    expect(jsonDecode(sent.single.body), {'p_invitation_id': _id});
  });

  test('removes one admission of one room', () async {
    final (rooms, _, sent) = _on(
      () => _rows([
        {'membership_id': _id, 'ended_at': '2026-12-23T12:00:00Z'},
      ]),
    );
    await rooms.remove(_id, _id);
    expect(sent.single.url.path, '/rest/v1/rpc/remove_member');
    expect(jsonDecode(sent.single.body), {
      'p_room_id': _id,
      'p_membership_id': _id,
    });
    await expectLater(rooms.remove(_id, 'x'), _fails(FailureKind.notFound));
    expect(sent, hasLength(1));
  });

  for (final (status, code, message, kind) in [
    (403, '42501', 'room_unavailable', FailureKind.notFound),
    (400, '23514', 'room_archived', FailureKind.refused),
    (400, '22023', 'member_unavailable', FailureKind.refused),
    (400, '23514', 'creator_not_removable', FailureKind.refused),
    (503, '503', 'down', FailureKind.server),
  ]) {
    test(
      'a removal answered $message is ${kind.name}, and sent once',
      () async {
        final (rooms, _, sent) = _on(
          () => json(status, {'code': code, 'message': message}),
        );
        await expectLater(rooms.remove(_id, _id), _fails(kind));
        expect(sent, hasLength(1));
      },
    );
  }

  test('leaves with one admission, and hands over to someone', () async {
    final (rooms, _, sent) = _on(
      () => _rows([
        {'membership_id': _id, 'ended_at': '2026-12-28T12:00:00Z'},
      ]),
    );
    const heir = '7f0d2c1e-8f1a-4f0e-9c55-0a1b2c3d4e5f';
    await rooms.leave(_id, _id);
    await rooms.handOver(_id, _id, heir);
    await rooms.close(_id, _id);
    expect(
      [
        for (final one in sent) [one.url.path, jsonDecode(one.body)],
      ],
      [
        [
          '/rest/v1/rpc/leave_room',
          {'p_room_id': _id, 'p_membership_id': _id},
        ],
        [
          '/rest/v1/rpc/hand_over_room',
          {'p_room_id': _id, 'p_membership_id': _id, 'p_successor_id': heir},
        ],
        [
          '/rest/v1/rpc/close_room',
          {'p_room_id': _id, 'p_membership_id': _id},
        ],
      ],
    );
  });

  test('a departure that did not arrive is sent again as it was', () async {
    var down = true;
    final (rooms, _, sent) = _on(() {
      if (down) {
        down = false;
        return json(503, {'code': '503', 'message': 'down'});
      }
      return _rows([]);
    });
    await rooms.leave(_id, _id);
    expect(sent, hasLength(2));
    expect(sent.first.body, sent.last.body);
  });

  for (final (code, message, refusal) in [
    ('23514', 'creator_cannot_leave', LeaveRefusal.creatorCannotLeave),
    ('22023', 'member_unavailable', LeaveRefusal.memberUnavailable),
    ('23514', 'members_remain', LeaveRefusal.membersRemain),
    ('23514', 'no_successor', LeaveRefusal.noSuccessor),
    ('23514', 'room_archived', LeaveRefusal.archived),
  ]) {
    test('a departure answered $message is refused, and sent once', () async {
      final (rooms, _, sent) = _on(
        () => json(400, {'code': code, 'message': message}),
      );
      await expectLater(
        rooms.handOver(_id, _id, _id),
        throwsA(
          isA<LeaveRefused>()
              .having((e) => e.refusal, 'refusal', refusal)
              .having((e) => e.kind, 'kind', FailureKind.refused),
        ),
      );
      expect(sent, hasLength(1));
    });
  }

  test('a room closed to them is not a refusal of the departure', () async {
    final (rooms, _, _) = _on(
      () => json(403, {'code': '42501', 'message': 'room_unavailable'}),
    );
    await expectLater(rooms.leave(_id, _id), _fails(FailureKind.notFound));
  });
}
