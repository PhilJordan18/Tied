import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/playlist_repository.dart';
import 'package:tied/data/supabase/supabase_resumes_repository.dart';

import 'support.dart';

const _room = '3f0d2c1e-8f1a-4f0e-9c55-0a1b2c3d4e5f';
const _work = '7a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d';
const _next = '8a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d';
const _entry = '11111111-2222-4333-8444-555555555555';

(SupabaseResumesRepository, List<http.Request>) _on(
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
  return (SupabaseResumesRepository(client), sent);
}

http.Response _ok(Object? body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, Object?> _row([Map<String, Object?> changes = const {}]) => {
  'room_id': _room,
  'room_name': 'Les Corbeaux',
  'member_count': 3,
  'work_id': _work,
  'cycle_id': null,
  'state': 'watching',
  'resume_ordinal': 10,
  'missed_ordinals': [6, 7, 8, 9],
  'next_entry_id': null,
  'next_work_id': null,
  'last_activity_at': '2026-12-25T20:00:00Z',
  ...changes,
};

const _solo = <String, Object?>{
  'room_id': null,
  'room_name': null,
  'member_count': null,
  'missed_ordinals': <int>[],
};

void main() {
  test('why to come back, one reason at most (#23)', () async {
    const at = '2026-12-01T20:00:00Z';
    final (resumes, _) = _on(
      () => _ok([
        _row({
          'signal': 'new_episodes',
          'new_episode_count': 2,
          'title_activity_at': at,
        }),
        _row({
          'signal': 'inactive',
          'new_episode_count': null,
          'title_activity_at': at,
        }),
        _row({
          'signal': null,
          'new_episode_count': null,
          'title_activity_at': at,
        }),
      ]),
    );
    final cards = await resumes.resumes();
    expect(
      [for (final card in cards) (card.newEpisodes, card.quietSince)],
      [(2, null), (null, DateTime.utc(2026, 12, 1, 20)), (null, null)],
    );
  });

  test(
    'a reason that cannot be read is not said, and the card stays',
    () async {
      final strange = [
        // The columns are not there: a server without #23.
        <String, Object?>{},
        {'signal': 'later', 'new_episode_count': 2},
        {'signal': 'new_episodes', 'new_episode_count': null},
        {'signal': 'new_episodes', 'new_episode_count': 0},
        {'signal': 'inactive', 'title_activity_at': null},
        {'signal': 'inactive', 'title_activity_at': 'yesterday'},
        {'one more column': 1},
      ];
      final (resumes, _) = _on(
        () => _ok([for (final row in strange) _row(row)]),
      );
      final cards = await resumes.resumes();
      expect(cards, hasLength(strange.length));
      for (final card in cards) {
        expect((card.newEpisodes, card.quietSince), (null, null));
        expect((card.room?.id, card.workId, card.resume), (_room, _work, 10));
        expect(card.missed, [6, 7, 8, 9]);
      }
    },
  );

  test('one call; the cards in the order of the server', () async {
    final (resumes, sent) = _on(
      () => _ok([
        _row(),
        _row({
          ..._solo,
          'resume_ordinal': 4,
          // Later than the first: the app does not sort again.
          'last_activity_at': '2026-12-26T20:00:00Z',
        }),
      ]),
    );
    final [room, alone] = await resumes.resumes();
    expect(sent.single.url.path, '/rest/v1/rpc/list_resumes');
    expect(room.room, (id: _room, name: 'Les Corbeaux', memberCount: 3));
    expect(room.workId, _work);
    expect(room.state, TitleState.toWatch);
    expect(room.resume, 10);
    expect(room.missed, [6, 7, 8, 9]);
    expect(room.next, isNull);
    expect(alone.room, isNull);
    expect(alone.resume, 4);
  });

  test('a room without a title, one to start, and an unknown state', () async {
    final (resumes, _) = _on(
      () => _ok([
        _row({
          'work_id': null,
          'state': null,
          'resume_ordinal': null,
          'missed_ordinals': <int>[],
        }),
        _row({
          'state': 'finished',
          'resume_ordinal': null,
          'next_entry_id': _entry,
          'next_work_id': _next,
        }),
        _row({'state': 'paused'}),
      ]),
    );
    final [empty, over, strange] = await resumes.resumes();
    expect(empty.workId, isNull);
    expect(empty.state, isNull);
    expect(over.state, TitleState.finished);
    expect(over.next, (entryId: _entry, workId: _next));
    expect(strange.state, TitleState.unknown);
  });

  test('no card, and an answer that is not what was agreed', () async {
    final (none, _) = _on(() => _ok(<Object?>[]));
    expect(await none.resumes(), isEmpty);
    for (final wrong in [
      {'missed_ordinals': null},
      {'member_count': null},
      // Alone, there is always a title.
      {..._solo, 'work_id': null, 'state': null},
    ]) {
      final (strange, _) = _on(() => _ok([_row(wrong)]));
      await expectLater(
        strange.resumes(),
        throwsA(
          isA<DataFailure>().having(
            (e) => e.kind,
            'kind',
            FailureKind.unexpected,
          ),
        ),
        reason: '$wrong',
      );
    }
  });

  test('whether something was ever watched: one row is enough', () async {
    for (final (rows, ever) in [
      (<Object?>[], false),
      (
        [
          {'id': _entry},
        ],
        true,
      ),
    ]) {
      final (resumes, sent) = _on(() => _ok(rows));
      expect(await resumes.everWatched(), ever);
      final url = sent.single.url;
      expect(url.path, endsWith('/viewings'));
      expect(url.queryParameters, {'select': 'id', 'limit': '1'});
    }
  });
}
