-- #48: the past sessions of a room, as the app reads them.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(24);

-- Lina created room A; Noah, Phil and another Noah are members. Omar created room B.
-- Lina is a member there too. Zoe is in no room. Ann signed in anonymously, and is a member of room A on purpose.
INSERT INTO auth.users (id, email, raw_user_meta_data)
SELECT ('00000000-0000-4000-8000-0000000000' || who)::uuid, CASE WHEN who <> 'c6' THEN who || '-history@example.test' END, jsonb_build_object('display_name', name)
FROM (VALUES ('c1', 'Lina'), ('c2', 'Noah'), ('c3', 'Phil'), ('c4', 'Zoe'), ('c5', 'Omar'), ('c6', 'Ann'), ('c7', 'Noah')) p(who, name);

-- Runs one statement as a person, or without a session when the ID is NULL.
-- Returns the rows, or the whole error as the API would give it.
CREATE FUNCTION pg_temp.run_as(p_person uuid, p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_rows jsonb;
  v_code text; v_message text; v_detail text; v_hint text;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN p_person IS NULL THEN '' ELSE
    jsonb_build_object('sub', p_person, 'role', 'authenticated', 'is_anonymous', p_person = '00000000-0000-4000-8000-0000000000c6')::text END, true);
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
  ('40000000-0000-4000-8000-0000000000c1', 'Room A', '00000000-0000-4000-8000-0000000000c1'),
  ('40000000-0000-4000-8000-0000000000c2', 'Room B', '00000000-0000-4000-8000-0000000000c5');
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at)
SELECT ('50000000-0000-4000-8000-0000000000' || m.who)::uuid, ('40000000-0000-4000-8000-0000000000' || m.room)::uuid,
  ('00000000-0000-4000-8000-0000000000' || m.who)::uuid, m.role, m.name, '2026-01-01T18:00:00Z'
FROM (VALUES
  ('c1', 'c1', 'creator', 'Lina'), ('c2', 'c1', 'member', 'Noah'), ('c3', 'c1', 'member', 'Phil'),
  ('c7', 'c1', 'member', 'Noah'), ('c6', 'c1', 'member', 'Ann'), ('c5', 'c2', 'creator', 'Omar')
) m(who, room, role, name);
INSERT INTO public.memberships (room_id, member_id, display_name_snapshot)
VALUES ('40000000-0000-4000-8000-0000000000c2', '00000000-0000-4000-8000-0000000000c1', 'Lina');

INSERT INTO public.works (id, kind, title) VALUES
  ('10000000-0000-4000-8000-0000000000c1', 'series', 'Series'),
  ('10000000-0000-4000-8000-0000000000c2', 'film', 'Film');
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
SELECT ('20000000-0000-4000-8000-00000000c1' || lpad(n::text, 2, '0'))::uuid, '10000000-0000-4000-8000-0000000000c1', 'regular', 1, n, n
FROM generate_series(1, 12) n;
INSERT INTO public.episodes (id, work_id, kind, ordinal)
VALUES ('20000000-0000-4000-8000-00000000c201', '10000000-0000-4000-8000-0000000000c2', 'film', 1);

-- One confirmation as the app sends it. Returns the session, or the refusal.
CREATE FUNCTION pg_temp.confirm(p_who text, p_work text, p_cycle text, p_key text, p_episodes text, p_people text, p_resume text, p_room text DEFAULT 'c1')
RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN r -> 0 ->> 'session_id' ELSE r ->> 'message' END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.confirm_watch_session(%L, %L, %L, %L, %L, %L, %L)',
    '40000000-0000-4000-8000-0000000000' || p_room, '10000000-0000-4000-8000-0000000000' || p_work, p_cycle, p_key,
    ARRAY(SELECT '20000000-0000-4000-8000-00000000' || p_work || lpad(e, 2, '0') FROM unnest(string_to_array(p_episodes, ' ')) e)::text,
    ARRAY(SELECT '50000000-0000-4000-8000-0000000000' || m FROM unnest(string_to_array(p_people, ' ')) m)::text, p_resume) r
$$;
CREATE FUNCTION pg_temp.history(p_who text, p_before text DEFAULT NULL, p_room text DEFAULT 'c1') RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, 'SELECT * FROM public.list_room_sessions(%L, %L)', '40000000-0000-4000-8000-0000000000' || p_room, p_before)
$$;
-- In short, newest first: title and viewing: episodes, the others, and me if I was there.
CREATE FUNCTION pg_temp.short(r jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN COALESCE((
    SELECT string_agg(format('%s%s: %s, %s%s', right(s ->> 'work_id', 2), '/' || (s ->> 'cycle_number'),
      (SELECT string_agg(e, ' ' ORDER BY i) FROM jsonb_array_elements_text(s -> 'episode_ordinals') WITH ORDINALITY t(e, i)),
      COALESCE((SELECT string_agg(a, ' ' ORDER BY i) FROM jsonb_array_elements_text(s -> 'other_attendee_names') WITH ORDINALITY t(a, i)), '-'),
      CASE WHEN (s ->> 'attended')::boolean THEN ' + me' ELSE '' END), ' | ' ORDER BY n)
    FROM jsonb_array_elements(r) WITH ORDINALITY l(s, n)), 'nothing') ELSE r ->> 'message' END
$$;
CREATE FUNCTION pg_temp.resume(p_cycle text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.as_('c2', 'SELECT public.get_cycle_resume(%L) AS n', p_cycle) -> 0 ->> 'n'
$$;

-- ---------------------------------------------------------------------------
-- 1. What the page shows, and to whom
-- ---------------------------------------------------------------------------

SELECT is(pg_temp.short(pg_temp.history('c1')), 'nothing', 'a room without a session has an empty history');

SELECT pg_temp.confirm('c1', 'c1', NULL, 'h1', '5 3 1 2 4', 'c1 c2 c3', '1') AS s1 \gset
SELECT cycle_id AS cycle FROM public.watch_sessions WHERE id = :'s1' \gset
SELECT pg_temp.confirm('c1', 'c1', :'cycle', 'h2', '6 7 8 9', 'c1 c2', '6') AS s2 \gset
SELECT is(pg_temp.short(pg_temp.history('c1')), 'c1/1: 6 7 8 9, Noah + me | c1/1: 1 2 3 4 5, Noah Phil + me', 'Lina: newest first, episodes in order, the others and herself');
SELECT is(pg_temp.short(pg_temp.history('c3')), 'c1/1: 6 7 8 9, Lina Noah | c1/1: 1 2 3 4 5, Lina Noah + me', 'Phil reads the evening he missed, without himself in it');
SELECT is(pg_temp.short(pg_temp.history('c7')), 'c1/1: 6 7 8 9, Lina Noah | c1/1: 1 2 3 4 5, Lina Noah Phil', 'the other Noah is not taken for the one who was there');
SELECT is(pg_temp.resume(:'cycle'), '10', 'after 6-9 the room resumes at 10');
SELECT is(
  (SELECT string_agg(k, ' ' ORDER BY k) FROM jsonb_object_keys(pg_temp.history('c1') -> 0) k),
  'attended attendee_membership_ids can_correct confirmed_at corrected_at corrected_by_name cycle_id cycle_number episode_ordinals former_attendee_names other_attendee_names previous_attended previous_episode_ordinals previous_other_attendee_names revision session_id work_id',
  'nothing else comes out: no identifier of a person but the admissions open now, which the room already reads'
);
SELECT is(
  (SELECT string_agg(h ->> 'session_id', ' ') FROM jsonb_array_elements(pg_temp.history('c1')) h
   JOIN public.watch_sessions s ON s.id = (h ->> 'session_id')::uuid AND s.cycle_id = (h ->> 'cycle_id')::uuid
     AND s.confirmed_at = (h ->> 'confirmed_at')::timestamptz),
  concat_ws(' ', :'s2', :'s1'),
  'the session, its viewing and its date are the stored ones'
);

-- Phil watches 6 and 7 for this room, and 10 for himself.
SELECT pg_temp.history('c1') AS before \gset
SELECT pg_temp.as_('c3', 'SELECT public.record_solo_viewing(%L, %L::uuid[], %L, %L)', '10000000-0000-4000-8000-0000000000c1', '{20000000-0000-4000-8000-00000000c106,20000000-0000-4000-8000-00000000c107}', 'solo-1', :'cycle') AS solo1 \gset
SELECT pg_temp.as_('c3', 'SELECT public.record_solo_viewing(%L, %L::uuid[], %L)', '10000000-0000-4000-8000-0000000000c1', '{20000000-0000-4000-8000-00000000c110}', 'solo-2') AS solo2 \gset
SELECT ok(
  jsonb_typeof(:'solo1'::jsonb) = 'array' AND jsonb_typeof(:'solo2'::jsonb) = 'array'
    AND pg_temp.history('c1') = :'before'::jsonb AND pg_temp.resume(:'cycle') = '10',
  'solo viewings, attached or not, change neither the history nor the resume point'
);

-- ---------------------------------------------------------------------------
-- 2. The person reading, whatever became of their name and admission
-- ---------------------------------------------------------------------------

SELECT pg_temp.as_('c2', 'SELECT * FROM public.set_my_display_name(%L)', 'Noé') AS renamed \gset
SELECT is(pg_temp.short(pg_temp.history('c2')), 'c1/1: 6 7 8 9, Lina + me | c1/1: 1 2 3 4 5, Lina Phil + me', 'renamed, Noah is still recognised in the earlier evenings');
SELECT is(pg_temp.short(pg_temp.history('c3')), 'c1/1: 6 7 8 9, Lina Noah | c1/1: 1 2 3 4 5, Lina Noah + me', 'the others read the name of that evening, not the new one');

SELECT pg_temp.confirm('c1', 'c1', :'cycle', 'h3', '10', 'c2 c7', '10') AS s3 \gset
SELECT is(pg_temp.history('c1') -> 0 -> 'other_attendee_names', '["Noah", "Noé"]', 'names are those stored at each evening, sorted');
SELECT is(pg_temp.history('c1') -> 0 ->> 'attended', 'false', 'someone who confirms an evening without being there was not there');

SELECT pg_temp.as_('c1', 'SELECT * FROM public.remove_member(%L, %L)', '40000000-0000-4000-8000-0000000000c1', '50000000-0000-4000-8000-0000000000c3') AS removed \gset
SELECT is(pg_temp.short(pg_temp.history('c3')), 'room_unavailable', 'removed, Phil reads nothing more');
SELECT is(pg_temp.short(pg_temp.history('c7')), 'c1/1: 10, Noé + me | c1/1: 6 7 8 9, Lina Noah | c1/1: 1 2 3 4 5, Lina Noah Phil', 'the evenings of a former member keep the stored name');
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot)
VALUES ('50000000-0000-4000-8000-0000000000d3', '40000000-0000-4000-8000-0000000000c1', '00000000-0000-4000-8000-0000000000c3', 'member', 'Phil B.');
SELECT pg_temp.confirm('c3', 'c2', NULL, 'h4', '1', 'c1 d3', '1') AS s4 \gset
SELECT is(pg_temp.short(pg_temp.history('c3')), 'c2/1: 1, Lina + me | c1/1: 10, Noah Noé | c1/1: 6 7 8 9, Lina Noah | c1/1: 1 2 3 4 5, Lina Noah + me',
  'back under a new admission, Phil is recognised under both, and not listed among the others; a film is episode 1');

-- As an erasure (#67) leaves them: two people under one wording.
UPDATE public.watch_session_attendees SET display_name_snapshot = 'Former member'
WHERE session_id = :'s3';
SELECT is(pg_temp.history('c1') -> 1 -> 'other_attendee_names', '["Former member", "Former member"]', 'two people under one wording stay two');

-- A re-watch of the series, without episode 2.
SELECT pg_temp.as_('c1', 'SELECT public.start_next_cycle(%L, %L) AS id', '40000000-0000-4000-8000-0000000000c1', '10000000-0000-4000-8000-0000000000c1') -> 0 ->> 'id' AS cycle2 \gset
SELECT pg_temp.confirm('c1', 'c1', :'cycle2', 'h5', '3 1', 'c1', '1') AS s5 \gset
SELECT is(split_part(pg_temp.short(pg_temp.history('c1')), ' | ', 1), 'c1/2: 1 3, - + me', 'a re-watch has its own number; a gap stays a gap; someone alone has nobody beside them');
SELECT is(pg_temp.resume(:'cycle') || ' ' || pg_temp.resume(:'cycle2'), '11 4', 'each viewing keeps its own resume point');

-- ---------------------------------------------------------------------------
-- 3. Who is refused
-- ---------------------------------------------------------------------------

SELECT pg_temp.confirm('c5', 'c2', NULL, 'b1', '1', 'c5', '1', 'c2') AS other_room \gset
SELECT is(
  ARRAY[pg_temp.history('c4'), pg_temp.history('c5'), pg_temp.history('c1', NULL, 'ff'), pg_temp.history('c1', :'other_room'), pg_temp.history('c1', '99999999-0000-4000-8000-000000000000')],
  array_fill(pg_temp.err('42501', 'room_unavailable'), ARRAY[5]),
  'outsider, creator of another room, unknown room, a session of another of her rooms and an unknown session get one answer'
);
SELECT is(
  ARRAY[pg_temp.history('c6') ->> 'message', pg_temp.run_as(NULL, 'SELECT * FROM public.list_room_sessions(NULL, NULL)') ->> 'message'],
  ARRAY['not_authenticated', 'permission denied for function list_room_sessions'],
  'an anonymous sign-in and nobody are refused'
);

-- ---------------------------------------------------------------------------
-- 4. Fifty at a time
-- ---------------------------------------------------------------------------

-- 118 older evenings, by three on one date: a page ends in the middle of a date.
WITH s AS (
  INSERT INTO public.watch_sessions (cycle_id, room_id, work_id, confirmed_by_membership_id, confirmed_at, confirmation_key, request_payload_hash)
  SELECT :'cycle', '40000000-0000-4000-8000-0000000000c1', '10000000-0000-4000-8000-0000000000c1', '50000000-0000-4000-8000-0000000000c1',
    '2026-02-01T20:00:00Z'::timestamptz + (n / 3) * interval '1 day', 'old-' || n, repeat('0', 64)
  FROM generate_series(1, 118) n
  RETURNING id, work_id
)
INSERT INTO public.watch_session_episodes (session_id, work_id, episode_id)
SELECT id, work_id, '20000000-0000-4000-8000-00000000c101' FROM s;

CREATE FUNCTION pg_temp.ids(r jsonb) RETURNS uuid[] LANGUAGE sql AS $$
  SELECT COALESCE(array_agg((s ->> 'session_id')::uuid ORDER BY n), '{}') FROM jsonb_array_elements(r) WITH ORDINALITY l(s, n)
$$;
SELECT array_agg(id ORDER BY confirmed_at DESC, id DESC) AS every FROM public.watch_sessions WHERE room_id = '40000000-0000-4000-8000-0000000000c1' \gset
SELECT pg_temp.ids(pg_temp.history('c1')) AS page1 \gset
SELECT ok(
  (SELECT count(DISTINCT confirmed_at) = 1 FROM public.watch_sessions WHERE id = ANY ((:'every'::uuid[])[50:51])),
  'the first page does end in the middle of a date'
);
-- Someone confirms an evening between the two calls.
SELECT pg_temp.confirm('c1', 'c1', :'cycle2', 'h6', '4', 'c1', '4') AS s6 \gset
SELECT pg_temp.ids(pg_temp.history('c1', (:'page1'::uuid[])[50]::text)) AS page2 \gset
SELECT pg_temp.ids(pg_temp.history('c1', (:'page2'::uuid[])[50]::text)) AS page3 \gset
SELECT is(
  ARRAY[cardinality(:'page1'::uuid[]), cardinality(:'page2'::uuid[]), cardinality(:'page3'::uuid[])], ARRAY[50, 50, 23],
  '50, 50, then the rest'
);
SELECT is(:'page1'::uuid[] || :'page2'::uuid[] || :'page3'::uuid[], :'every'::uuid[], 'no evening is lost, repeated or shifted, a new one included');
UPDATE public.rooms SET archived_at = now() WHERE id = '40000000-0000-4000-8000-0000000000c1';
SELECT is((pg_temp.ids(pg_temp.history('c2')))[1], :'s6'::uuid, 'an archived room keeps its history');

SELECT * FROM finish();

ROLLBACK;
