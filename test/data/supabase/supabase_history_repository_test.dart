import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/supabase/supabase_history_repository.dart';

import 'support.dart';

const _room = '3f0d2c1e-8f1a-4f0e-9c55-0a1b2c3d4e5f';
const _cycle = '11111111-2222-4333-8444-555555555555';
const _session = '22222222-3333-4444-8555-666666666666';
const _me = '77777777-3333-4444-8555-666666666666';
const _lina = '88888888-3333-4444-8555-666666666666';

String _id(int n) =>
    'aaaaaaaa-bbbb-4ccc-8ddd-${n.toRadixString(16).padLeft(12, '0')}';

(SupabaseHistoryRepository, List<http.Request>) _on(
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
  return (SupabaseHistoryRepository(client), sent);
}

Matcher _fails(FailureKind kind) =>
    throwsA(isA<DataFailure>().having((e) => e.kind, 'kind', kind));

Map<String, Object?> _row({Object? attended = true}) => {
  'session_id': _session,
  'work_id': _id(1),
  'cycle_id': _cycle,
  'cycle_number': 2,
  'confirmed_at': '2026-12-19T21:00:00+00:00',
  'episode_ordinals': [1, 3],
  'attended': attended,
  'other_attendee_names': ['Lina', 'Lina'],
};

Map<String, Object?> _progress(String member, List<String> missed) => {
  'membership_id': _id(900),
  'member_id': member,
  'display_name': 'Phil',
  'covered_episode_ids': <String>[],
  'outstanding_episode_ids': missed,
};

void main() {
  test('sessions: the last one received is always sent, null first', () async {
    final (history, sent) = _on((_) => [_row()]);
    final session = (await history.sessions(_room, before: null)).single;
    await history.sessions(_room, before: _session);
    expect(sent.first.url.path, '/rest/v1/rpc/list_room_sessions');
    expect(jsonDecode(sent.first.body), {
      'p_room_id': _room,
      'p_before_session_id': null,
    });
    expect(jsonDecode(sent.last.body), {
      'p_room_id': _room,
      'p_before_session_id': _session,
    });
    expect((session.id, session.workId), (_session, _id(1)));
    expect((session.cycleId, session.cycleNumber), (_cycle, 2));
    expect(session.confirmedAt, DateTime.utc(2026, 12, 19, 21));
    expect(session.episodes, [1, 3]);
    expect(session.attended, isTrue);
    expect(session.others, ['Lina', 'Lina'], reason: 'two of one name');
  });

  test('sessions: the last correction and what it replaced (#51)', () async {
    final (repo, _) = _on(
      (_) => [
        {
          ..._row(),
          'revision': 3,
          'corrected_by_name': 'Noah',
          'corrected_at': '2026-12-28T20:00:00+00:00',
          'attendee_membership_ids': [_lina],
          'can_correct': true,
          'former_attendee_names': ['Sam'],
          'previous_episode_ordinals': [1, 2, 3],
          'previous_attended': null,
          'previous_other_attendee_names': null,
        },
      ],
    );
    final [session] = await repo.sessions(_room, before: null);
    expect((session.revision, session.corrections), (3, 2));
    expect((session.correctedBy, session.canCorrect), ('Noah', true));
    expect(session.attendeeIds, [_lina]);
    expect(session.former, ['Sam']);
    expect(session.previousEpisodes, [1, 2, 3]);
    expect(session.previousAttended, isNull);
  });

  test('sessions: a server without #51 reads as never corrected', () async {
    final (repo, _) = _on((_) => [_row()]);
    final [session] = await repo.sessions(_room, before: null);
    expect((session.revision, session.canCorrect), (1, false));
    expect(session.correctedBy, isNull);
  });

  test('sessions: a row that is not what was agreed is a failure', () async {
    for (final row in [
      _row(attended: null),
      {..._row(), 'episode_ordinals': null},
      {
        ..._row(),
        'episode_ordinals': [1, null],
      },
      {
        ..._row(),
        'other_attendee_names': [3],
      },
      {..._row(), 'confirmed_at': 'yesterday'},
    ]) {
      final (history, _) = _on((_) => [row]);
      await expectLater(
        history.sessions(_room, before: null),
        _fails(FailureKind.unexpected),
      );
    }
  });

  test('sessions: a room closed to the person is not found', () async {
    final (history, sent) = _on(
      (_) => {'code': '42501', 'message': 'room_unavailable'},
      status: 403,
    );
    await expectLater(
      history.sessions(_room, before: null),
      _fails(FailureKind.notFound),
    );
    await expectLater(
      history.sessions('not-an-id', before: null),
      _fails(FailureKind.notFound),
    );
    expect(sent, hasLength(1), reason: 'a wrong address sends nothing');
  });

  test('resume: the next episode of a viewing, or null', () async {
    for (final next in [10, null]) {
      final (history, sent) = _on((_) => next);
      expect(await history.resume(_cycle), next);
      expect(sent.single.url.path, '/rest/v1/rpc/get_cycle_resume');
      expect(jsonDecode(sent.single.body), {'p_cycle_id': _cycle});
    }
  });

  test('to catch up: only the row of the person asked for is used', () async {
    final (history, sent) = _on(
      (request) => request.url.path.endsWith('get_cycle_progress')
          ? [
              _progress(_lina, [_id(2)]),
              _progress(_me, [_id(7), _id(6)]),
            ]
          : [
              {'ordinal': 7},
              {'ordinal': 6},
            ],
    );
    expect(await history.toCatchUp(_cycle, memberId: _me), [6, 7]);
    final ids = sent.last.url.queryParameters['id']!;
    expect(ids, allOf(contains(_id(6)), contains(_id(7))));
    expect(ids, isNot(contains(_id(2))), reason: 'what Lina missed is hers');
  });

  test('to catch up: nothing missed asks for no episode', () async {
    final (history, sent) = _on((_) => [_progress(_me, [])]);
    expect(await history.toCatchUp(_cycle, memberId: _me), isEmpty);
    expect(sent, hasLength(1));
  });

  test('to catch up: more than one page of the address, and never a cut '
      'answer', () async {
    final missed = [for (var n = 1; n <= 101; n++) _id(n)];
    Object? answer(http.Request request, {int lost = 0}) {
      if (request.url.path.endsWith('get_cycle_progress')) {
        return [_progress(_me, missed)];
      }
      final ids = request.url.queryParameters['id']!;
      return [
        for (var n = 1 + lost; n <= 101; n++)
          if (ids.contains(_id(n))) {'ordinal': n},
      ];
    }

    final (whole, sent) = _on(answer);
    expect(await whole.toCatchUp(_cycle, memberId: _me), hasLength(101));
    expect(sent, hasLength(3));
    final (cut, _) = _on((request) => answer(request, lost: 1));
    await expectLater(
      cut.toCatchUp(_cycle, memberId: _me),
      _fails(FailureKind.unexpected),
    );
    final (absent, _) = _on((_) => [_progress(_lina, [])]);
    await expectLater(
      absent.toCatchUp(_cycle, memberId: _me),
      _fails(FailureKind.unexpected),
    );
  });

  test('works: names, film, and airing where unknown counts as over', () async {
    final (history, sent) = _on(
      (_) => [
        for (final (n, kind, airing) in [
          (1, 'film', null),
          (2, 'series', true),
          (3, 'series', false),
        ])
          {
            'id': _id(n),
            'kind': kind,
            'title': 'Name $n',
            'title_fr': 'Nom $n',
            'original_title': null,
            'airing': airing,
          },
      ],
    );
    final works = await history.works({_id(1), _id(2), _id(3)});
    expect([for (final work in works.values) work.film], [true, false, false]);
    expect(
      [for (final work in works.values) work.airing],
      [false, true, false],
    );
    expect(works[_id(1)]!.titles.shown('fr'), 'Nom 1');
    expect(sent.single.url.path, '/rest/v1/works');
  });
}
