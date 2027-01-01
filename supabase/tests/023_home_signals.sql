-- #23: why to come back to a title, on Home's cards and in the daily read of TMDB.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

-- Not UTC on purpose: the days of the rules must not follow the session's zone.
SET LOCAL timezone = 'America/Toronto';

SELECT plan(45);

-- Lina created room A, with Noah and Phil. Phil created room B, joined later, alone.
-- Zoe is in no room. Ann signed in anonymously, and is a member of room A on purpose.
INSERT INTO auth.users (id, email, raw_user_meta_data)
SELECT ('00000000-0000-4000-8000-0000000000' || who)::uuid, CASE WHEN who <> 'e6' THEN who || '-home@example.test' END, jsonb_build_object('display_name', name)
FROM (VALUES ('e1', 'Lina'), ('e2', 'Noah'), ('e3', 'Phil'), ('e4', 'Zoe'), ('e6', 'Ann')) p(who, name);

-- Runs one statement as a person, or without a session when the ID is NULL.
-- Returns the rows, or the whole error as the API would give it.
CREATE FUNCTION pg_temp.run_as(p_person uuid, p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_rows jsonb;
  v_code text; v_message text; v_detail text; v_hint text;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN p_person IS NULL THEN '' ELSE
    jsonb_build_object('sub', p_person, 'role', 'authenticated', 'is_anonymous', p_person = '00000000-0000-4000-8000-0000000000e6')::text END, true);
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


INSERT INTO public.rooms (id, name, creator_id) VALUES
  ('40000000-0000-4000-8000-0000000000a0', 'A', '00000000-0000-4000-8000-0000000000e1'),
  ('40000000-0000-4000-8000-0000000000b0', 'B', '00000000-0000-4000-8000-0000000000e3');
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at)
SELECT ('50000000-0000-4000-8000-00000000' || m.room || m.who)::uuid, ('40000000-0000-4000-8000-0000000000' || m.room)::uuid,
  ('00000000-0000-4000-8000-0000000000' || m.who)::uuid, m.role, m.name, m.since::timestamptz
FROM (VALUES ('a0', 'e1', 'creator', 'Lina', '2026-01-01'), ('a0', 'e2', 'member', 'Noah', '2026-01-01'), ('a0', 'e3', 'member', 'Phil', '2026-01-01'),
  ('a0', 'e6', 'member', 'Ann', '2026-01-01'), ('b0', 'e3', 'creator', 'Phil', '2026-02-01')) m(room, who, role, name, since);

-- a1: 12 episodes, over. a2: a film. a3: 3 episodes, still airing. a4: nothing known.
INSERT INTO public.works (id, kind, title, airing)
SELECT ('10000000-0000-4000-8000-0000000000' || w)::uuid, kind, w, airing
FROM (VALUES ('a1', 'series', false), ('a2', 'film', NULL), ('a3', 'series', true), ('a4', 'series', NULL)) t(w, kind, airing);
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
SELECT ('20000000-0000-4000-8000-00000000' || w || lpad(n::text, 2, '0'))::uuid, ('10000000-0000-4000-8000-0000000000' || w)::uuid, kind,
  CASE kind WHEN 'regular' THEN 1 WHEN 'special' THEN 0 END, CASE WHEN kind <> 'film' THEN n END, CASE WHEN kind <> 'special' THEN n END
FROM (
  SELECT 'a1', 'regular', n FROM generate_series(1, 12) n
  UNION ALL SELECT 'a3', 'regular', n FROM generate_series(1, 3) n
  UNION ALL VALUES ('a1', 'special', 99), ('a2', 'film', 1)
) t(w, kind, n);

CREATE FUNCTION pg_temp.eps(p_work text, p_episodes text) RETURNS text LANGUAGE sql AS $$
  SELECT ARRAY(SELECT '20000000-0000-4000-8000-00000000' || p_work || lpad(e, 2, '0') FROM unnest(string_to_array(p_episodes, ' ')) e)::text
$$;
CREATE FUNCTION pg_temp.cycle(p_room text, p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT id::text FROM public.collective_cycles
  WHERE room_id = ('40000000-0000-4000-8000-0000000000' || p_room)::uuid AND work_id = ('10000000-0000-4000-8000-0000000000' || p_work)::uuid
  ORDER BY cycle_number DESC LIMIT 1
$$;
-- Shorter answers: the message of a refusal, or "ok".
CREATE FUNCTION pg_temp.ok(p_answer jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(p_answer) = 'array' THEN 'ok' ELSE p_answer ->> 'message' END
$$;
CREATE FUNCTION pg_temp.alone(p_who text, p_work text, p_episodes text, p_cycle text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.ok(pg_temp.as_(p_who, 'SELECT * FROM public.record_solo_viewing(%L, %L, %L, %L)',
    '10000000-0000-4000-8000-0000000000' || p_work, pg_temp.eps(p_work, p_episodes), gen_random_uuid()::text, p_cycle))
$$;
-- An evening of the room, confirmed by its creator.
CREATE FUNCTION pg_temp.evening(p_room text, p_work text, p_episodes text, p_there text, p_resume integer) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.ok(pg_temp.as_((SELECT right(creator_id::text, 2) FROM public.rooms WHERE name = upper(left(p_room, 1))),
    'SELECT * FROM public.confirm_watch_session(%L, %L, %L, %L, %L, %L, %L)', '40000000-0000-4000-8000-0000000000' || p_room,
    '10000000-0000-4000-8000-0000000000' || p_work, pg_temp.cycle(p_room, p_work), gen_random_uuid()::text, pg_temp.eps(p_work, p_episodes),
    ARRAY(SELECT '50000000-0000-4000-8000-00000000' || p_room || w FROM unnest(string_to_array(p_there, ' ')) w)::text, p_resume::text))
$$;
CREATE FUNCTION pg_temp.propose(p_who text, p_room text, p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.ok(pg_temp.as_(p_who, 'SELECT * FROM public.propose_title(%L, %L)',
    '40000000-0000-4000-8000-0000000000' || p_room, '10000000-0000-4000-8000-0000000000' || p_work))
$$;
CREATE FUNCTION pg_temp.entry(p_room text, p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT id::text FROM public.playlist_entries WHERE ended_at IS NULL
    AND room_id = ('40000000-0000-4000-8000-0000000000' || p_room)::uuid AND work_id = ('10000000-0000-4000-8000-0000000000' || p_work)::uuid
$$;
CREATE FUNCTION pg_temp.start(p_who text, p_room text, p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.ok(pg_temp.as_(p_who, 'SELECT * FROM public.start_title(%L, %L)', '40000000-0000-4000-8000-0000000000' || p_room, pg_temp.entry(p_room, p_work)))
$$;
CREATE FUNCTION pg_temp.stop(p_who text, p_room text, p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.ok(pg_temp.as_(p_who, 'SELECT public.stop_title(%L, %L, true)', '40000000-0000-4000-8000-0000000000' || p_room, pg_temp.entry(p_room, p_work)))
$$;

-- Dates are given as days ago, at noon UTC, so that no run changes day in between.
CREATE FUNCTION pg_temp.day(p_ago integer) RETURNS date LANGUAGE sql AS $$ SELECT (now() AT TIME ZONE 'UTC')::date - p_ago $$;
-- "4=2 5=1": episode 4 came out two days ago, episode 5 yesterday; "4=?" has no date.
CREATE FUNCTION pg_temp.out(p_work text, p_dates text) RETURNS void LANGUAGE sql AS $$
  UPDATE public.episodes e SET air_date = pg_temp.day(NULLIF(split_part(d, '=', 2), '?')::integer)
  FROM unnest(string_to_array(p_dates, ' ')) d
  WHERE e.id = ('20000000-0000-4000-8000-00000000' || p_work || lpad(split_part(d, '=', 1), 2, '0'))::uuid
$$;
CREATE FUNCTION pg_temp.add(p_work text, p_numbers text) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
  SELECT ('20000000-0000-4000-8000-00000000' || p_work || lpad(n, 2, '0'))::uuid, ('10000000-0000-4000-8000-0000000000' || p_work)::uuid, 'regular', 1, n::integer, n::integer
  FROM unnest(string_to_array(p_numbers, ' ')) n
$$;
-- Every session of a room, or everything watched alone, as if it had been then.
CREATE FUNCTION pg_temp.watched(p_where text, p_work text, p_when timestamptz) RETURNS void LANGUAGE sql AS $$
  UPDATE public.watch_sessions SET confirmed_at = p_when
  WHERE room_id::text = '40000000-0000-4000-8000-0000000000' || p_where AND work_id = ('10000000-0000-4000-8000-0000000000' || p_work)::uuid;
  UPDATE public.viewing_episode_coverage c SET recorded_at = p_when FROM public.viewings v
  WHERE v.id = c.viewing_id AND v.kind = 'solo' AND v.catch_up_target_viewing_id IS NULL
    AND v.member_id::text = '00000000-0000-4000-8000-0000000000' || p_where AND c.work_id = ('10000000-0000-4000-8000-0000000000' || p_work)::uuid
$$;
CREATE FUNCTION pg_temp.watched(p_where text, p_work text, p_ago integer) RETURNS void LANGUAGE sql AS $$
  SELECT pg_temp.watched(p_where, p_work, (pg_temp.day(p_ago) + time '12:00') AT TIME ZONE 'UTC')
$$;
CREATE FUNCTION pg_temp.list(p_who text, p_work text, p_status text) RETURNS void LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, 'SELECT public.set_library_status(%L, %L)', '10000000-0000-4000-8000-0000000000' || p_work, p_status)
$$;
-- The signals of one title: "A new 2", "alone inactive", "A -".
CREATE FUNCTION pg_temp.why(p_who text, p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg(concat_ws(' ', COALESCE(c ->> 'room_name', 'alone'), COALESCE(replace(c ->> 'signal', 'new_episodes', 'new'), '-'), c ->> 'new_episode_count'), ' | ' ORDER BY c ->> 'room_name' NULLS LAST), 'no card')
  FROM jsonb_array_elements(pg_temp.as_(p_who, 'SELECT * FROM public.list_resumes()')) c
  WHERE right(c ->> 'work_id', 2) = p_work
$$;

-- Room A follows a3 (3 episodes, airing). Phil watches it alone too.
SELECT pg_temp.propose('e1', 'a0', 'a3'), pg_temp.start('e1', 'a0', 'a3') \gset
SELECT is(pg_temp.why('e1', 'a3'), 'A -', 'a title never started there: nothing, whatever is out');
SELECT pg_temp.evening('a0', 'a3', '1 2 3', 'e1 e2', 1), pg_temp.alone('e3', 'a3', '1 2 3') \gset
SELECT is(ARRAY[pg_temp.why('e1', 'a3'), pg_temp.why('e3', 'a3')], ARRAY['A -', 'A -'], 'up to date: nothing is waiting');
SELECT pg_temp.watched('a0', 'a3', 30) \gset
SELECT is(pg_temp.why('e1', 'a3'), 'A -', 'nor a month later: nobody left it aside');

-- ---------------------------------------------------------------------------
-- 1. New episodes: the day before, the same day, the day after
-- ---------------------------------------------------------------------------

SELECT pg_temp.add('a3', '4 5'), pg_temp.watched('a0', 'a3', 5), pg_temp.watched('e3', 'a3', 5) \gset
SELECT pg_temp.out('a3', '4=6 5=5') \gset
SELECT is(pg_temp.why('e3', 'a3'), 'A - | alone -', 'out the day before the last session, or on that day: not new');
SELECT pg_temp.out('a3', '4=5 5=4') \gset
SELECT is(pg_temp.why('e3', 'a3'), 'A - | alone -', 'the next one came out on that day: nothing, though a later one is new');
SELECT pg_temp.out('a3', '4=4 5=4') \gset
SELECT is(pg_temp.why('e3', 'a3'), 'A new 2 | alone new 2', 'the day after: both, in the room and alone');
SELECT pg_temp.out('a3', '3=3') \gset
SELECT is(pg_temp.why('e3', 'a3'), 'A new 2 | alone new 2', 'an episode already seen, whose date moved, is not counted');
SELECT pg_temp.out('a3', '3=? 4=4 5=0') \gset
SELECT is(pg_temp.why('e3', 'a3'), 'A new 2 | alone new 2', 'an episode of today counts');
SELECT pg_temp.out('a3', '4=4 5=-1') \gset
SELECT is(pg_temp.why('e3', 'a3'), 'A new 1 | alone new 1', 'one put off until tomorrow does not');
SELECT pg_temp.out('a3', '4=-1 5=-2') \gset
SELECT is(pg_temp.why('e3', 'a3'), 'A - | alone -', 'nor does the next one, put off');
SELECT pg_temp.out('a3', '4=4 5=?') \gset
SELECT is(pg_temp.why('e3', 'a3'), 'A new 1 | alone new 1', 'an episode without a date is not counted');
SELECT pg_temp.out('a3', '4=? 5=4') \gset
SELECT is(pg_temp.why('e3', 'a3'), 'A - | alone -', 'and when it is the next one, nothing is said');
-- 23:30 in Quebec is already the next day in UTC.
SELECT pg_temp.out('a3', '4=4 5=3'), pg_temp.watched('e3', 'a3', (pg_temp.day(4) + time '04:30') AT TIME ZONE 'UTC') \gset
SELECT is(pg_temp.why('e3', 'a3'), 'A new 2 | alone -', 'the day is counted in UTC');
SELECT is(
  (SELECT jsonb_agg(c -> 'title_activity_at' ORDER BY c ->> 'room_name' NULLS LAST) FROM jsonb_array_elements(pg_temp.as_('e3', 'SELECT * FROM public.list_resumes()')) c WHERE right(c ->> 'work_id', 2) = 'a3'),
  jsonb_build_array((pg_temp.day(5) + time '12:00') AT TIME ZONE 'UTC', (pg_temp.day(4) + time '04:30') AT TIME ZONE 'UTC'), 'each card has the date of its own last session of the title'
);

-- They stay new for 21 days after the latest one, then the title is only left aside.
SELECT pg_temp.watched('a0', 'a3', 30), pg_temp.out('a3', '4=29 5=20') \gset
SELECT is(pg_temp.why('e1', 'a3'), 'A new 2', 'the latest came out 20 days ago: still new');
SELECT pg_temp.out('a3', '5=21') \gset
SELECT is(pg_temp.why('e1', 'a3'), 'A inactive', '21 days ago: the other signal takes over, without a number');

-- ---------------------------------------------------------------------------
-- 2. No activity: 20 and 21 days
-- ---------------------------------------------------------------------------

SELECT pg_temp.out('a3', '4=40 5=40'), pg_temp.watched('a0', 'a3', now() - interval '20 days 23 hours'), pg_temp.watched('e3', 'a3', now() - interval '21 days') \gset
SELECT is(pg_temp.why('e3', 'a3'), 'A - | alone inactive', 'less than 21 days in the room, 21 days alone');
SELECT pg_temp.watched('a0', 'a3', now() - interval '21 days'), pg_temp.watched('e3', 'a3', now() - interval '20 days 23 hours') \gset
SELECT is(pg_temp.why('e3', 'a3'), 'A inactive | alone -', 'and the reverse');
SELECT pg_temp.out('a3', '4=? 5=?') \gset
SELECT is(pg_temp.why('e1', 'a3'), 'A inactive', 'no date is needed: something waits, and nobody watched it');

-- Two rooms and alone, on the same title. Room B waits for episode 3, which has no date.
SELECT pg_temp.propose('e3', 'b0', 'a3'), pg_temp.start('e3', 'b0', 'a3'), pg_temp.evening('b0', 'a3', '1 2', 'e3', 1) \gset
SELECT pg_temp.out('a3', '4=9 5=8'), pg_temp.watched('b0', 'a3', 25), pg_temp.watched('e3', 'a3', 3) \gset
SELECT is(pg_temp.why('e3', 'a3'), 'A new 2 | B inactive | alone -', 'two rooms and alone: three answers');
-- Room B watched a1 last night, before it went back to a3.
WITH y AS (
  INSERT INTO public.collective_cycles (room_id, work_id, cycle_number) VALUES ('40000000-0000-4000-8000-0000000000b0', '10000000-0000-4000-8000-0000000000a1', 1) RETURNING id
)
INSERT INTO public.watch_sessions (cycle_id, room_id, work_id, confirmed_by_membership_id, confirmed_at, confirmation_key, request_payload_hash)
SELECT y.id, '40000000-0000-4000-8000-0000000000b0', '10000000-0000-4000-8000-0000000000a1', '50000000-0000-4000-8000-00000000b0e3', now(), 'other', repeat('0', 64) FROM y;
SELECT is(
  (SELECT concat_ws(' ', c ->> 'signal', (c ->> 'last_activity_at')::timestamptz = now()) FROM jsonb_array_elements(pg_temp.as_('e3', 'SELECT * FROM public.list_resumes()')) c WHERE c ->> 'room_name' = 'B'),
  'inactive t', 'another title last night in the room: this one is still left aside'
);

-- ---------------------------------------------------------------------------
-- 3. The caller's own list wins, for them only
-- ---------------------------------------------------------------------------

SELECT pg_temp.watched('a0', 'a3', 10), pg_temp.watched('e3', 'a3', 25) \gset
SELECT is(pg_temp.why('e3', 'a3'), 'A new 2 | B inactive | alone new 2', 'before any status');
SELECT is(
  ARRAY[pg_temp.alone('e3', 'a3', '1 2', pg_temp.cycle('a0', 'a3')), pg_temp.why('e3', 'a3')], ARRAY['ok', 'A new 2 | B inactive | alone new 2'], 'a catch-up tonight moves neither date'
);
SELECT pg_temp.as_('e1', 'SELECT * FROM public.remove_member(%L, %L)', '40000000-0000-4000-8000-0000000000a0', '50000000-0000-4000-8000-00000000a0e3') \gset
SELECT is(pg_temp.why('e3', 'a3'), 'B inactive | alone new 2', 'removed from a room: nothing of it');
INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('40000000-0000-4000-8000-0000000000a0', '00000000-0000-4000-8000-0000000000e3', 'Phil');
SELECT is(pg_temp.why('e3', 'a3'), 'A new 2 | B inactive | alone new 2', 'let in again: the room says it again, once');
SELECT pg_temp.list('e3', 'a3', 'on_hold') \gset
SELECT is(pg_temp.why('e3', 'a3'), 'A new 2 | B - | alone new 2', 'on hold: new episodes only');
SELECT pg_temp.list('e3', 'a3', 'dropped') \gset
SELECT is(
  ARRAY[pg_temp.why('e3', 'a3'), pg_temp.why('e1', 'a3'), pg_temp.why('e2', 'a3')], ARRAY['A - | B -', 'A new 2', 'A new 2'],
  'dropped: nothing, only the cards of the rooms stay, and the others in the room see no difference'
);
SELECT pg_temp.list('e2', 'a3', 'dropped'), pg_temp.list('e3', 'a3', 'watching') \gset
SELECT is(ARRAY[pg_temp.why('e3', 'a3'), pg_temp.why('e2', 'a3')], ARRAY['A new 2 | B inactive | alone new 2', 'A -'], 'the opposite: each one has their own answer');
SELECT is(
  (SELECT string_agg(s || ': ' || w, ', ' ORDER BY s) FROM (SELECT s, (SELECT pg_temp.why('e3', 'a3') FROM pg_temp.list('e3', 'a3', s)) w FROM unnest(ARRAY['completed', 'planned']) s) x),
  'completed: A new 2 | B inactive | alone new 2, planned: A new 2 | B inactive | alone new 2', 'the other statuses change nothing'
);

-- ---------------------------------------------------------------------------
-- 4. A session, a correction, a new viewing, a purge, a film
-- ---------------------------------------------------------------------------

SELECT pg_temp.evening('a0', 'a3', '4', 'e1', 4) \gset
SELECT is(pg_temp.why('e1', 'a3'), 'A -', 'a session today: the signal ends, the last episode still waits');
SELECT id::text AS last FROM public.watch_sessions WHERE room_id = '40000000-0000-4000-8000-0000000000a0' ORDER BY confirmed_at DESC LIMIT 1 \gset
UPDATE public.watch_sessions SET confirmed_at = (pg_temp.day(9) + time '12:00') AT TIME ZONE 'UTC' WHERE id = :'last';
SELECT is(pg_temp.why('e1', 'a3'), 'A new 1', 'the session of the day episode 4 came out: only the fifth is new');

-- A correction keeps the date of the session, and moves the resume point.
CREATE FUNCTION pg_temp.fix(p_session text, p_episodes text, p_revision integer) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.ok(pg_temp.as_('e1', 'SELECT * FROM public.correct_watch_session(%L, %L, %L, %L, %L)', p_session, pg_temp.eps('a3', p_episodes),
    ARRAY['50000000-0000-4000-8000-00000000a0e1']::text, p_revision::text, gen_random_uuid()::text))
$$;
SELECT is(
  ARRAY[pg_temp.fix(:'last', '4 5', 1), pg_temp.why('e1', 'a3'), pg_temp.fix(:'last', '4', 2), pg_temp.why('e1', 'a3')],
  ARRAY['ok', 'A -', 'ok', 'A new 1'], 'an episode put in, then taken out: the signal goes, and comes back'
);

-- The room starts the title again: the sessions of the earlier viewing no longer count.
UPDATE public.collective_cycles SET started_at = now() - interval '300 days', closed_at = now() WHERE id = pg_temp.cycle('a0', 'a3')::uuid;
SELECT pg_temp.watched('a0', 'a3', 240) \gset
INSERT INTO public.collective_cycles (room_id, work_id, cycle_number) VALUES ('40000000-0000-4000-8000-0000000000a0', '10000000-0000-4000-8000-0000000000a3', 2);
SELECT is(
  (SELECT concat_ws(' ', c ->> 'resume_ordinal', COALESCE(c ->> 'signal', '-'), COALESCE(c ->> 'title_activity_at', 'no date')) FROM jsonb_array_elements(pg_temp.as_('e1', 'SELECT * FROM public.list_resumes()')) c WHERE c ->> 'room_name' = 'A'),
  '1 - no date', 'a new viewing, before its first session: nothing'
);
SELECT is(ARRAY[pg_temp.evening('a0', 'a3', '1', 'e1', 1), pg_temp.why('e1', 'a3')], ARRAY['ok', 'A -'], 'and after it: nothing, eight months do not count');
UPDATE public.watch_sessions SET confirmed_at = now() - interval '22 days' WHERE cycle_id = pg_temp.cycle('a0', 'a3')::uuid;
SELECT is(pg_temp.why('e1', 'a3'), 'A inactive', '22 days later, it does');

-- Alone, the same: the latest viewing, as #53 will open.
SELECT pg_temp.watched('e3', 'a3', 240) \gset
WITH v AS (
  INSERT INTO public.viewings (kind, member_id, work_id) VALUES ('solo', '00000000-0000-4000-8000-0000000000e3', '10000000-0000-4000-8000-0000000000a3') RETURNING id, work_id
)
INSERT INTO public.viewing_episode_coverage (viewing_id, work_id, episode_id, source)
SELECT v.id, v.work_id, e::uuid, 'solo' FROM v, unnest(pg_temp.eps('a3', '1')::text[]) e;
SELECT is(pg_temp.why('e3', 'a3'), 'A inactive | B inactive | alone -', 'alone, a second viewing started today: eight months do not count either');
-- The reverse: the first viewing changed five days ago, the second 22 days ago.
UPDATE public.viewing_episode_coverage c SET recorded_at = now() - CASE WHEN v.id = (
  SELECT id FROM public.viewings WHERE kind = 'solo' AND member_id = v.member_id AND work_id = v.work_id AND catch_up_target_viewing_id IS NULL ORDER BY created_at DESC LIMIT 1
) THEN interval '22 days' ELSE interval '5 days' END
FROM public.viewings v WHERE v.id = c.viewing_id AND v.kind = 'solo' AND v.catch_up_target_viewing_id IS NULL AND v.member_id = '00000000-0000-4000-8000-0000000000e3' AND v.work_id = '10000000-0000-4000-8000-0000000000a3';
SELECT is(pg_temp.why('e3', 'a3'), 'A inactive | B inactive | alone inactive', 'only the latest viewing has a say');

SELECT pg_temp.watched('b0', 'a3', 10), pg_temp.out('a3', '3=9') \gset
SELECT is(pg_temp.why('e3', 'a3'), 'A inactive | B new 3 | alone inactive', 'before the purge');
UPDATE public.works SET title = '?', airing = NULL WHERE id = '10000000-0000-4000-8000-0000000000a3';
UPDATE public.episodes SET air_date = NULL WHERE work_id = '10000000-0000-4000-8000-0000000000a3';
SELECT is(pg_temp.why('e3', 'a3'), 'A inactive | B - | alone inactive', 'a title purged from the catalog has no date: no new episode, and nothing false');

SELECT pg_temp.alone('e3', 'a2', '1'), pg_temp.watched('e3', 'a2', 60) \gset
SELECT is(pg_temp.why('e3', 'a2'), 'no card', 'a film has nothing left to come back to');

SELECT is(
  ARRAY[pg_temp.run_as(NULL, 'SELECT * FROM public.list_resumes()') ->> 'message', pg_temp.as_('e6', 'SELECT * FROM public.list_resumes()') ->> 'message', pg_temp.as_('e4', 'SELECT * FROM public.list_resumes()')::text],
  ARRAY['permission denied for function list_resumes', 'not_authenticated', '[]'], 'nobody signed in, an anonymous sign-in, someone outside'
);

-- ---------------------------------------------------------------------------
-- 5. The titles to read again from TMDB every day
-- ---------------------------------------------------------------------------

-- b5 and b7 are over. When each one was read is on its line.
INSERT INTO public.works (id, kind, title, airing)
SELECT ('10000000-0000-4000-8000-0000000000' || w)::uuid, 'series', w, airing
FROM (VALUES ('b1', true), ('b2', true), ('b3', true), ('b4', true), ('b5', false), ('b6', true), ('b7', false), ('b8', true)) t(w, airing);
INSERT INTO public.external_mappings (entity_type, work_id, provider, external_kind, external_id, source, fetched_at, refresh_due_at)
SELECT 'work', ('10000000-0000-4000-8000-0000000000' || w)::uuid, 'tmdb', 'tv', w, 'tmdb_api', now() - ago, now() - ago + interval '150 days'
FROM (VALUES ('b1', interval '21 hours'), ('b2', interval '19 hours'), ('b3', interval '30 hours'), ('b4', interval '40 hours'), ('b5', interval '40 hours'),
  ('b6', interval '21 hours'), ('b7', interval '154 days'), ('b8', interval '50 hours')) t(w, ago);
CREATE FUNCTION pg_temp.due(p_limit integer DEFAULT 25) RETURNS text LANGUAGE sql AS $$ SELECT string_agg(external_id, ' ' ORDER BY n) FROM public.catalog_due_works(p_limit) WITH ORDINALITY d(work_id, external_kind, external_id, refresh_due_at, n) $$;
SELECT is(pg_temp.due(), 'b7', 'airing titles nobody watches are not read: only the one past its 5 months');
-- Alone: b1, b2 and b5. In a room: b3 watched, b4 started. b6: proposed only. b8: an open issue.
INSERT INTO public.viewings (kind, member_id, work_id)
SELECT 'solo', '00000000-0000-4000-8000-0000000000e4', ('10000000-0000-4000-8000-0000000000' || w)::uuid FROM unnest(ARRAY['b1', 'b2', 'b5', 'b8']) w;
INSERT INTO public.collective_cycles (room_id, work_id, cycle_number) VALUES ('40000000-0000-4000-8000-0000000000b0', '10000000-0000-4000-8000-0000000000b3', 1);
INSERT INTO public.episodes (work_id, kind, season_number, episode_number, ordinal)
SELECT ('10000000-0000-4000-8000-0000000000' || w)::uuid, 'regular', 1, 1, 1 FROM unnest(ARRAY['b4', 'b6']) w;
SELECT pg_temp.stop('e1', 'a0', 'a3'), pg_temp.propose('e1', 'a0', 'b4'), pg_temp.propose('e1', 'a0', 'b6'), pg_temp.start('e1', 'a0', 'b4') \gset
INSERT INTO public.catalog_refresh_issues (work_id, reason, refresh_due_at, purge_at)
SELECT m.work_id, 'renumbered', m.refresh_due_at, now() + interval '1 month' FROM public.external_mappings m WHERE m.external_id IN ('b7', 'b8');
SELECT is(pg_temp.due(), 'b7 b4 b3 b1 b8', 'past 5 months first, even with an open issue; then those somebody watches, the oldest read first, 20 hours after; an open issue last');
SELECT is(pg_temp.due(1), 'b7', 'airing titles never take the place of the 6-month limit');
SELECT pg_temp.stop('e1', 'a0', 'b4') \gset
SELECT is(pg_temp.due(), 'b7 b3 b1 b8', 'started and taken out without a session: no longer read');

SELECT * FROM finish();

ROLLBACK;
