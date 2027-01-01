-- #51: a confirmed session is corrected.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(73);

-- Room A: Lina created it, with Noah, Phil and Max. Zoe is in no room. Omar created room B.
-- Ann signed in anonymously, and is a member of room A on purpose.
INSERT INTO auth.users (id, email, raw_user_meta_data)
SELECT ('00000000-0000-4000-8000-0000000000' || who)::uuid, CASE WHEN who <> '87' THEN who || '-correct@example.test' END, jsonb_build_object('display_name', name)
FROM (VALUES ('81', 'Lina'), ('82', 'Noah'), ('83', 'Phil'), ('84', 'Max'), ('85', 'Zoe'), ('86', 'Omar'), ('87', 'Ann')) p(who, name);

-- Runs one statement as a person, or without a session when the ID is NULL.
-- Returns the rows, or the whole error as the API would give it.
CREATE FUNCTION pg_temp.run_as(p_person uuid, p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_rows jsonb;
  v_code text; v_message text; v_detail text; v_hint text;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN p_person IS NULL THEN '' ELSE
    jsonb_build_object('sub', p_person, 'role', 'authenticated', 'is_anonymous', p_person = '00000000-0000-4000-8000-000000000087')::text END, true);
  PERFORM set_config('request.jwt.claim.sub', COALESCE(p_person::text, ''), true);
  PERFORM set_config('role', CASE WHEN p_person IS NULL THEN 'anon' ELSE 'authenticated' END, true);
  IF p_sql ~* '^\s*(select|table)\y' THEN
    EXECUTE 'SELECT COALESCE(jsonb_agg(to_jsonb(q)), ''[]'') FROM (' || p_sql || ') q' INTO v_rows;
  ELSE
    EXECUTE p_sql;
    v_rows := '"done"';
  END IF;
  PERFORM set_config('role', 'none', true);
  RETURN v_rows;
EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_code = RETURNED_SQLSTATE, v_message = MESSAGE_TEXT,
    v_detail = PG_EXCEPTION_DETAIL, v_hint = PG_EXCEPTION_HINT;
  RETURN jsonb_build_object('code', v_code, 'message', v_message, 'detail', v_detail, 'hint', v_hint);
END;
$$;
-- One person's call, by the last two digits of their ID.
CREATE FUNCTION pg_temp.as_(p_who text, p_sql text, VARIADIC p_args text[] DEFAULT '{}') RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.run_as(('00000000-0000-4000-8000-0000000000' || p_who)::uuid, format(p_sql, VARIADIC p_args))
$$;
CREATE FUNCTION pg_temp.err(p_code text, p_message text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('code', p_code, 'message', p_message, 'detail', '', 'hint', '')
$$;

INSERT INTO public.rooms (id, name, creator_id) VALUES
  ('40000000-0000-4000-8000-000000000081', 'Room A', '00000000-0000-4000-8000-000000000081'),
  ('40000000-0000-4000-8000-000000000082', 'Room B', '00000000-0000-4000-8000-000000000086');
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at)
SELECT ('50000000-0000-4000-8000-0000000000' || m.who)::uuid, ('40000000-0000-4000-8000-0000000000' || m.room)::uuid,
  ('00000000-0000-4000-8000-0000000000' || m.who)::uuid, m.role, m.name, '2026-01-01T18:00:00Z'
FROM (VALUES
  ('81', '81', 'creator', 'Lina'), ('82', '81', 'member', 'Noah'), ('83', '81', 'member', 'Phil'),
  ('84', '81', 'member', 'Max'), ('87', '81', 'member', 'Ann'), ('86', '82', 'creator', 'Omar')
) m(who, room, role, name);

INSERT INTO public.works (id, kind, title) VALUES
  ('10000000-0000-4000-8000-000000000081', 'series', 'Series'),
  ('10000000-0000-4000-8000-000000000082', 'film', 'Film');
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
SELECT ('20000000-0000-4000-8000-0000000081' || lpad(n::text, 2, '0'))::uuid, '10000000-0000-4000-8000-000000000081', 'regular', 1, n, n
FROM generate_series(1, 12) n;
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal) VALUES
  ('20000000-0000-4000-8000-000000008199', '10000000-0000-4000-8000-000000000081', 'special', 0, 1, NULL),
  ('20000000-0000-4000-8000-000000008201', '10000000-0000-4000-8000-000000000082', 'film', NULL, NULL, 1);

CREATE FUNCTION pg_temp.eps(p_work text, p_episodes text) RETURNS text LANGUAGE sql AS $$
  SELECT ARRAY(SELECT '20000000-0000-4000-8000-00000000' || p_work || lpad(e, 2, '0') FROM unnest(string_to_array(p_episodes, ' ')) e)::text
$$;
CREATE FUNCTION pg_temp.people(p_people text) RETURNS text LANGUAGE sql AS $$
  SELECT ARRAY(SELECT '50000000-0000-4000-8000-0000000000' || m FROM unnest(string_to_array(p_people, ' ')) m)::text
$$;
CREATE FUNCTION pg_temp.confirm(p_who text, p_work text, p_cycle text, p_key text, p_episodes text, p_people text, p_resume text)
RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, 'SELECT * FROM public.confirm_watch_session(%L, %L, %L, %L, %L, %L, %L)',
    '40000000-0000-4000-8000-000000000081', '10000000-0000-4000-8000-0000000000' || p_work, p_cycle, p_key,
    pg_temp.eps(p_work, p_episodes), pg_temp.people(p_people), p_resume)
$$;
CREATE FUNCTION pg_temp.numbers(p_ids uuid[]) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg(ordinal::text, ' ' ORDER BY ordinal), '-') FROM public.episodes WHERE id = ANY (p_ids)
$$;
-- revision: episodes, names, where the room resumes, again when it is a replay. Or the refusal.
CREATE FUNCTION pg_temp.correct(p_who text, p_session text, p_episodes text, p_people text, p_revision text, p_key text)
RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN format('%s: %s, %s, %s%s', r -> 0 ->> 'revision',
    pg_temp.numbers(ARRAY(SELECT e::uuid FROM jsonb_array_elements_text(r -> 0 -> 'episode_ids') e)),
    (SELECT string_agg(n, ' ' ORDER BY i) FROM jsonb_array_elements_text(r -> 0 -> 'attendee_names') WITH ORDINALITY l(n, i)),
    COALESCE(r -> 0 ->> 'resume_ordinal', 'end'),
    CASE WHEN (r -> 0 ->> 'already_recorded')::boolean THEN ' again' ELSE '' END) ELSE r ->> 'message' END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.correct_watch_session(%L, %L, %L, %L, %L)',
    p_session, pg_temp.eps('81', p_episodes), pg_temp.people(p_people), p_revision, p_key) r
$$;
-- where the room resumes, then for each person: + what enters their gap, - what leaves it.
CREATE FUNCTION pg_temp.preview(p_who text, p_session text, p_episodes text, p_people text, p_revision text)
RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN COALESCE(r -> 0 ->> 'resume_ordinal', 'end') || COALESCE((
    SELECT string_agg(format(' | %s +%s -%s', x ->> 'display_name', translate(x ->> 'entering_ordinals', '[] ', '{}'), translate(x ->> 'leaving_ordinals', '[] ', '{}')), '' ORDER BY x ->> 'display_name')
    FROM jsonb_array_elements(r) x WHERE x ->> 'membership_id' IS NOT NULL), '') ELSE r ->> 'message' END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.preview_session_correction(%L, %L, %L, %L)',
    p_session, pg_temp.eps('81', p_episodes), pg_temp.people(p_people), p_revision) r
$$;
CREATE FUNCTION pg_temp.gap(p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE((
    SELECT string_agg(o, ' ' ORDER BY i)
    FROM jsonb_array_elements(pg_temp.as_(p_who, 'SELECT * FROM public.list_catch_ups()')) r,
      jsonb_array_elements_text(r -> 'episode_ordinals') WITH ORDINALITY l(o, i)
    WHERE r ->> 'work_id' = '10000000-0000-4000-8000-000000000081'), '-')
$$;
-- What one admission has seen with the room, and which evening gave it.
CREATE FUNCTION pg_temp.seen(p_membership text) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg(format('%s/%s', e.ordinal, s.confirmation_key), ' ' ORDER BY e.ordinal), '-')
  FROM public.viewings v
  JOIN public.viewing_episode_coverage c ON c.viewing_id = v.id
  JOIN public.episodes e ON e.id = c.episode_id
  JOIN public.watch_sessions s ON s.id = c.source_session_id AND s.confirmed_at = c.recorded_at
  WHERE v.membership_id = ('50000000-0000-4000-8000-0000000000' || p_membership)::uuid
$$;
CREATE FUNCTION pg_temp.history(p_who text, p_session text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT s FROM jsonb_array_elements(pg_temp.as_(p_who, 'SELECT * FROM public.list_room_sessions(%L, NULL)', '40000000-0000-4000-8000-000000000081')) s
  WHERE s ->> 'session_id' = p_session
$$;
-- Who was there before the last correction: the caller or not, then the others.
CREATE FUNCTION pg_temp.before(p_who text, p_session text) RETURNS text LANGUAGE sql AS $$
  SELECT (h ->> 'previous_attended') || ' ' || (h ->> 'previous_other_attendee_names') FROM pg_temp.history(p_who, p_session) h
$$;
-- Every correction as someone reads it:  revision author: episodes < those replaced; people < those replaced.
CREATE FUNCTION pg_temp.corrections(p_who text, p_session text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN (
    SELECT string_agg(format('%s %s: %s%s; %s %s%s', c ->> 'revision', c ->> 'corrected_by_name', c ->> 'episode_ordinals_after', ' < ' || (c ->> 'episode_ordinals_before'),
      c ->> 'attended_after', c ->> 'other_attendee_names_after', ' < ' || (c ->> 'attended_before') || ' ' || (c ->> 'other_attendee_names_before')), ' | ' ORDER BY i)
    FROM jsonb_array_elements(r) WITH ORDINALITY l(c, i)) ELSE r ->> 'message' END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.list_session_corrections(%L)', p_session) r
$$;
-- Everything a correction can touch, but the date it gives.
CREATE FUNCTION pg_temp.everything() RETURNS text LANGUAGE sql AS $$
  SELECT md5(string_agg(x, ',' ORDER BY x)) FROM (
    SELECT 's' || s::text FROM public.watch_sessions s UNION ALL SELECT 'e' || e::text FROM public.watch_session_episodes e
    UNION ALL SELECT 'a' || a::text FROM public.watch_session_attendees a UNION ALL SELECT 'v' || v::text FROM public.viewings v
    UNION ALL SELECT 'c' || c::text FROM public.viewing_episode_coverage c UNION ALL SELECT 't' || t::text FROM public.watch_session_corrections t
    UNION ALL SELECT 'p' || p::text FROM public.playlist_entries p UNION ALL SELECT 'y' || y::text FROM public.collective_cycles y
  ) l(x)
$$;

-- ---------------------------------------------------------------------------
-- 1. The range of the evening was wrong: 6-9, in truth 6-8
-- ---------------------------------------------------------------------------

SELECT pg_temp.confirm('81', '81', NULL, 'k1', '1 2 3 4 5', '81 82 83', '1') -> 0 ->> 'session_id' AS s1 \gset
SELECT cycle_id AS cycle, confirmed_at AS s1_at FROM public.watch_sessions WHERE id = :'s1' \gset
SELECT pg_temp.confirm('81', '81', :'cycle', 'k2', '6 7 8 9', '81 82', '6') -> 0 ->> 'session_id' AS s2 \gset
SELECT is(ARRAY[pg_temp.gap('83'), pg_temp.gap('84')], ARRAY['6 7 8 9', '1 2 3 4 5 6 7 8 9'], 'before: Phil misses 6-9, Max everything');

SELECT pg_temp.everything() AS before \gset
SELECT pg_temp.preview('82', :'s2', '6 7 8', '81 82', '1') AS told \gset
SELECT is(:'told'::text, '9 | Ann +{} -{9} | Max +{} -{9} | Phil +{} -{9}', 'announced: the room resumes at 9, and 9 is missing for nobody');
SELECT is(pg_temp.everything(), :'before', 'announcing changes nothing');
SELECT concat_ws(' ', confirmation_key, request_payload_hash, confirmed_at, confirmed_by_membership_id) AS confirmation FROM public.watch_sessions WHERE id = :'s2' \gset

SELECT is(pg_temp.correct('82', :'s2', '8 6 7 6', '82 81', '1', 'c1'), '2: 6 7 8, Lina Noah, 9', 'Noah was there and corrects it, in any order');
SELECT is(ARRAY[pg_temp.gap('83'), pg_temp.gap('84'), pg_temp.gap('81')], ARRAY['6 7 8', '1 2 3 4 5 6 7 8', '-'], 'as announced');
SELECT is(pg_temp.seen('81'), '1/k1 2/k1 3/k1 4/k1 5/k1 6/k2 7/k2 8/k2', 'Lina has no longer seen 9');
SELECT is(
  (SELECT concat_ws(' ', count(*), max(s.revision)) FROM public.watch_sessions s WHERE s.cycle_id = :'cycle'), '2 2',
  'no second session'
);

-- ---------------------------------------------------------------------------
-- 2. The trace
-- ---------------------------------------------------------------------------

SELECT pg_temp.as_('82', 'SELECT * FROM public.set_my_display_name(%L)', 'Noé') AS renamed \gset
SELECT is(
  pg_temp.corrections('84', :'s2'),
  '2 Noah: [6, 7, 8] < [6, 7, 8, 9]; false ["Lina", "Noah"]', 'Max was not there, and reads who corrected it and what changed, with the name of the time'
);
SELECT is(
  pg_temp.history('83', :'s2') #- '{confirmed_at}' #- '{corrected_at}' #- '{session_id}' #- '{work_id}' #- '{cycle_id}',
  '{"cycle_number": 1, "episode_ordinals": [6, 7, 8], "attended": false, "other_attendee_names": ["Lina", "Noah"], "revision": 2, "corrected_by_name": "Noah", "attendee_membership_ids": ["50000000-0000-4000-8000-000000000081", "50000000-0000-4000-8000-000000000082"], "can_correct": false, "former_attendee_names": [], "previous_episode_ordinals": [6, 7, 8, 9], "previous_attended": null, "previous_other_attendee_names": null}'::jsonb,
  'the history says it too, and does not offer Phil to correct an evening he missed'
);
SELECT is(
  ARRAY[pg_temp.history('83', :'s1') ->> 'revision', pg_temp.history('83', :'s1') ->> 'corrected_by_name', pg_temp.history('83', :'s1') ->> 'previous_episode_ordinals', pg_temp.history('83', :'s1') ->> 'previous_attended', pg_temp.history('83', :'s1') ->> 'previous_other_attendee_names', pg_temp.history('83', :'s1') ->> 'can_correct'],
  ARRAY['1', NULL, NULL, NULL, NULL, 'true'], 'an evening never corrected has no author of a correction; Phil was there and may correct it'
);
SELECT is(
  (SELECT concat_ws(' ', confirmation_key, request_payload_hash, confirmed_at, confirmed_by_membership_id) FROM public.watch_sessions WHERE id = :'s2'),
  :'confirmation', 'the confirmation keeps its key, its payload, its date and its author'
);
SELECT ok((pg_temp.history('81', :'s2') ->> 'corrected_at')::timestamptz > (pg_temp.history('81', :'s2') ->> 'confirmed_at')::timestamptz, 'the correction has its own date');

-- ---------------------------------------------------------------------------
-- 3. Who may, and the refusals
-- ---------------------------------------------------------------------------

SELECT pg_temp.everything() AS before \gset
SELECT is(
  ARRAY[pg_temp.correct('83', :'s2', '6', '81', '2', 'n1'), pg_temp.correct('84', :'s2', '6', '81', '2', 'n2'),
    pg_temp.correct('85', :'s2', '6', '81', '2', 'n3'), pg_temp.correct('86', :'s2', '6', '81', '2', 'n4'),
    pg_temp.correct('81', '99999999-0000-4000-8000-000000000000', '6', '81', '2', 'n5'), pg_temp.correct('81', NULL, '6', '81', '2', 'n6')],
  array_fill('room_unavailable'::text, ARRAY[6]),
  'members who were not there, an outsider, the creator of another room and an unknown session get one answer'
);
SELECT is(
  ARRAY[pg_temp.preview('83', :'s2', '6', '81', '2'), pg_temp.preview('85', :'s2', '6', '81', '2'), pg_temp.preview('86', :'s2', '6', '81', '2')],
  array_fill('room_unavailable'::text, ARRAY[3]), 'the effect is told only to someone who may correct'
);
SELECT is(
  ARRAY[pg_temp.corrections('85', :'s2'), pg_temp.corrections('86', :'s2'), pg_temp.corrections('81', '99999999-0000-4000-8000-000000000000'), pg_temp.corrections('81', NULL)],
  array_fill('room_unavailable'::text, ARRAY[4]), 'nobody outside the room reads the corrections, and an unknown session gets the same answer'
);
SELECT is(pg_temp.corrections('83', :'s1'), NULL, 'an evening never corrected has none');
SELECT is(
  ARRAY[pg_temp.correct('87', :'s2', '6', '81', '2', 'n7'), pg_temp.preview('87', :'s2', '6', '81', '2'), pg_temp.corrections('87', :'s2'),
    pg_temp.run_as(NULL, 'SELECT * FROM public.correct_watch_session(NULL, NULL, NULL, NULL, NULL)') ->> 'message',
    pg_temp.run_as(NULL, 'SELECT * FROM public.preview_session_correction(NULL, NULL, NULL, NULL)') ->> 'message',
    pg_temp.run_as(NULL, 'SELECT * FROM public.list_session_corrections(NULL)') ->> 'message'],
  ARRAY['not_authenticated', 'not_authenticated', 'not_authenticated', 'permission denied for function correct_watch_session',
    'permission denied for function preview_session_correction', 'permission denied for function list_session_corrections'],
  'an anonymous sign-in and nobody are refused'
);
SELECT is(
  ARRAY(SELECT pg_temp.as_('81', x) ->> 'code' FROM unnest(ARRAY[
    'SELECT revision FROM public.watch_session_corrections', 'DELETE FROM public.watch_session_corrections',
    'UPDATE public.watch_sessions SET revision = 9', 'SELECT public.may_correct_session(NULL, NULL, NULL)',
    'SELECT public.lock_session_as_member(NULL)', 'SELECT public.cycle_gaps(NULL)', 'SELECT public.session_attendees(NULL)', 'SELECT public.session_episode_ids(NULL)', 'SELECT public.split_attendees(NULL, NULL, NULL)']) x),
  array_fill('42501'::text, ARRAY[9]), 'the table and what is internal are closed'
);
SELECT is(
  ARRAY[pg_temp.correct('81', :'s2', '6', '81', '1', 'n'), pg_temp.correct('81', :'s2', '6', '81', NULL, 'n'), pg_temp.preview('81', :'s2', '6', '81', '1'),
    pg_temp.correct('81', :'s2', '', '81', '2', 'n'), pg_temp.correct('81', :'s2', '6', '', '2', 'n'),
    pg_temp.correct('81', :'s2', '6 99', '81', '2', 'n'),
    pg_temp.as_('81', 'SELECT * FROM public.correct_watch_session(%L, %L, %L, 2, %L)', :'s2', pg_temp.eps('82', '1'), pg_temp.people('81'), 'n') ->> 'message',
    pg_temp.correct('81', :'s2', '6', '81 86', '2', 'n'), pg_temp.correct('81', :'s2', '6', '81', '2', ' '),
    pg_temp.correct('81', :'s2', '6', '81', '2', NULL), pg_temp.correct('81', :'s2', '6', '81', '2', repeat('k', 201))],
  ARRAY['session_changed', 'session_changed', 'session_changed', 'episodes_required', 'attendees_required', 'invalid_session_episodes', 'invalid_session_episodes',
    'invalid_attendee_admission', 'correction_key_required', 'correction_key_required', 'correction_key_too_long'],
  'a stale revision, nothing left, a special, another title, someone of another room, a wrong key'
);
SELECT is(pg_temp.correct('81', :'s2', '6 7 8', '81 82', '2', 'same'), '2: 6 7 8, Lina Noah, 9', 'nothing changed: no new revision');
SELECT is(pg_temp.preview('81', :'s2', '6 7 8', '81 82', '2'), '9', 'and nothing to announce');
SELECT is(pg_temp.everything(), :'before', 'none of this left anything');

-- ---------------------------------------------------------------------------
-- 4. Who was there: only what this evening brought moves
-- ---------------------------------------------------------------------------

-- Noah also saw 8 at another evening, and 6 alone, for this room.
SELECT pg_temp.confirm('81', '81', :'cycle', 'k3', '8 9', '82 83', '9') -> 0 ->> 'session_id' AS s3 \gset
SELECT pg_temp.as_('82', 'SELECT * FROM public.record_solo_viewing(%L, %L, %L, %L)', '10000000-0000-4000-8000-000000000081', pg_temp.eps('81', '6'), 'solo', :'cycle') AS solo \gset
SELECT is(pg_temp.preview('81', :'s2', '6 7 8', '81 84', '2'), '10 | Max +{} -{6,7,8} | Noé +{7} -{}', 'announced: Max instead of Noah, who keeps 6 and 8');
SELECT is(pg_temp.correct('81', :'s2', '6 7 8', '81 84', '2', 'c2'), '3: 6 7 8, Lina Max, 10', 'Lina runs the room');
SELECT is(ARRAY[pg_temp.gap('82'), pg_temp.gap('84'), pg_temp.gap('83')], ARRAY['7', '1 2 3 4 5 9', '6 7'], 'as announced; Phil does not move');
SELECT is(pg_temp.seen('82'), '1/k1 2/k1 3/k1 4/k1 5/k1 8/k3 9/k3', 'Noah''s 8 is given back by the other evening, with its date');
SELECT is(
  (SELECT count(*) FROM public.viewings v JOIN public.viewing_episode_coverage c ON c.viewing_id = v.id WHERE v.kind = 'solo' AND v.member_id = '00000000-0000-4000-8000-000000000082'),
  1::bigint, 'and what he saw alone is still his'
);
SELECT is(
  ARRAY[pg_temp.history('81', :'s2') ->> 'previous_episode_ordinals', pg_temp.before('81', :'s2'), pg_temp.before('82', :'s2'), pg_temp.before('84', :'s2')],
  ARRAY[NULL, 'true ["Noah"]', 'true ["Lina"]', 'false ["Lina", "Noah"]'],
  'the history says only what the last correction changed: Noah, now Noé, was there before, and Max was not');

SELECT is(
  ARRAY[pg_temp.corrections('82', :'s2'), pg_temp.corrections('84', :'s2')],
  ARRAY['3 Lina: [6, 7, 8]; false ["Lina", "Max"] < true ["Lina"] | 2 Noah: [6, 7, 8] < [6, 7, 8, 9]; true ["Lina"]',
    '3 Lina: [6, 7, 8]; true ["Lina"] < false ["Lina", "Noah"] | 2 Noah: [6, 7, 8] < [6, 7, 8, 9]; false ["Lina", "Noah"]'],
  'every correction, the latest first, what it replaced only where it changed; the reader is apart, whatever their name was'
);

-- Everyone in but one: a viewing left empty shows nowhere. That evening, Max was called Lina too.
SELECT pg_temp.as_('84', 'SELECT * FROM public.set_my_display_name(%L)', 'Lina') AS renamed \gset
SELECT pg_temp.confirm('81', '82', NULL, 'k4', '1', '81 84', '1') -> 0 ->> 'session_id' AS film \gset
SELECT pg_temp.as_('84', 'SELECT * FROM public.set_library_status(%L, %L)', '10000000-0000-4000-8000-000000000082', 'watching') AS listed \gset
SELECT is(pg_temp.as_('84', 'SELECT * FROM public.list_library(%L)', '10000000-0000-4000-8000-000000000082') -> 0 ->> 'seen_count', '1', 'Max saw the film');
SELECT pg_temp.as_('81', 'SELECT * FROM public.correct_watch_session(%L, %L, %L, 1, %L)', :'film', pg_temp.eps('82', '1'), pg_temp.people('81'), 'c3') -> 0 ->> 'revision' AS r \gset
SELECT pg_temp.as_('84', 'SELECT * FROM public.set_my_display_name(%L)', 'Max') AS renamed \gset
SELECT is(
  ARRAY[pg_temp.before('81', :'film'), pg_temp.before('84', :'film'), pg_temp.before('83', :'film')],
  ARRAY['true ["Lina"]', 'true ["Lina"]', 'false ["Lina", "Lina"]'], 'two people with one name: each is told apart from the other, by person'
);
SELECT is(
  ARRAY[pg_temp.corrections('81', :'film'), pg_temp.corrections('84', :'film')],
  ARRAY['2 Lina: [1]; true [] < true ["Lina"]', '2 Lina: [1]; false ["Lina"] < true ["Lina"]'], 'and in the corrections too'
);
SELECT is(
  ARRAY[:'r', pg_temp.as_('84', 'SELECT * FROM public.list_library(%L)', '10000000-0000-4000-8000-000000000082') -> 0 ->> 'seen_count',
    pg_temp.as_('84', 'SELECT * FROM public.list_library(%L)', '10000000-0000-4000-8000-000000000082') -> 0 ->> 'status',
    (SELECT count(*)::text FROM public.viewings WHERE member_id = '00000000-0000-4000-8000-000000000084' AND work_id = '10000000-0000-4000-8000-000000000082'),
    (SELECT string_agg(c ->> 'episode_ordinals', ' ') FROM jsonb_array_elements(pg_temp.as_('84', 'SELECT * FROM public.list_catch_ups()')) c WHERE c ->> 'work_id' = '10000000-0000-4000-8000-000000000082')],
  ARRAY['2', '0', 'watching', '1', '[1]'], 'he did not: nothing seen, his list as he set it, his empty viewing stays, and he can catch up'
);

-- ---------------------------------------------------------------------------
-- 5. Sent again
-- ---------------------------------------------------------------------------

SELECT is(pg_temp.correct('84', :'s2', '6 7 8', '81', '3', 'c4'), '4: 6 7 8, Lina, 10', 'Max takes himself out');
SELECT is(pg_temp.correct('84', :'s2', '6 7 8', '81', '3', 'c4'), '4: 6 7 8, Lina, 10 again', 'the answer was lost: he gets it, with no right left');
SELECT is(pg_temp.correct('84', :'s2', '6 7', '81', '4', 'c5'), 'room_unavailable', 'and corrects no more');
SELECT is(ARRAY[pg_temp.correct('82', :'s2', '6 7', '81 82', '1', 'c1'), pg_temp.correct('82', :'s2', '6 7 8', '81 82', '4', 'c1')], array_fill('correction_key_conflict'::text, ARRAY[2]), 'one key, two contents, or two revisions');
SELECT is(pg_temp.correct('81', :'s2', '6 7 8', '81', '3', 'c4'), 'correction_key_conflict', 'the key of someone else');
SELECT is(pg_temp.correct('82', :'s2', '6 7 8', '81 82', '1', 'c1'), '4: 6 7 8, Lina, 10 again', 'an old correction sent again gives the session as it is now, and changes nothing');

SELECT is(
  (SELECT string_agg(format('%s:%s', h ->> 'revision', jsonb_array_length(pg_temp.as_('81', 'SELECT * FROM public.list_session_corrections(%L)', h ->> 'session_id'))), ' ' ORDER BY (h ->> 'revision')::integer)
   FROM jsonb_array_elements(pg_temp.as_('81', 'SELECT * FROM public.list_room_sessions(%L, NULL)', '40000000-0000-4000-8000-000000000081')) h),
  '1:0 1:0 2:1 4:3', 'as many corrections as the revision minus 1: nothing changed and sent again do not count'
);

-- An evening waiting on a phone, corrected meanwhile (#50).
SELECT is(
  (SELECT concat_ws(' ', r ->> 'already_recorded', r ->> 'session_id' = :'s2', r ->> 'attendee_names')
   FROM (SELECT pg_temp.confirm('81', '81', :'cycle', 'k2', '6 7 8 9', '81 82', '6') -> 0) t(r)),
  'true t ["Lina"]', 'the confirmation sent again is recognised, and is not saved twice'
);
SELECT is(pg_temp.as_('81', 'SELECT public.get_confirmation(%L, %L) AS id', '40000000-0000-4000-8000-000000000081', 'k2') -> 0 ->> 'id', :'s2', 'and looked for, it is found');

-- ---------------------------------------------------------------------------
-- 6. A hole in the middle (Philippe, 2026-12-28)
-- ---------------------------------------------------------------------------

SELECT pg_temp.as_('83', 'SELECT * FROM public.record_solo_viewing(%L, %L, %L)', '10000000-0000-4000-8000-000000000081', pg_temp.eps('81', '5'), 'own') AS own \gset
SELECT is(pg_temp.preview('83', :'s1', '1 2 3 4', '81 82 83', '1'), '10 | Ann +{} -{5} | Max +{} -{5}', '5 taken out: the room still resumes at 10');
SELECT is(pg_temp.correct('83', :'s1', '1 2 3 4', '81 82 83', '1', 'c1'), '2: 1 2 3 4, Lina Noah Phil, 10', 'a key belongs to one session');
SELECT is(ARRAY[pg_temp.gap('81'), pg_temp.gap('83'), pg_temp.gap('84')], ARRAY['9', '6 7', '1 2 3 4 6 7 8 9'], '5 is missing for nobody');
SELECT is(
  (SELECT count(*) FROM public.viewings v JOIN public.viewing_episode_coverage c ON c.viewing_id = v.id WHERE v.kind = 'solo' AND v.member_id = '00000000-0000-4000-8000-000000000083'),
  1::bigint, 'the 5 Phil saw alone stays'
);

-- ---------------------------------------------------------------------------
-- 7. A title finished by mistake
-- ---------------------------------------------------------------------------

CREATE FUNCTION pg_temp.on_screen() RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE((SELECT right(t ->> 'work_id', 2) || ' ' || (t ->> 'state') || ' ' || COALESCE(t ->> 'resume_ordinal', 'end')
    FROM (SELECT pg_temp.as_('81', 'SELECT * FROM public.get_current_title(%L)', '40000000-0000-4000-8000-000000000081') -> 0) q(t) WHERE t IS NOT NULL), 'nothing')
$$;
CREATE FUNCTION pg_temp.start(p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(r ->> 'message', 'started') FROM (SELECT pg_temp.as_('81', 'SELECT * FROM public.start_title(%L, %L)', '40000000-0000-4000-8000-000000000081',
    pg_temp.as_('81', 'SELECT * FROM public.propose_title(%L, %L)', '40000000-0000-4000-8000-000000000081', '10000000-0000-4000-8000-0000000000' || p_work) -> 0 ->> 'entry_id')) q(r)
$$;
UPDATE public.works SET airing = false WHERE id = '10000000-0000-4000-8000-000000000081';
INSERT INTO public.works (id, kind, title) VALUES ('10000000-0000-4000-8000-000000000083', 'film', 'Another');
INSERT INTO public.episodes (id, work_id, kind, ordinal) VALUES ('20000000-0000-4000-8000-000000008301', '10000000-0000-4000-8000-000000000083', 'film', 1);
SELECT is(pg_temp.start('81') || ', ' || pg_temp.on_screen(), 'started, 81 watching 10', 'the series is in progress');
SELECT pg_temp.confirm('81', '81', :'cycle', 'k5', '10 11 12', '81', '10') -> 0 ->> 'session_id' AS s5 \gset
SELECT is(pg_temp.on_screen(), '81 finished end', 'finished, and still in progress');
SELECT is(pg_temp.correct('81', :'s5', '10', '81', '1', 'c1') || ', ' || pg_temp.on_screen(), '2: 10, Lina, 11, 81 watching 11', 'while it is there, it goes back by itself');
SELECT is(pg_temp.correct('81', :'s5', '10 11 12', '81', '2', 'c2') || ', ' || pg_temp.on_screen(), '3: 10 11 12, Lina, end, 81 finished end', 'and is finished again by a correction');
SELECT is(pg_temp.start('83') || ', ' || pg_temp.on_screen(), 'started, 83 watching 1', 'the room moves on');
SELECT is(
  pg_temp.correct('81', :'s5', '10', '81', '3', 'c3') || ', ' || pg_temp.on_screen() || ', '
    || (SELECT string_agg(outcome, ' ') FROM public.playlist_entries WHERE work_id = '10000000-0000-4000-8000-000000000081'),
  '4: 10, Lina, 11, 83 watching 1, finished', 'nothing reopens by itself, and what the playlist kept stays'
);
SELECT pg_temp.as_('81', 'SELECT public.stop_title(%L, %L, true)', '40000000-0000-4000-8000-000000000081',
  pg_temp.as_('81', 'SELECT * FROM public.get_current_title(%L)', '40000000-0000-4000-8000-000000000081') -> 0 ->> 'entry_id') AS stopped \gset
SELECT is(pg_temp.start('81') || ', ' || pg_temp.on_screen() || ', ' || (SELECT count(*) FROM public.collective_cycles WHERE work_id = '10000000-0000-4000-8000-000000000081'),
  'started, 81 watching 11, 1', 'proposed again, it goes on at the right episode, in the same viewing');

-- ---------------------------------------------------------------------------
-- 8. People who left, came back or came later
-- ---------------------------------------------------------------------------

-- Phil is removed, then let in again.  Zoe comes after every evening so far.
SELECT pg_temp.as_('81', 'SELECT * FROM public.remove_member(%L, %L)', '40000000-0000-4000-8000-000000000081', '50000000-0000-4000-8000-000000000083') AS x \gset
SELECT pg_temp.seen('83') AS old_phil \gset
SELECT is(
  ARRAY[pg_temp.correct('83', :'s1', '1', '81', '2', 'd1'), pg_temp.correct('83', :'s1', '1 2 3 4', '81 82 83', '1', 'c1'), pg_temp.preview('83', :'s1', '1', '81', '2'), pg_temp.corrections('83', :'s1')],
  array_fill('room_unavailable'::text, ARRAY[4]), 'removed, Phil does nothing more, and his own correction sent again says nothing'
);
-- The same row whether he left or was removed; nothing for someone outside.
SELECT pg_temp.history('82', :'s1') AS removed \gset
UPDATE public.memberships SET end_reason = 'left' WHERE id = '50000000-0000-4000-8000-000000000083';
SELECT is(
  ARRAY[pg_temp.history('82', :'s1'), :'removed'::jsonb -> 'former_attendee_names', pg_temp.as_('85', 'SELECT * FROM public.list_room_sessions(%L, NULL)', '40000000-0000-4000-8000-000000000081') -> 'message'],
  ARRAY[:'removed'::jsonb, '["Phil"]', '"room_unavailable"'], 'the room reads that he is no longer there, not how he went; nobody outside reads it'
);
UPDATE public.memberships SET end_reason = 'removed' WHERE id = '50000000-0000-4000-8000-000000000083';
SELECT is(pg_temp.correct('81', :'s1', '1 2 3 4', '81 82 83', '2', 'd2'), 'invalid_attendee_admission', 'nobody sends someone who left');
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot) VALUES
  ('50000000-0000-4000-8000-000000000093', '40000000-0000-4000-8000-000000000081', '00000000-0000-4000-8000-000000000083', 'member', 'Phil'),
  ('50000000-0000-4000-8000-000000000085', '40000000-0000-4000-8000-000000000081', '00000000-0000-4000-8000-000000000085', 'member', 'Zoe');
SELECT is(
  ARRAY[pg_temp.correct('81', :'s1', '1 2 3 4', '81 82 93', '2', 'd3'), pg_temp.correct('81', :'s1', '1 2 3 4', '81 82 85', '2', 'd4')],
  array_fill('invalid_attendee_admission'::text, ARRAY[2]), 'nobody can have been there before coming'
);
SELECT is(
  ARRAY[pg_temp.history('83', :'s1') ->> 'attendee_membership_ids', pg_temp.history('83', :'s1') ->> 'former_attendee_names'],
  ARRAY['["50000000-0000-4000-8000-000000000081", "50000000-0000-4000-8000-000000000082"]', '["Phil"]'],
  'the history gives the people who can be sent, and apart from them those who stay by themselves, Phil of before included'
);
SELECT is(pg_temp.correct('83', :'s1', '1 2 3', '81', '2', 'd5'), '3: 1 2 3, Lina Phil, 11', 'back, Phil may correct the evening he attended, and stays in it');
SELECT is(
  pg_temp.corrections('83', :'s1'),
  '3 Phil: [1, 2, 3] < [1, 2, 3, 4]; true ["Lina"] < true ["Lina", "Noah"] | 2 Phil: [1, 2, 3, 4] < [1, 2, 3, 4, 5]; true ["Lina", "Noah"]',
  'both sides of one correction; Phil, back, still reads that he was there'
);
SELECT is(
  pg_temp.as_('83', 'SELECT * FROM public.list_session_corrections(%L)', :'s1') -> 0 -> 'corrected_at', pg_temp.history('83', :'s1') -> 'corrected_at',
  'the same date as in the history'
);
SELECT is(ARRAY[pg_temp.seen('83'), pg_temp.seen('93'), pg_temp.gap('83')], ARRAY[:'old_phil', '-', '-'], 'his history of before does not change, and nothing is added to the new one');
SELECT is(pg_temp.gap('82'), '1 2 3 7 10', 'Noah, in the room, has his gap');

SELECT pg_temp.as_('81', 'SELECT * FROM public.remove_member(%L, %L)', '40000000-0000-4000-8000-000000000081', m) AS x
FROM (VALUES ('50000000-0000-4000-8000-000000000093')) p(m) \gset
SELECT is(pg_temp.correct('81', :'s1', '1 2 3 4 5', '', '3', 'd6'), '4: 1 2 3 4 5, Phil, 11', 'someone who left is enough to keep the evening, and the room corrects its episodes');
SELECT is(pg_temp.seen('83'), :'old_phil', 'still without a change to his own history: no 5 for him');

-- The room changes hands: the right follows.
SELECT pg_temp.as_('81', 'SELECT * FROM public.hand_over_room(%L, %L, %L)', '40000000-0000-4000-8000-000000000081', '50000000-0000-4000-8000-000000000081', '50000000-0000-4000-8000-000000000085') AS x \gset
SELECT is(
  ARRAY[pg_temp.correct('85', :'s1', '1 2 3', '', '4', 'd7'), pg_temp.correct('81', :'s1', '1 2', '', '5', 'd8')],
  ARRAY['5: 1 2 3, Phil, 11', 'room_unavailable'], 'Zoe runs the room now, and Lina does nothing there'
);
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot)
VALUES ('50000000-0000-4000-8000-000000000091', '40000000-0000-4000-8000-000000000081', '00000000-0000-4000-8000-000000000081', 'member', 'Lina');
SELECT is(pg_temp.correct('81', :'s3', '8', '82', '1', 'd9'), 'room_unavailable', 'back as a member, Lina corrects no evening she missed, although she ran the room then');

-- ---------------------------------------------------------------------------
-- 9. A closed viewing, an archived room, someone blocked, a failure midway
-- ---------------------------------------------------------------------------

SELECT pg_temp.everything() AS before \gset
CREATE FUNCTION pg_temp.fail() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'stopped'; END $$;
CREATE TRIGGER stop_here BEFORE INSERT ON public.watch_session_corrections FOR EACH ROW EXECUTE FUNCTION pg_temp.fail();
SELECT is(pg_temp.correct('85', :'s3', '8', '82', '1', 'e1'), 'stopped', 'a failure at the last step');
DROP TRIGGER stop_here ON public.watch_session_corrections;
SELECT is(pg_temp.everything(), :'before', 'leaves the session as it was');

UPDATE auth.users SET banned_until = 'infinity' WHERE id = '00000000-0000-4000-8000-000000000082';
SELECT is(pg_temp.correct('82', :'s3', '8', '82', '1', 'e2'), 'not_authenticated', 'someone blocked corrects nothing');
UPDATE auth.users SET banned_until = NULL WHERE id = '00000000-0000-4000-8000-000000000082';

SELECT is(pg_temp.correct('82', :'s3', '8', '82', '1', 'e3'), '2: 8, Noé Phil, 11', 'Noah corrects the last evening');
SELECT public.start_next_cycle('40000000-0000-4000-8000-000000000081', '10000000-0000-4000-8000-000000000081', '00000000-0000-4000-8000-000000000085') AS x \gset
SELECT is(
  ARRAY[pg_temp.correct('82', :'s3', '9', '82', '2', 'e4'), pg_temp.preview('82', :'s3', '9', '82', '2'), pg_temp.history('82', :'s3') ->> 'can_correct', pg_temp.correct('82', :'s3', '8', '82', '1', 'e3')],
  ARRAY['cycle_closed', 'cycle_closed', 'false', '2: 8, Noé Phil, 11 again'], 'the room started the title again: no correction, but an answer to the one already made'
);
UPDATE public.rooms SET archived_at = now() WHERE id = '40000000-0000-4000-8000-000000000081';
SELECT is(
  ARRAY[pg_temp.as_('85', 'SELECT * FROM public.correct_watch_session(%L, %L, %L, 2, %L)', :'film', pg_temp.eps('82', '1'), '{}', 'e5') ->> 'message',
    pg_temp.history('85', :'film') ->> 'can_correct', pg_temp.correct('82', :'s3', '8', '82', '1', 'e3'),
    pg_temp.history('85', :'s1') ->> 'corrected_by_name', (SELECT count(*)::text FROM regexp_split_to_table(pg_temp.corrections('85', :'s1'), ' \| '))],
  ARRAY['room_archived', 'false', '2: 8, Noé Phil, 11 again', 'Zoe', '4'], 'an archived room keeps its trace and corrects nothing'
);

SELECT * FROM finish();
ROLLBACK;
