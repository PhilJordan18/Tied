-- #26: a title someone dropped, on their Home and in what they can catch up.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(14);

-- Lina created room A, with Noah and Phil. Phil created room B, joined later, alone.
-- Zoe is in no room. Ann signed in anonymously, and is a member of room A on purpose.
INSERT INTO auth.users (id, email, raw_user_meta_data)
SELECT ('00000000-0000-4000-8000-0000000000' || who)::uuid, CASE WHEN who <> 'e6' THEN who || '-drop@example.test' END, jsonb_build_object('display_name', name)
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

-- What can be caught up: room, title, episodes, and "dropped".
CREATE FUNCTION pg_temp.gaps(p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) <> 'array' THEN r ->> 'message' ELSE COALESCE((
    SELECT string_agg(concat_ws(' ', upper(substr(right(c ->> 'room_id', 2), 1, 1)), right(c ->> 'work_id', 2), translate(c ->> 'episode_ordinals', '[] ', ''),
      CASE c -> 'dropped' WHEN 'true' THEN 'dropped' WHEN 'false' THEN NULL ELSE '?' END), ' | ' ORDER BY n)
    FROM jsonb_array_elements(r) WITH ORDINALITY x(c, n)), '-') END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.list_catch_ups()') r
$$;
-- The status one person gives, or NULL to take the title out of their list.
CREATE FUNCTION pg_temp.list(p_who text, p_work text, p_status text) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(CASE WHEN p_status IS NULL THEN pg_temp.as_(p_who, 'SELECT public.remove_from_library(%L)', '10000000-0000-4000-8000-0000000000' || p_work)
    ELSE pg_temp.as_(p_who, 'SELECT public.set_library_status(%L, %L)', '10000000-0000-4000-8000-0000000000' || p_work, p_status) END ->> 'message', 'ok')
$$;
-- Every column of every table that the app may read, as one statement per table.
CREATE FUNCTION pg_temp.open_tables() RETURNS SETOF text LANGUAGE sql AS $$
  SELECT format('SELECT * FROM (SELECT %s FROM public.%I) t ORDER BY t::text', string_agg(quote_ident(a.attname), ', ' ORDER BY a.attnum), c.relname)
  FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
  WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'r' AND has_column_privilege('authenticated', c.oid, a.attnum, 'SELECT')
  GROUP BY c.relname
$$;
-- Everything one person reads of room A, and of their own history.
CREATE FUNCTION pg_temp.reads(p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(q || pg_temp.as_(p_who, q)::text, E'\n' ORDER BY q) FROM (
    SELECT format(CASE WHEN f = 'list_room_sessions' THEN 'SELECT * FROM public.%s(%L, NULL)' ELSE 'SELECT * FROM public.%s(%L)' END, f, '40000000-0000-4000-8000-0000000000a0')
    FROM unnest(ARRAY['list_room_members', 'list_room_sessions', 'list_deleted_sessions', 'get_current_title', 'list_playlist', 'get_last_attendees']) f
    UNION ALL SELECT format('SELECT * FROM public.%s(%L)', f, pg_temp.cycle('a0', 'a1')) FROM unnest(ARRAY['get_cycle_progress', 'get_cycle_resume']) f
    UNION ALL SELECT pg_temp.open_tables()
  ) c(q)
$$;

-- Room A watched 1 to 9 of a1; Noah and Phil missed 6 to 9. Phil watches a1 and a3 alone too.
SELECT pg_temp.propose('e2', 'a0', 'a1'), pg_temp.start('e1', 'a0', 'a1'), pg_temp.evening('a0', 'a1', '1 2 3 4 5', 'e1 e2 e3', 1), pg_temp.evening('a0', 'a1', '6 7 8 9', 'e1', 6),
  pg_temp.alone('e3', 'a1', '1'), pg_temp.alone('e3', 'a3', '1') \gset
SELECT pg_temp.home('e1') || pg_temp.gaps('e1') || pg_temp.reads('e1') || pg_temp.as_('e1', 'SELECT * FROM public.list_resumes()') AS lina,
  pg_temp.reads('e2') || pg_temp.as_('e2', 'SELECT * FROM public.list_resumes()') || pg_temp.as_('e2', 'SELECT * FROM public.list_catch_ups()') AS noah, pg_temp.reads('e3') AS phil \gset

-- ---------------------------------------------------------------------------
-- 1. Two members, opposite statuses
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.home('e3'), pg_temp.gaps('e3'), pg_temp.home('e2'), pg_temp.gaps('e2')],
  ARRAY['alone a3 watching 2 | alone a1 watching 2 | A a1 watching 10 missed 6,7,8,9 | B', 'A a1 6,7,8,9', 'A a1 watching 10 missed 6,7,8,9', 'A a1 6,7,8,9'], 'before any status'
);
SELECT is(
  (SELECT array_agg(w) FROM unnest(ARRAY['e1', 'e2', 'e3']) w WHERE pg_temp.reads(w) LIKE '%"code": %'), NULL, 'none of the reads compared below is a refusal'
);
SELECT is(
  ARRAY[pg_temp.list('e3', 'a3', 'dropped'), pg_temp.home('e3'), pg_temp.gaps('e3')],
  ARRAY['ok', 'alone a1 watching 2 | A a1 watching 10 missed 6,7,8,9 | B', 'A a1 6,7,8,9'], 'the first card leaves, and the next one takes its place'
);
SELECT is(
  ARRAY[pg_temp.list('e3', 'a1', 'dropped'), pg_temp.home('e3'), pg_temp.gaps('e3')],
  ARRAY['ok', 'A a1 watching 10 | B', 'A a1 6,7,8,9 dropped'], 'a title of a room: its card stays, without the gap, which can still be caught up'
);
SELECT is(
  ARRAY[pg_temp.home('e1') || pg_temp.gaps('e1') || pg_temp.reads('e1') || pg_temp.as_('e1', 'SELECT * FROM public.list_resumes()') = :'lina',
    pg_temp.reads('e2') || pg_temp.as_('e2', 'SELECT * FROM public.list_resumes()') || pg_temp.as_('e2', 'SELECT * FROM public.list_catch_ups()') = :'noah', pg_temp.reads('e3') = :'phil'],
  ARRAY[true, true, true], 'nobody else reads anything different, the creator included, and his history is the same'
);
SELECT is(
  ARRAY[pg_temp.list('e2', 'a1', 'dropped'), pg_temp.list('e3', 'a1', 'watching'), pg_temp.home('e2'), pg_temp.gaps('e2'), pg_temp.home('e3'), pg_temp.gaps('e3')],
  ARRAY['ok', 'ok', 'A a1 watching 10', 'A a1 6,7,8,9 dropped', 'alone a1 watching 2 | A a1 watching 10 missed 6,7,8,9 | B', 'A a1 6,7,8,9'], 'the opposite statuses: each one has their own answer'
);
SELECT is(
  (SELECT array_agg(DISTINCT concat_ws(' / ', pg_temp.list('e3', 'a1', 'dropped'), pg_temp.home('e3'), pg_temp.list('e3', 'a1', s), pg_temp.home('e3'), pg_temp.gaps('e3')))
    FROM unnest(ARRAY['planned', 'watching', 'on_hold', 'completed', NULL]) s),
  ARRAY['ok / A a1 watching 10 | B / ok / alone a1 watching 2 | A a1 watching 10 missed 6,7,8,9 | B / A a1 6,7,8,9'], 'every other status, and none, brings all of it back'
);

-- ---------------------------------------------------------------------------
-- 2. Watched while dropped
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.list('e3', 'a1', 'dropped'), pg_temp.alone('e3', 'a1', '6 7', pg_temp.cycle('a0', 'a1')), pg_temp.gaps('e3'), pg_temp.home('e3')],
  ARRAY['ok', 'ok', 'A a1 8,9 dropped', 'A a1 watching 10 | B'], 'a catch-up is accepted, and the title is still dropped'
);
SELECT is(
  ARRAY[pg_temp.alone('e3', 'a1', '2 3'), pg_temp.home('e3'), pg_temp.as_('e3', 'SELECT status FROM public.list_library(%L)', '10000000-0000-4000-8000-0000000000a1') -> 0 ->> 'status',
    pg_temp.list('e3', 'a1', 'watching'), pg_temp.home('e3')],
  ARRAY['ok', 'A a1 watching 10 | B', 'dropped', 'ok', 'alone a1 watching 4 | A a1 watching 10 missed 8,9 | B'], 'watched again alone: off Home until the status changes, then where it was left'
);

-- ---------------------------------------------------------------------------
-- 3. A session deleted, and a room that goes on
-- ---------------------------------------------------------------------------

SELECT id AS session_ FROM public.watch_sessions ORDER BY confirmed_at DESC LIMIT 1 \gset
SELECT is(
  ARRAY[pg_temp.list('e3', 'a1', 'dropped'), pg_temp.ok(pg_temp.as_('e1', 'SELECT * FROM public.delete_watch_session(%L, 1)', :'session_')), pg_temp.home('e3'), pg_temp.gaps('e3'), pg_temp.gaps('e2')],
  ARRAY['ok', 'ok', 'A a1 watching 6 | B', '-', '-'], 'a deleted session leaves no gap, dropped or not'
);
SELECT is(
  ARRAY[pg_temp.evening('a0', 'a1', '6 7 8 9', 'e1', 6), pg_temp.evening('a0', 'a1', '10 11 12', 'e1 e2 e3', 10), pg_temp.propose('e1', 'a0', 'a2'), pg_temp.start('e1', 'a0', 'a2'),
    pg_temp.home('e3'), pg_temp.gaps('e3'), pg_temp.list('e3', 'a1', NULL), pg_temp.gaps('e3')],
  ARRAY['ok', 'ok', 'ok', 'ok', 'A a2 watching 1 | B', 'A a1 8,9 dropped', 'ok', 'A a1 8,9'],
  'the room has gone on: the gap is only in what can be caught up'
);

-- ---------------------------------------------------------------------------
-- 4. Fifty cards, and none
-- ---------------------------------------------------------------------------

-- Zoe watched one episode of 51 series.
INSERT INTO public.works (id, kind, title, airing) SELECT ('10000000-0000-4000-8000-0000000000' || n)::uuid, 'series', n, true FROM generate_series(10, 60) n;
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
SELECT ('20000000-0000-4000-8000-00000000' || n || '0' || e)::uuid, ('10000000-0000-4000-8000-0000000000' || n)::uuid, 'regular', 1, e, e FROM generate_series(10, 60) n, generate_series(1, 2) e;
SELECT count(pg_temp.alone('e4', n::text, '1')) AS watched FROM generate_series(10, 60) n \gset
CREATE FUNCTION pg_temp.shown() RETURNS text[] LANGUAGE sql AS $$
  SELECT COALESCE(array_agg(right(c ->> 'work_id', 2) ORDER BY n), '{}') FROM jsonb_array_elements(pg_temp.as_('e4', 'SELECT * FROM public.list_resumes()')) WITH ORDINALITY x(c, n)
$$;
SELECT pg_temp.shown() AS shown \gset
SELECT n AS hidden FROM generate_series(10, 60) n WHERE n::text <> ALL (:'shown'::text[]) \gset
SELECT pg_temp.list('e4', (:'shown'::text[])[1], 'dropped') AS dropped \gset
SELECT is(ARRAY[cardinality(:'shown'::text[])::text, pg_temp.shown()::text], ARRAY['50', ((:'shown'::text[])[2:] || :'hidden'::text)::text], '51 titles, the first one dropped: the 51st comes in, last');
SELECT is(
  ARRAY[(SELECT string_agg(DISTINCT pg_temp.list('e4', n::text, 'dropped'), ' ') FROM generate_series(10, 60) n), pg_temp.home('e4')], ARRAY['ok', '-'], 'everything dropped: no card at all'
);
SELECT is(
  ARRAY[pg_temp.gaps('e6'), pg_temp.home('e6'), pg_temp.run_as(NULL, 'SELECT * FROM public.list_catch_ups()') ->> 'code'], ARRAY['not_authenticated', 'not_authenticated', '42501'],
  'an anonymous sign-in and nobody are refused, as before'
);

SELECT * FROM finish();
ROLLBACK;
