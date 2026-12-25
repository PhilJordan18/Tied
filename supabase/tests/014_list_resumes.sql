-- #22: what Home offers to resume, as the app calls it.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(29);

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
-- The cards in short: room or "alone", title, state, resume point, gap, next title.
CREATE FUNCTION pg_temp.home(p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN r ? 'code' THEN r ->> 'message' ELSE COALESCE((
    SELECT string_agg(concat_ws(' ', COALESCE(c ->> 'room_name', 'alone'), right(c ->> 'work_id', 2), c ->> 'state', c ->> 'resume_ordinal',
      'missed ' || NULLIF(translate(c ->> 'missed_ordinals', '[] ', ''), ''), 'next ' || right(c ->> 'next_work_id', 2)), ' | ' ORDER BY n)
    FROM jsonb_array_elements(r) WITH ORDINALITY x(c, n)), '-') END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.list_resumes()') r
$$;

-- ---------------------------------------------------------------------------
-- 1. Rooms before any session
-- ---------------------------------------------------------------------------

SELECT is(pg_temp.home('e4'), '-', 'someone in no room, who has watched nothing');
SELECT is(pg_temp.home('e3'), 'B | A', 'rooms without a session: the latest joined first');
SELECT is(
  ARRAY[pg_temp.propose('e2', 'a0', 'a4'), pg_temp.propose('e2', 'a0', 'a1'), pg_temp.propose('e2', 'a0', 'a2'), pg_temp.home('e3')],
  ARRAY['ok', 'ok', 'ok', 'B | A next a1'], 'without a title in progress: the first one that is ready, past one without a known episode'
);
SELECT is(
  (SELECT concat_ws(' ', r -> 1 ->> 'member_count', r -> 1 ->> 'next_entry_id' = pg_temp.entry('a0', 'a1'), r -> 1 -> 'last_activity_at', r -> 1 -> 'missed_ordinals')
    FROM pg_temp.as_('e3', 'SELECT * FROM public.list_resumes()') r),
  '4 t null []', 'the people in the room now, the entry to start, and no date yet'
);
SELECT is(ARRAY[pg_temp.start('e1', 'a0', 'a1'), pg_temp.home('e3')], ARRAY['ok', 'B | A a1 watching 1'], 'a title started: its first episode, no other title, and the card does not move');

-- ---------------------------------------------------------------------------
-- 2. The latest activity first
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.evening('a0', 'a1', '1 2 3 4 5', 'e1 e2 e3', 1), pg_temp.alone('e3', 'a3', '1'), pg_temp.home('e3')],
  ARRAY['ok', 'ok', 'alone a3 watching 2 | A a1 watching 6 | B'], 'the room yesterday, alone this morning: alone first'
);
SELECT is(
  ARRAY[pg_temp.evening('a0', 'a1', '6 7 8 9', 'e1 e2', 6), pg_temp.home('e3')],
  ARRAY['ok', 'A a1 watching 10 missed 6,7,8,9 | alone a3 watching 2 | B'], 'the reverse, on an evening without him: the room comes first, at its own point, with his gap'
);
SELECT is(ARRAY[pg_temp.home('e2'), pg_temp.home('e1')], ARRAY['A a1 watching 10', 'A a1 watching 10'], 'the others see neither his gap nor what he watches alone');
SELECT is(
  ARRAY[pg_temp.alone('e3', 'a1', '8 9', pg_temp.cycle('a0', 'a1')), pg_temp.home('e3')],
  ARRAY['ok', 'A a1 watching 10 missed 6,7 | alone a3 watching 2 | B'], 'a catch-up fills the gap, and makes no card'
);
SELECT is(
  ARRAY[pg_temp.alone('e3', 'a3', '2'), pg_temp.home('e3')], ARRAY['ok', 'alone a3 watching 3 | A a1 watching 10 missed 6,7 | B'], 'alone again: first again'
);
SELECT is(
  ARRAY[pg_temp.alone('e3', 'a1', '1 99'), pg_temp.home('e3')],
  ARRAY['ok', 'alone a1 watching 2 | alone a3 watching 3 | A a1 watching 10 missed 6,7 | B'], 'the same title alone and in the room: two cards, two progresses'
);
SELECT is(
  ARRAY[pg_temp.alone('e3', 'a3', '1 2'), pg_temp.as_('e3', 'SELECT public.set_library_status(%L, ''dropped'')', '10000000-0000-4000-8000-0000000000a3') ->> 'message',
    pg_temp.propose('e3', 'b0', 'a3'), pg_temp.home('e3')],
  ARRAY['ok', NULL, 'ok', 'alone a1 watching 2 | alone a3 watching 3 | A a1 watching 10 missed 6,7 | B next a3'], 'episodes already seen, a list or a playlist move nothing'
);
SELECT is(
  (SELECT string_agg((c ->> 'last_activity_at')::timestamptz::text, ' ' ORDER BY n) FROM jsonb_array_elements(pg_temp.as_('e3', 'SELECT * FROM public.list_resumes()')) WITH ORDINALITY x(c, n) WHERE n > 1),
  (SELECT max(c.recorded_at) FROM public.viewing_episode_coverage c JOIN public.viewings v ON v.id = c.viewing_id WHERE v.kind = 'solo' AND c.episode_id::text LIKE '%a302')::text
    || ' ' || (SELECT max(confirmed_at) FROM public.watch_sessions)::text,
  'the dates: the latest episode added, the latest session confirmed'
);

-- ---------------------------------------------------------------------------
-- 3. Titles finished, up to date, unknown
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.evening('a0', 'a1', '10 11 12', 'e1 e2 e3', 10), pg_temp.home('e2')], ARRAY['ok', 'A a1 finished next a2'], 'a title finished stays, with the next one to start'
);
SELECT is(
  ARRAY[pg_temp.start('e3', 'b0', 'a3'), pg_temp.evening('b0', 'a3', '1 2 3', 'e3', 1), pg_temp.home('e3')],
  ARRAY['ok', 'ok', 'B a3 up_to_date | A a1 finished missed 6,7 next a2 | alone a1 watching 2 | alone a3 watching 3'], 'up to date with a series still airing, and nothing else to start'
);
SELECT is(
  ARRAY[pg_temp.alone('e3', 'a3', '3'), pg_temp.home('e3')], ARRAY['ok', 'B a3 up_to_date | A a1 finished missed 6,7 next a2 | alone a1 watching 2'], 'alone, a title without a next episode leaves'
);
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
VALUES ('20000000-0000-4000-8000-00000000a304', '10000000-0000-4000-8000-0000000000a3', 'regular', 1, 4, 4);
SELECT is(pg_temp.home('e3'), 'alone a3 watching 4 | B a3 watching 4 | A a1 finished missed 6,7 next a2 | alone a1 watching 2', 'and comes back with a new episode');
SELECT is(
  ARRAY[pg_temp.stop('e1', 'a0', 'a1'), pg_temp.home('e2'), pg_temp.start('e1', 'a0', 'a4'), pg_temp.home('e2')],
  ARRAY['ok', 'A next a2', 'ok', 'A a4 watching'], 'the title ended: the next one, no gap; then one without a known episode: no point, and still the one in progress'
);
SELECT is(
  ARRAY[pg_temp.stop('e1', 'a0', 'a4'), pg_temp.start('e1', 'a0', 'a2'), pg_temp.home('e2'), pg_temp.evening('a0', 'a2', '1', 'e1', 1), pg_temp.home('e2')],
  ARRAY['ok', 'ok', 'A a2 watching 1', 'ok', 'A a2 finished missed 1'], 'a film, before and after'
);
UPDATE public.works SET title = '?', airing = NULL WHERE id = '10000000-0000-4000-8000-0000000000a3';
SELECT is(pg_temp.home('e3'), 'A a2 finished missed 1 | alone a3 watching 4 | B a3 watching 4 | alone a1 watching 2', 'a title purged from the catalog keeps its card');

UPDATE public.collective_cycles SET closed_at = clock_timestamp() WHERE id = pg_temp.cycle('a0', 'a2')::uuid;
SELECT is(pg_temp.home('e2'), 'A a2 finished', 'a viewing that is closed cannot be caught up: no gap');

-- A second viewing alone, as #53 will open.
WITH v AS (
  INSERT INTO public.viewings (kind, member_id, work_id) VALUES ('solo', '00000000-0000-4000-8000-0000000000e3', '10000000-0000-4000-8000-0000000000a1') RETURNING id, work_id
)
INSERT INTO public.viewing_episode_coverage (viewing_id, work_id, episode_id, source)
SELECT v.id, v.work_id, e::uuid, 'solo' FROM v, unnest(pg_temp.eps('a1', '1 2 3')::text[]) e;
SELECT is(pg_temp.home('e3'), 'alone a1 watching 4 | A a2 finished | alone a3 watching 4 | B a3 watching 4', 'two viewings alone: the latest one, once');

-- ---------------------------------------------------------------------------
-- 4. Who sees what
-- ---------------------------------------------------------------------------

SELECT is(ARRAY[pg_temp.home('e4'), pg_temp.home('e1')], ARRAY['-', 'A a2 finished'], 'someone outside sees nothing; the creator sees their room only');
SELECT is(
  ARRAY[pg_temp.home('e6'), pg_temp.run_as(NULL, 'SELECT * FROM public.list_resumes()') ->> 'message'],
  ARRAY['not_authenticated', 'permission denied for function list_resumes'], 'an anonymous sign-in, a member of the room on purpose, and nobody signed in'
);
SELECT pg_temp.as_('e1', 'SELECT * FROM public.remove_member(%L, %L)', '40000000-0000-4000-8000-0000000000a0', '50000000-0000-4000-8000-00000000a0e3') AS removed \gset
SELECT is(
  ARRAY[pg_temp.home('e3'), (pg_temp.as_('e3', 'SELECT * FROM public.list_resumes()')::text ~ '40000000-0000-4000-8000-0000000000a0')::text],
  ARRAY['alone a1 watching 4 | alone a3 watching 4 | B a3 watching 4', 'false'], 'removed: nothing of the room, and what they watch alone stays'
);
INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('40000000-0000-4000-8000-0000000000a0', '00000000-0000-4000-8000-0000000000e3', 'Phil');
SELECT is(
  ARRAY[pg_temp.home('e3'), pg_temp.as_('e3', 'SELECT * FROM public.list_resumes()') -> 1 ->> 'member_count'],
  ARRAY['alone a1 watching 4 | A a2 finished | alone a3 watching 4 | B a3 watching 4', '4'], 'let in again: the room is back, once, and they count once'
);
UPDATE public.rooms SET archived_at = clock_timestamp() WHERE name = 'A';
SELECT is(ARRAY[pg_temp.home('e3'), pg_temp.home('e1')], ARRAY['alone a1 watching 4 | alone a3 watching 4 | B a3 watching 4', '-'], 'an archived room is not to resume');

-- ---------------------------------------------------------------------------
-- 5. The limit, and equal dates
-- ---------------------------------------------------------------------------

-- 60 titles watched alone, after everything else: on their own they fill the 50 cards.
INSERT INTO public.works (id, kind, title) SELECT ('10000000-0000-4000-8000-0000000001' || lpad(n::text, 2, '0'))::uuid, 'series', 'many' FROM generate_series(1, 60) n;
INSERT INTO public.episodes (work_id, kind, season_number, episode_number, ordinal)
SELECT w.id, 'regular', 1, n, n FROM public.works w, generate_series(1, 2) n WHERE w.title = 'many';
INSERT INTO public.viewings (kind, member_id, work_id) SELECT 'solo', '00000000-0000-4000-8000-0000000000e3', id FROM public.works WHERE title = 'many';
INSERT INTO public.viewing_episode_coverage (viewing_id, work_id, episode_id, source, recorded_at)
SELECT v.id, v.work_id, e.id, 'solo', '2100-01-01' FROM public.viewings v JOIN public.works w ON w.id = v.work_id JOIN public.episodes e ON e.work_id = w.id AND e.ordinal = 1 WHERE w.title = 'many';
UPDATE public.rooms SET archived_at = NULL WHERE name = 'A';
SELECT is(
  (SELECT concat_ws(' ', count(*) FILTER (WHERE c ->> 'room_id' IS NULL), string_agg(c ->> 'room_name' || ' ' || n, ' ' ORDER BY n), min(right(c ->> 'work_id', 2)) FILTER (WHERE n = 1), max(right(c ->> 'work_id', 2)) FILTER (WHERE n = 50))
    FROM jsonb_array_elements(pg_temp.as_('e3', 'SELECT * FROM public.list_resumes()')) WITH ORDINALITY x(c, n)),
  '50 A 51 B 52 01 50', '50 cards alone at most, in a fixed order when the dates are equal, and no room is lost'
);
UPDATE public.watch_sessions SET confirmed_at = '2100-01-01' WHERE room_id = '40000000-0000-4000-8000-0000000000b0';
SELECT is(pg_temp.as_('e3', 'SELECT * FROM public.list_resumes()') -> 0 ->> 'room_name', 'B', 'on the same date, the room comes first');

SELECT * FROM finish();

ROLLBACK;
