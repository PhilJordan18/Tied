import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tied/data/corrections_repository.dart';
import 'package:tied/data/data_errors.dart';
import 'package:tied/data/supabase/supabase_corrections_repository.dart';

import 'support.dart';

const _session = '22222222-3333-4444-8555-666666666666';
const _ep = 'aaaaaaaa-bbbb-4ccc-8ddd-000000000001';
const _lina = '88888888-3333-4444-8555-666666666666';

(SupabaseCorrectionsRepository, List<http.Request>) _on(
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
  return (SupabaseCorrectionsRepository(client), sent);
}

Map<String, Object?> _body(http.Request request) =>
    jsonDecode(request.body) as Map<String, Object?>;

/// Corrections on Supabase (#51).
void main() {
  test('correct: the values, the revision and the key are sent', () async {
    final (repo, sent) = _on(
      (_) => [
        {
          'session_id': _session,
          'revision': 3,
          'episode_ids': [_ep],
          'attendee_names': ['Lina'],
          'resume_ordinal': 9,
          'already_recorded': false,
        },
      ],
    );
    final done = await repo.correct(
      sessionId: _session,
      episodeIds: {_ep},
      attendeeMembershipIds: {_lina},
      expectedRevision: 2,
      key: 'k1',
    );
    expect(sent.single.url.path, '/rest/v1/rpc/correct_watch_session');
    expect(_body(sent.single), {
      'p_session_id': _session,
      'p_episode_ids': [_ep],
      'p_attendee_membership_ids': [_lina],
      'p_expected_revision': 2,
      'p_correction_key': 'k1',
    });
    expect(
      (done.revision, done.resumeOrdinal, done.alreadyRecorded),
      (3, 9, false),
    );
  });

  test('correct: sent again after a cut, with the same key', () async {
    var calls = 0;
    final sent = <http.Request>[];
    final client = SupabaseClient(
      origin,
      'sb_publishable_test',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        sent.add(request);
        if (calls++ == 0) throw http.ClientException('cut', request.url);
        return http.Response.bytes(
          utf8.encode(
            jsonEncode([
              {
                'session_id': _session,
                'revision': 2,
                'episode_ids': [_ep],
                'attendee_names': ['Lina'],
                'resume_ordinal': 2,
                'already_recorded': true,
              },
            ]),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
          request: request,
        );
      }),
    );
    addTearDown(client.dispose);
    final done = await SupabaseCorrectionsRepository(client).correct(
      sessionId: _session,
      episodeIds: {_ep},
      attendeeMembershipIds: {_lina},
      expectedRevision: 1,
      key: 'k-cut',
    );
    expect(sent, hasLength(2));
    expect(
      sent.map((r) => _body(r)['p_correction_key']),
      everyElement('k-cut'),
    );
    expect(done.alreadyRecorded, isTrue);
  });

  // The SQLSTATEs the migration raises.
  for (final (state, code, refusal) in [
    ('23514', 'session_changed', CorrectionRefusal.changed),
    ('23514', 'room_archived', CorrectionRefusal.archived),
    ('23514', 'session_deleted', CorrectionRefusal.deleted),
    ('23514', 'cycle_closed', CorrectionRefusal.cycleClosed),
    (
      '23514',
      'invalid_attendee_admission',
      CorrectionRefusal.attendeeNotAllowed,
    ),
    ('23505', 'correction_key_conflict', CorrectionRefusal.keyConflict),
  ]) {
    test('correct: $code is told once, never retried', () async {
      final (repo, sent) = _on(
        (_) => {'code': state, 'message': code},
        status: 400,
      );
      await expectLater(
        repo.correct(
          sessionId: _session,
          episodeIds: {_ep},
          attendeeMembershipIds: {_lina},
          expectedRevision: 1,
          key: 'k',
        ),
        throwsA(
          isA<CorrectionRefused>().having((e) => e.refusal, 'refusal', refusal),
        ),
      );
      expect(sent, hasLength(1));
    });
  }

  test(
    'correct: a list the server refuses is a refusal, never retried',
    () async {
      final (repo, sent) = _on(
        (_) => {'code': '23514', 'message': 'episodes_required'},
        status: 400,
      );
      await expectLater(
        repo.correct(
          sessionId: _session,
          episodeIds: const {},
          attendeeMembershipIds: {_lina},
          expectedRevision: 1,
          key: 'k',
        ),
        throwsA(
          isA<DataFailure>().having((e) => e.kind, 'kind', FailureKind.refused),
        ),
      );
      expect(sent, hasLength(1));
    },
  );

  test('correct: someone who may not correct is not found', () async {
    final (repo, _) = _on(
      (_) => {'code': '42501', 'message': 'room_unavailable'},
      status: 403,
    );
    await expectLater(
      repo.correct(
        sessionId: _session,
        episodeIds: {_ep},
        attendeeMembershipIds: const {},
        expectedRevision: 1,
        key: 'k',
      ),
      throwsA(
        isA<DataFailure>().having((e) => e.kind, 'kind', FailureKind.notFound),
      ),
    );
  });

  test(
    'preview: the resume point, and only people whose gap changes',
    () async {
      final (repo, sent) = _on(
        (_) => [
          {
            'resume_ordinal': 9,
            'membership_id': _lina,
            'display_name': 'Lina',
            'entering_ordinals': [9],
            'leaving_ordinals': <int>[],
          },
        ],
      );
      final preview = await repo.preview(
        sessionId: _session,
        episodeIds: {_ep},
        attendeeMembershipIds: {_lina},
        expectedRevision: 1,
      );
      expect(sent.single.method, 'POST');
      expect(sent.single.url.path, '/rest/v1/rpc/preview_session_correction');
      expect(preview.resumeOrdinal, 9);
      expect(preview.gaps.single.name, 'Lina');
      expect(preview.gaps.single.entering, [9]);
    },
  );

  test(
    'preview: one row without a person means nobody\'s gap changes',
    () async {
      final (repo, _) = _on(
        (_) => [
          {
            'resume_ordinal': null,
            'membership_id': null,
            'display_name': null,
            'entering_ordinals': null,
            'leaving_ordinals': null,
          },
        ],
      );
      final preview = await repo.preview(
        sessionId: _session,
        episodeIds: {_ep},
        attendeeMembershipIds: {_lina},
        expectedRevision: 1,
      );
      expect(preview.resumeOrdinal, isNull);
      expect(preview.gaps, isEmpty);
    },
  );

  test('corrections: after always, before only where it changed', () async {
    final (repo, _) = _on(
      (_) => [
        {
          'revision': 3,
          'corrected_by_name': 'Noah',
          'corrected_at': '2026-12-28T20:00:00+00:00',
          'episode_ordinals_before': null,
          'episode_ordinals_after': [6, 7, 8],
          'attended_before': true,
          'other_attendee_names_before': ['Lina'],
          'attended_after': true,
          'other_attendee_names_after': <String>[],
        },
        {
          'revision': 2,
          'corrected_by_name': 'Lina',
          'corrected_at': '2026-12-27T20:00:00+00:00',
          'episode_ordinals_before': [6, 7, 8, 9],
          'episode_ordinals_after': [6, 7, 8],
          'attended_before': null,
          'other_attendee_names_before': null,
          'attended_after': true,
          'other_attendee_names_after': ['Lina'],
        },
      ],
    );
    final [last, first] = await repo.corrections(_session);
    expect(
      (last.correctedBy, last.episodesBefore, last.peopleChanged),
      ('Noah', null, true),
    );
    expect(last.othersBefore, ['Lina']);
    expect(first.episodesBefore, [6, 7, 8, 9]);
    expect(first.peopleChanged, isFalse);
  });

  test('corrections: a row that is not what was agreed is a failure', () async {
    final (repo, _) = _on(
      (_) => [
        {'revision': 2, 'corrected_by_name': 'Lina'},
      ],
    );
    await expectLater(
      repo.corrections(_session),
      throwsA(
        isA<DataFailure>().having(
          (e) => e.kind,
          'kind',
          FailureKind.unexpected,
        ),
      ),
    );
  });
}
