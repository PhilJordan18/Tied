import 'package:supabase_flutter/supabase_flutter.dart';

import '../corrections_repository.dart';
import '../retry.dart';
import 'rows.dart';

/// Correcting a session on Supabase (#51). Infrastructure owns the operations.
class SupabaseCorrectionsRepository implements CorrectionsRepository {
  const SupabaseCorrectionsRepository(this._client);

  final SupabaseClient _client;

  Map<String, Object?> _values(
    String sessionId,
    Set<String> episodeIds,
    Set<String> attendeeMembershipIds,
    int expectedRevision,
  ) => {
    'p_session_id': checkedUuid(sessionId),
    'p_episode_ids': [for (final id in episodeIds) checkedUuid(id)],
    'p_attendee_membership_ids': [
      for (final id in attendeeMembershipIds) checkedUuid(id),
    ],
    'p_expected_revision': expectedRevision,
  };

  @override
  Future<CorrectedSession> correct({
    required String sessionId,
    required Set<String> episodeIds,
    required Set<String> attendeeMembershipIds,
    required int expectedRevision,
    required String key,
  }) => withRetry(
    () => _refusals(() async {
      return rowOf<CorrectedSession>(
        await _client
            .rpc<List<dynamic>>(
              'correct_watch_session',
              params: {
                ..._values(
                  sessionId,
                  episodeIds,
                  attendeeMembershipIds,
                  expectedRevision,
                ),
                'p_correction_key': key,
              },
            )
            .retry(enabled: false),
        (row) => switch (row) {
          {
            'session_id': final String id,
            'revision': final int revision,
            'episode_ids': final List<dynamic> episodes,
            'attendee_names': final List<dynamic> names,
            'resume_ordinal': final int? resume,
            'already_recorded': final bool replay,
          } =>
            CorrectedSession(
              id: id,
              revision: revision,
              episodeIds: [...episodes.whereType<String>()],
              attendeeNames: [...names.whereType<String>()],
              resumeOrdinal: resume,
              alreadyRecorded: replay,
            ),
          _ => null,
        },
      );
    }),
    // Sent again with the same key, it records nothing new.
    idempotent: true,
  );

  @override
  Future<CorrectionPreview> preview({
    required String sessionId,
    required Set<String> episodeIds,
    required Set<String> attendeeMembershipIds,
    required int expectedRevision,
  }) => withRetry(
    () => _refusals(() async {
      final rows = await _client
          .rpc<List<dynamic>>(
            'preview_session_correction',
            params: _values(
              sessionId,
              episodeIds,
              attendeeMembershipIds,
              expectedRevision,
            ),
          )
          .retry(enabled: false);
      // Every row carries the same resume point.
      final resume = rowOf<({int? resume})>(
        rows.take(1).toList(),
        (row) => switch (row) {
          {'resume_ordinal': final int? resume} => (resume: resume),
          _ => null,
        },
      ).resume;
      return CorrectionPreview(
        resumeOrdinal: resume,
        gaps: rowsOf(
          // The row without a person says only that nobody's gap changes.
          [
            for (final row in rows)
              if (row case {'membership_id': final String _}) row,
          ],
          (row) => switch (row) {
            {
              'membership_id': final String id,
              'display_name': final String name,
              'entering_ordinals': final List<dynamic> entering,
              'leaving_ordinals': final List<dynamic> leaving,
            } =>
              GapChange(
                membershipId: id,
                name: name,
                entering: [...entering.whereType<int>()],
                leaving: [...leaving.whereType<int>()],
              ),
            _ => null,
          },
        ),
      );
    }),
    idempotent: true,
  );

  @override
  Future<List<SessionCorrection>> corrections(String sessionId) => withRetry(
    () async => rowsOf(
      await _client
          .rpc<List<dynamic>>(
            'list_session_corrections',
            params: {'p_session_id': checkedUuid(sessionId)},
          )
          .retry(enabled: false),
      (row) => switch (row) {
        {
          'revision': final int revision,
          'corrected_by_name': final String by,
          'corrected_at': final String at,
          'episode_ordinals_after': final List<dynamic> episodes,
          'attended_after': final bool attended,
          'other_attendee_names_after': final List<dynamic> others,
        } =>
          SessionCorrection(
            revision: revision,
            correctedBy: by,
            correctedAt: DateTime.parse(at),
            episodesAfter: [...episodes.whereType<int>()],
            attendedAfter: attended,
            othersAfter: [...others.whereType<String>()],
            episodesBefore: switch (row['episode_ordinals_before']) {
              final List<dynamic> before => [...before.whereType<int>()],
              _ => null,
            },
            attendedBefore: switch (row['attended_before']) {
              final bool was => was,
              _ => null,
            },
            othersBefore: switch (row['other_attendee_names_before']) {
              final List<dynamic> before => [...before.whereType<String>()],
              _ => null,
            },
          ),
        _ => null,
      },
    ),
    idempotent: true,
  );

  /// The refusals trying again is no help for.
  static Future<T> _refusals<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on PostgrestException catch (error) {
      final refusal = switch (error.message) {
        'session_changed' => CorrectionRefusal.changed,
        'room_archived' => CorrectionRefusal.archived,
        'cycle_closed' => CorrectionRefusal.cycleClosed,
        'invalid_attendee_admission' => CorrectionRefusal.attendeeNotAllowed,
        'correction_key_conflict' => CorrectionRefusal.keyConflict,
        'session_deleted' => CorrectionRefusal.deleted,
        _ => null,
      };
      if (refusal == null) rethrow;
      throw CorrectionRefused(refusal, cause: error);
    }
  }
}
