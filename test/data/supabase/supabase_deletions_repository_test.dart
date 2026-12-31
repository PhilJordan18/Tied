import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/deletions_repository.dart';
import 'package:tied/data/playlist_repository.dart';
import 'package:tied/data/sessions_repository.dart';
import 'package:tied/data/supabase/supabase_deletions_repository.dart';
import 'package:tied/data/supabase/supabase_sessions_repository.dart';

import 'support.dart';

const _room = '11111111-3333-4444-8555-666666666666';
const _session = '22222222-3333-4444-8555-666666666666';
const _work = '33333333-3333-4444-8555-666666666666';
const _lina = '88888888-3333-4444-8555-666666666666';

(SupabaseClient, List<http.Request>) _on(
  Object? Function(http.Request request) answer, {
  int status = 200,
}) {
  final sent = <http.Request>[];
  final client = SupabaseClient(
    origin,
    'sb_publishable_test',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((request) async {
      sent.add(request);
      return http.Response.bytes(
        utf8.encode(jsonEncode(answer(request))),
        status,
        headers: {'content-type': 'application/json; charset=utf-8'},
        request: request,
      );
    }),
  );
  addTearDown(client.dispose);
  return (client, sent);
}

Map<String, Object?> _body(http.Request request) =>
    jsonDecode(request.body) as Map<String, Object?>;

Map<String, Object?> _room1({String? membership}) => {
  'resume_before': 10,
  'resume_after': 6,
  'state_before': 'finished',
  'state_after': 'watching',
  'is_current_title': true,
  'was_only_session': false,
  'membership_id': membership,
  'display_name': membership == null ? null : 'Lina',
  'removed_ordinals': membership == null ? null : [6, 7, 8, 9],
  'entering_ordinals': membership == null ? null : <int>[],
  'leaving_ordinals': membership == null ? null : [6],
};

/// Deleting a session on Supabase (#256).
void main() {
  test('preview: the room line and one change per person', () async {
    final (client, sent) = _on((_) => [_room1(membership: _lina)]);
    final preview = await SupabaseDeletionsRepository(client)
        .preview(sessionId: _session, expectedRevision: 2);
    expect(sent.single.url.path, '/rest/v1/rpc/preview_session_deletion');
    expect(_body(sent.single), {
      'p_session_id': _session,
      'p_expected_revision': 2,
    });
    expect((preview.resumeBefore, preview.resumeAfter), (10, 6));
    expect(preview.stateBefore, TitleState.finished);
    expect(preview.stateAfter, TitleState.toWatch);
    expect((preview.isCurrentTitle, preview.wasOnlySession), (true, false));
    final lina = preview.people.single;
    expect(lina.membershipId, _lina);
    expect(lina.name, 'Lina');
    expect(lina.removed, [6, 7, 8, 9]);
    expect(lina.leaving, [6]);
  });

  test('preview: the row without a person says nobody changes', () async {
    final (client, _) = _on((_) => [_room1()]);
    final preview = await SupabaseDeletionsRepository(client)
        .preview(sessionId: _session, expectedRevision: 1);
    expect(preview.people, isEmpty);
    expect(preview.resumeAfter, 6);
  });

  test('delete: the revision is sent, already_deleted is read', () async {
    final (client, sent) = _on(
      (_) => [
        {
          'session_id': _session,
          'resume_ordinal': null,
          'already_deleted': true,
        },
      ],
    );
    final done = await SupabaseDeletionsRepository(client)
        .delete(sessionId: _session, expectedRevision: 3);
    expect(sent.single.url.path, '/rest/v1/rpc/delete_watch_session');
    expect(_body(sent.single), {
      'p_session_id': _session,
      'p_expected_revision': 3,
    });
    expect((done.resumeOrdinal, done.alreadyDeleted), (null, true));
  });

  test('deleted: the evening as it was, and who deleted it', () async {
    final (client, sent) = _on(
      (_) => [
        {
          'session_id': _session,
          'work_id': _work,
          'cycle_number': 1,
          'confirmed_at': '2026-12-18T20:00:00Z',
          'deleted_by_name': 'Lina',
          'deleted_at': '2026-12-29T10:00:00Z',
          'episode_ordinals': [6, 7, 8, 9],
          'attended': true,
          'other_attendee_names': ['Inès', 'Noah'],
          'former_attendee_names': ['Inès'],
          'revision': 2,
        },
      ],
    );
    final all = await SupabaseDeletionsRepository(client).deleted(_room);
    expect(sent.single.url.path, '/rest/v1/rpc/list_deleted_sessions');
    expect(_body(sent.single), {'p_room_id': _room});
    final one = all.single;
    expect(one.deletedBy, 'Lina');
    expect(one.deletedAt, DateTime.utc(2026, 12, 29, 10));
    expect(one.episodes, [6, 7, 8, 9]);
    expect(one.attended, isTrue);
    expect(one.others, ['Inès', 'Noah']);
    expect(one.former, ['Inès']);
  });

  for (final (code, refusal) in [
    ('session_changed', DeletionRefusal.changed),
    ('room_archived', DeletionRefusal.archived),
    ('cycle_closed', DeletionRefusal.cycleClosed),
    ('session_deleted', DeletionRefusal.deleted),
  ]) {
    test('preview and delete: $code is told once, never retried', () async {
      final (client, sent) = _on(
        (_) => {'code': '23514', 'message': code},
        status: 400,
      );
      final repo = SupabaseDeletionsRepository(client);
      final refused = throwsA(
        isA<DeletionRefused>().having((e) => e.refusal, 'refusal', refusal),
      );
      await expectLater(
        repo.preview(sessionId: _session, expectedRevision: 1),
        refused,
      );
      await expectLater(
        repo.delete(sessionId: _session, expectedRevision: 1),
        refused,
      );
      expect(sent, hasLength(2));
    });
  }

  test('delete: someone who may not delete is not found', () async {
    final (client, _) = _on(
      (_) => {'code': '42501', 'message': 'room_unavailable'},
      status: 403,
    );
    await expectLater(
      SupabaseDeletionsRepository(client)
          .delete(sessionId: _session, expectedRevision: 1),
      throwsA(
        isA<DataFailure>().having((e) => e.kind, 'kind', FailureKind.notFound),
      ),
    );
  });

  test('a waiting evening sent again after its deletion: refused as deleted, '
      'and get_confirmation says the same', () async {
    final (client, sent) = _on(
      (_) => {'code': '23514', 'message': 'session_deleted'},
      status: 400,
    );
    final sessions = SupabaseSessionsRepository(client);
    final deleted = throwsA(
      isA<SessionRefused>().having(
        (e) => e.refusal,
        'refusal',
        SessionRefusal.deleted,
      ),
    );
    await expectLater(
      sessions.confirmSession(
        roomId: _room,
        workId: _work,
        cycleId: null,
        resumeOrdinal: 6,
        episodeIds: const {'aaaaaaaa-bbbb-4ccc-8ddd-000000000006'},
        attendeeMembershipIds: {_lina},
        key: 'evening',
      ),
      deleted,
    );
    await expectLater(
      sessions.confirmation(roomId: _room, key: 'evening'),
      deleted,
    );
    expect(sent, hasLength(2));
  });
}
