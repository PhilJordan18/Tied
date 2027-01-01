import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/sessions_repository.dart';
import 'package:tied/data/supabase/supabase_sessions_repository.dart';
import 'package:tied/data/supabase/supabase_work_repository.dart';

import 'support.dart';

const _room = '3f0d2c1e-8f1a-4f0e-9c55-0a1b2c3d4e5f';
const _work = '7a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d';
const _cycle = '11111111-2222-4333-8444-555555555555';
const _session = '22222222-3333-4444-8555-666666666666';

/// A made-up uuid for [n].
String _id(String prefix, int n) =>
    '$prefix${n.toRadixString(16).padLeft(12, '0')}';
String _episode(int n) => _id('aaaaaaaa-bbbb-4ccc-8ddd-', n);
String _membership(int n) => _id('cccccccc-dddd-4eee-8fff-', n);

/// A client whose server answers with [answer], and what it was sent.
(SupabaseClient, List<http.Request>) _on(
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
  addTearDown(client.dispose);
  return (client, sent);
}

/// [rows] from offset [from], with the exact count PostgREST adds when asked.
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

/// The page a range header asks for, out of [all].
http.Response _page(http.Request request, List<Object?> all, {int? cap}) {
  final range = request.headers['Range'] ?? request.headers['range'];
  final offset = int.tryParse(request.url.queryParameters['offset'] ?? '');
  final limit = int.tryParse(request.url.queryParameters['limit'] ?? '');
  var (from, to) = (0, all.length - 1);
  if (range != null) {
    final [a, b] = range.split('-');
    (from, to) = (int.parse(a), int.parse(b));
  } else if (offset != null && limit != null) {
    (from, to) = (offset, offset + limit - 1);
  }
  if (cap != null) to = min(to, from + cap - 1);
  final slice = all.sublist(
    from.clamp(0, all.length),
    (to + 1).clamp(0, all.length),
  );
  return _rows(slice, from: from, total: all.length);
}

Matcher _refused(SessionRefusal refusal) => throwsA(
  isA<SessionRefused>().having((error) => error.refusal, 'refusal', refusal),
);

final _saved = {
  'session_id': _session,
  'cycle_id': _cycle,
  'confirmed_at': '2026-12-25T21:00:00Z',
  'episode_ids': [_episode(6), _episode(7)],
  'attendee_names': ['Lina', 'Noah'],
  'resume_ordinal': 8,
  'already_recorded': false,
};

Future<ConfirmedSession> _confirm(
  SupabaseSessionsRepository sessions, {
  String? cycle,
}) => sessions.confirmSession(
  roomId: _room,
  workId: _work,
  cycleId: cycle,
  resumeOrdinal: 6,
  episodeIds: {_episode(6), _episode(7)},
  attendeeMembershipIds: {_membership(1), _membership(2)},
  key: 'key-1',
);

void main() {
  test('confirm: sends what the screen showed, the key, and reads the row of '
      'the server', () async {
    final (client, sent) = _on((_) => _rows([_saved]));
    final saved = await _confirm(SupabaseSessionsRepository(client));
    expect(sent.single.url.path, '/rest/v1/rpc/confirm_watch_session');
    expect(jsonDecode(sent.single.body), {
      'p_room_id': _room,
      'p_work_id': _work,
      'p_cycle_id': null,
      'p_confirmation_key': 'key-1',
      'p_episode_ids': [_episode(6), _episode(7)],
      'p_attendee_membership_ids': [_membership(1), _membership(2)],
      'p_resume_ordinal': 6,
    });
    expect(saved.id, _session);
    expect(saved.resumeOrdinal, 8);
    expect(saved.attendeeNames, ['Lina', 'Noah']);
    expect(saved.alreadyRecorded, isFalse);
  });

  test('confirm: lost twice, then answered, it sends the same key each '
      'time', () async {
    var calls = 0;
    final (client, sent) = _on(
      (_) => ++calls < 3
          ? http.Response('', 503)
          : _rows([
              {..._saved, 'already_recorded': true},
            ]),
    );
    final saved = await _confirm(SupabaseSessionsRepository(client));
    expect(sent, hasLength(3));
    expect(
      {for (final r in sent) jsonDecode(r.body)['p_confirmation_key']},
      {'key-1'},
    );
    expect(saved.alreadyRecorded, isTrue);
  });

  for (final (code, message, refusal) in [
    ('23514', 'room_progress_changed', SessionRefusal.progressChanged),
    ('23514', 'room_archived', SessionRefusal.archived),
    ('23514', 'cycle_closed', SessionRefusal.cycleClosed),
    ('23514', 'invalid_attendee_admission', SessionRefusal.attendeeLeft),
  ]) {
    test('confirm: $message is said once, typed', () async {
      final (client, sent) = _on(
        (_) => json(400, {'code': code, 'message': message}),
      );
      await expectLater(
        _confirm(SupabaseSessionsRepository(client)),
        _refused(refusal),
      );
      expect(sent, hasLength(1));
    });
  }

  test('confirm: a key already recorded gives the saved session', () async {
    final (client, _) = _on(
      (_) => json(409, {
        'code': '23505',
        'message': 'confirmation_key_conflict',
        'details': _session,
      }),
    );
    await expectLater(
      _confirm(SupabaseSessionsRepository(client)),
      throwsA(
        isA<SessionRefused>()
            .having((e) => e.refusal, 'refusal', SessionRefusal.alreadySaved)
            .having((e) => e.savedSessionId, 'saved', _session),
      ),
    );
  });

  test(
    'confirm: a removed caller reads as a room that is not theirs',
    () async {
      final (client, _) = _on(
        (_) => json(403, {'code': '42501', 'message': 'room_unavailable'}),
      );
      await expectLater(
        _confirm(SupabaseSessionsRepository(client)),
        throwsA(
          isA<DataFailure>().having(
            (f) => f.kind,
            'kind',
            FailureKind.notFound,
          ),
        ),
      );
    },
  );

  test('last attendees: the admissions of the latest session', () async {
    final (client, sent) = _on(
      (_) => _rows([
        {'membership_id': _membership(1)},
        {'membership_id': _membership(2)},
      ]),
    );
    expect(await SupabaseSessionsRepository(client).lastAttendees(_room), {
      _membership(1),
      _membership(2),
    });
    expect(sent.single.url.path, '/rest/v1/rpc/get_last_attendees');
  });

  test('cycle progress: what each person covered, and every episode of every '
      'session, read page by page past 1,000 rows (QA condition 2)', () async {
    final sessions = [
      for (var i = 0; i < 3; i++) {'id': _id('dddddddd-eeee-4fff-8aaa-', i)},
    ];
    final episodes = [
      for (var i = 1; i <= 1500; i++) {'episode_id': _episode(i)},
    ];
    final (client, sent) = _on(
      (request) => switch (request.url.pathSegments.last) {
        'get_cycle_progress' => _rows([
          {
            'membership_id': _membership(1),
            'covered_episode_ids': [_episode(1), _episode(2)],
          },
        ]),
        'watch_sessions' => _page(request, sessions),
        'watch_session_episodes' => _page(request, episodes),
        _ => _rows([]),
      },
    );
    final progress = await SupabaseSessionsRepository(client)
        .cycleProgress(_cycle);
    expect(progress.roomSeen, hasLength(1500));
    expect(progress.coveredBy[_membership(1)], {_episode(1), _episode(2)});
    expect(
      sent.where((r) => r.url.pathSegments.last == 'watch_session_episodes'),
      hasLength(2),
    );
  });

  test(
    'cycle progress: a cut answer fails rather than look complete',
    () async {
      final (client, _) = _on(
        (request) => switch (request.url.pathSegments.last) {
          'watch_sessions' => _rows([
            {'id': _session},
          ]),
          // A server that sends 2 rows a page, while 5 exist.
          'watch_session_episodes' => _page(request, [
            for (var i = 1; i <= 5; i++) {'episode_id': _episode(i)},
          ], cap: 2),
          _ => _rows([]),
        },
      );
      await expectLater(
        SupabaseSessionsRepository(client).cycleProgress(_cycle),
        throwsA(
          isA<DataFailure>().having(
            (f) => f.kind,
            'kind',
            FailureKind.unexpected,
          ),
        ),
      );
    },
  );

  test('cycle progress: more than 100 sessions, the second group of 100 '
      'is read too', () async {
    final sessions = [
      for (var i = 0; i < 150; i++) {'id': _id('dddddddd-eeee-4fff-8aaa-', i)},
    ];
    final asked = <String>[];
    final (client, _) = _on((request) {
      switch (request.url.pathSegments.last) {
        case 'watch_sessions':
          return _page(request, sessions);
        case 'watch_session_episodes':
          final filter = request.url.queryParameters['session_id']!;
          asked.add(filter);
          // Each group answers the episode of its own last session.
          final last = filter
              .substring(4, filter.length - 1)
              .split(',')
              .last
              .replaceAll('"', '');
          return _rows([
            {'episode_id': last},
          ]);
        default:
          return _rows([]);
      }
    });
    final progress = await SupabaseSessionsRepository(client)
        .cycleProgress(_cycle);
    expect(asked, hasLength(2));
    expect(asked.last.split(','), hasLength(50));
    expect(asked.last, contains(_id('dddddddd-eeee-4fff-8aaa-', 149)));
    expect(progress.roomSeen, {
      _id('dddddddd-eeee-4fff-8aaa-', 99),
      _id('dddddddd-eeee-4fff-8aaa-', 149),
    });
  });

  test('cycle progress: no cycle yet reads nothing', () async {
    final (client, sent) = _on((_) => _rows([]));
    final progress = await SupabaseSessionsRepository(client)
        .cycleProgress(null);
    expect(progress.roomSeen, isEmpty);
    expect(sent, isEmpty);
  });

  test('episodes of a work: every numbered episode in order, page by page '
      'past 1,000 rows, specials left out by the request', () async {
    final all = [
      for (var i = 1; i <= 2650; i++)
        {
          'id': _episode(i),
          'ordinal': i,
          'season_number': 1,
          'episode_number': i,
        },
    ];
    final (client, sent) = _on((request) => _page(request, all));
    final episodes = await SupabaseWorkRepository(client).episodes(_work);
    expect(episodes, hasLength(2650));
    expect(episodes.last.ordinal, 2650);
    expect(sent, hasLength(3));
    final query = sent.first.url.queryParameters;
    expect(query['select'], 'id,ordinal,season_number,episode_number');
    expect(query['ordinal'], 'not.is.null');
    expect(query['work_id'], 'eq.$_work');
  });

  test('episodes of a work: a cut answer fails', () async {
    final (client, _) = _on(
      (request) => _page(request, [
        for (var i = 1; i <= 3; i++)
          {
            'id': _episode(i),
            'ordinal': i,
            'season_number': 1,
            'episode_number': i,
          },
      ], cap: 1),
    );
    await expectLater(
      SupabaseWorkRepository(client).episodes(_work),
      throwsA(
        isA<DataFailure>().having(
          (f) => f.kind,
          'kind',
          FailureKind.unexpected,
        ),
      ),
    );
  });

  group('catch-ups (#24)', () {
    const other = '44444444-5555-4666-8777-888888888888';
    const otherCycle = '55555555-6666-4777-8888-999999999999';
    Map<String, Object?> gap(String room, String cycle, List<int> numbers) => {
      'room_id': room,
      'work_id': _work,
      'cycle_id': cycle,
      'episode_ids': [for (final n in numbers) _episode(n)],
      'episode_ordinals': numbers,
    };

    test('one entry per room, each with its own viewing: the same title in '
        'two rooms stays apart', () async {
      final (client, sent) = _on(
        (_) => _rows([
          gap(_room, _cycle, [8, 9]),
          gap(other, otherCycle, [3, 5]),
        ]),
      );
      final all = await SupabaseSessionsRepository(client).catchUps('me');
      expect(sent.single.url.path, '/rest/v1/rpc/list_catch_ups');
      // A set in a record is compared by identity: the fields apart.
      expect(all.map((c) => (c.roomId, c.cycleId)), [
        (_room, _cycle),
        (other, otherCycle),
      ]);
      expect(all.map((c) => c.episodes), [
        {8, 9},
        {3, 5},
      ]);
      expect(all.last.ranges, [(first: 3, last: 3), (first: 5, last: 5)]);
      expect(all.first.episodeIds, {8: _episode(8), 9: _episode(9)});
      expect(all.first.titleId, _work);
    });

    test(
      'a title dropped says so; a server from before #26 does not',
      () async {
        final (client, _) = _on(
          (_) => _rows([
            {
              ...gap(_room, _cycle, [8]),
              'dropped': true,
            },
            {
              ...gap(other, otherCycle, [3]),
              'dropped': false,
            },
            gap(other, _cycle, [4]),
          ]),
        );
        final all = await SupabaseSessionsRepository(client).catchUps('me');
        expect(all.map((c) => c.dropped), [true, false, false]);
      },
    );

    test('a read lost twice is asked again, then answered', () async {
      var calls = 0;
      final (client, sent) = _on(
        (_) => ++calls < 3
            ? http.Response('', 503)
            : _rows([
                gap(_room, _cycle, [8]),
              ]),
      );
      final all = await SupabaseSessionsRepository(client).catchUps('me');
      expect(sent, hasLength(3));
      expect(all.single.cycleId, _cycle);
    });

    test('a row not as agreed, or a list that may be cut, fails', () async {
      for (final rows in [
        [
          {
            ...gap(_room, _cycle, [8, 9]),
            'episode_ordinals': [8],
          },
        ],
        [
          {
            ...gap(_room, _cycle, [8]),
            'cycle_id': null,
          },
        ],
        [gap(_room, _cycle, [])],
        List.filled(1000, gap(_room, _cycle, [1])),
      ]) {
        final (client, _) = _on((_) => _rows(rows));
        await expectLater(
          SupabaseSessionsRepository(client).catchUps('me'),
          throwsA(
            isA<DataFailure>().having(
              (e) => e.kind,
              'kind',
              FailureKind.unexpected,
            ),
          ),
        );
      }
    });
  });
}
