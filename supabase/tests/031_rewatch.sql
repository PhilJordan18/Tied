-- #53: watching a title again, alone and in a room, and one's own viewings, as the app calls it.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(40);

-- Lina created room A; Phil and Noah are members. Omar created room B, where Phil is too. Zoe
-- is in no room. Ann signed in anonymously, and is a member of room A on purpose.
INSERT INTO auth.users (id, email, raw_user_meta_data)
SELECT ('00000000-0000-4000-8000-0000000000' || who)::uuid, CASE WHEN who <> 'e6' THEN who || '-again@example.test' END, jsonb_build_object('display_name', name)
FROM (VALUES ('e1', 'Lina'), ('e2', 'Noah'), ('e3', 'Phil'), ('e4', 'Zoe'), ('e5', 'Omar'), ('e6', 'Ann')) p(who, name);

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
  ('40000000-0000-4000-8000-0000000000a0', 'Room A', '00000000-0000-4000-8000-0000000000e1'), ('40000000-0000-4000-8000-0000000000b0', 'Room B', '00000000-0000-4000-8000-0000000000e5');
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at)
SELECT ('50000000-0000-4000-8000-00000000' || room || who)::uuid, ('40000000-0000-4000-8000-0000000000' || room)::uuid,
  ('00000000-0000-4000-8000-0000000000' || who)::uuid, role, name, '2026-01-01T18:00:00Z'
FROM (VALUES ('a0', 'e1', 'creator', 'Lina'), ('a0', 'e2', 'member', 'Noah'), ('a0', 'e3', 'member', 'Phil'), ('a0', 'e6', 'member', 'Ann'),
  ('b0', 'e5', 'creator', 'Omar'), ('b0', 'e3', 'member', 'Phil')) m(room, who, role, name);

-- f1: a series of four episodes and a special (99). f2: a film. f3: a series still airing, two
-- episodes known. f4: a series with no episode known. f5: a series of two episodes.
INSERT INTO public.works (id, kind, title, airing)
SELECT ('10000000-0000-4000-8000-0000000000' || w)::uuid, kind, w, airing
FROM (VALUES ('f1', 'series', false), ('f2', 'film', NULL), ('f3', 'series', true), ('f4', 'series', false), ('f5', 'series', false)) t(w, kind, airing);
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
SELECT ('20000000-0000-4000-8000-00000000' || w || lpad(n::text, 2, '0'))::uuid, ('10000000-0000-4000-8000-0000000000' || w)::uuid,
  CASE WHEN n = 99 THEN 'special' ELSE 'regular' END, CASE WHEN n = 99 THEN 0 ELSE 1 END, n, NULLIF(n, 99)
FROM (SELECT 'f1', n FROM unnest('{1,2,3,4,99}'::int[]) n UNION ALL SELECT w, n FROM unnest('{f3,f5}'::text[]) w, generate_series(1, 2) n) t(w, n);
INSERT INTO public.episodes (id, work_id, kind, ordinal) VALUES ('20000000-0000-4000-8000-00000000f201', '10000000-0000-4000-8000-0000000000f2', 'film', 1);

CREATE FUNCTION pg_temp.eps(p_work text, p_episodes text) RETURNS text LANGUAGE sql AS $$
  SELECT ARRAY(SELECT '20000000-0000-4000-8000-00000000' || p_work || lpad(e, 2, '0') FROM unnest(string_to_array(p_episodes, ' ')) e)::text
$$;
-- The numbers of a list of episodes.
CREATE FUNCTION pg_temp.nums(p_ids jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg(ltrim(right(e, 2), '0'), ' ' ORDER BY n), '-') FROM jsonb_array_elements_text(p_ids) WITH ORDINALITY x(e, n)
$$;
-- An evening alone: what its viewing has now, what it added, `again` when it was known. Or the
-- refusal. The viewing it follows, and the cycle of a catch-up, when given.
CREATE FUNCTION pg_temp.alone(p_who text, p_key text, p_work text, p_episodes text, p_after text DEFAULT NULL, p_cycle text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN format('%s, added %s%s', pg_temp.nums(r -> 0 -> 'episode_ids'), pg_temp.nums(r -> 0 -> 'added_episode_ids'), CASE WHEN (r -> 0 ->> 'already_recorded')::boolean THEN ', again' END)
    ELSE r ->> 'message' END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.record_solo_viewing(%L, %L, %L, %L, %L)', '10000000-0000-4000-8000-0000000000' || p_work, pg_temp.eps(p_work, p_episodes), p_key, p_cycle, p_after) r
$$;
-- The latest viewing alone of a person, and the open cycle of a room.
CREATE FUNCTION pg_temp.latest(p_who text, p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT id::text FROM public.viewings WHERE kind = 'solo' AND catch_up_target_viewing_id IS NULL AND right(member_id::text, 2) = p_who AND right(work_id::text, 2) = p_work ORDER BY created_at DESC LIMIT 1
$$;
CREATE FUNCTION pg_temp.cycle(p_room text, p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT id::text FROM public.collective_cycles WHERE right(room_id::text, 2) = p_room AND right(work_id::text, 2) = p_work AND closed_at IS NULL
$$;
CREATE FUNCTION pg_temp.cycles(p_room text, p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(cycle_number || CASE WHEN closed_at IS NULL THEN ' open' ELSE ' closed' END, ', ' ORDER BY cycle_number) FROM public.collective_cycles WHERE right(room_id::text, 2) = p_room AND right(work_id::text, 2) = p_work
$$;
-- An evening of a room, from where it is. Returns the session, or the refusal.
CREATE FUNCTION pg_temp.evening(p_room text, p_work text, p_episodes text, p_people text, p_by text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(r ->> 'message', r -> 0 ->> 'session_id')
  FROM pg_temp.as_(COALESCE(p_by, left(p_people, 2)), 'SELECT * FROM public.confirm_watch_session(%L, %L, %L, %L, %L, %L, %L)', '40000000-0000-4000-8000-0000000000' || p_room, '10000000-0000-4000-8000-0000000000' || p_work,
    pg_temp.cycle(p_room, p_work), gen_random_uuid()::text, pg_temp.eps(p_work, p_episodes),
    ARRAY(SELECT id FROM public.memberships WHERE right(room_id::text, 2) = p_room AND ended_at IS NULL AND right(member_id::text, 2) = ANY (string_to_array(p_people, ' ')))::text,
    COALESCE(public.get_cycle_resume_ordinal(pg_temp.cycle(p_room, p_work)::uuid), CASE WHEN pg_temp.cycle(p_room, p_work) IS NULL THEN 1 ELSE 0 END)::text) r
$$;
-- The room watches again: the number of its viewing, `again` when it was open already.
CREATE FUNCTION pg_temp.rewatch(p_who text, p_room text, p_cycle text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN (r -> 0 ->> 'cycle_number') || CASE WHEN (r -> 0 ->> 'already_started')::boolean THEN ' again' ELSE '' END ELSE split_part(r ->> 'message', ':', 1) END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.start_room_rewatch(%L, %L)', '40000000-0000-4000-8000-0000000000' || p_room, p_cycle) r
$$;
-- A person's viewings of a title, latest first: number, alone or the room and its viewing,
-- episodes, and what is missed.
CREATE FUNCTION pg_temp.mine(p_who text, p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) <> 'array' THEN r ->> 'message' ELSE COALESCE((
    SELECT string_agg(concat_ws(' ', (v ->> 'viewing_number') || ':', CASE v ->> 'kind' WHEN 'solo' THEN 'alone' ELSE COALESCE(v ->> 'room_name', 'left') || CASE WHEN v ->> 'room_id' IS NULL THEN '' ELSE '*' END END,
      '#' || (v ->> 'cycle_number'), '[' || pg_temp.nums(v -> 'episode_ids') || ']', 'missed ' || CASE WHEN jsonb_typeof(v -> 'missed_episode_ids') = 'array' THEN pg_temp.nums(v -> 'missed_episode_ids') END), ' | ' ORDER BY n)
    FROM jsonb_array_elements(r) WITH ORDINALITY x(v, n)), 'none') END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.list_viewings(%L)', '10000000-0000-4000-8000-0000000000' || p_work) r
$$;
-- Every row that existed at some moment: nothing earlier may change.
CREATE FUNCTION pg_temp.rows_of(p_viewing text) RETURNS text LANGUAGE sql AS $$
  SELECT md5(string_agg(x, chr(10) ORDER BY x)) FROM (
    SELECT v::text FROM public.viewings v WHERE v.id = p_viewing::uuid
    UNION ALL SELECT c::text FROM public.viewing_episode_coverage c WHERE c.viewing_id = p_viewing::uuid
    UNION ALL SELECT s::text FROM public.solo_recordings s WHERE s.viewing_id = p_viewing::uuid) t(x)
$$;
CREATE FUNCTION pg_temp.written() RETURNS text LANGUAGE plpgsql AS $$
DECLARE v_table text; v_rows text; v_all text := '';
BEGIN
  FOR v_table IN SELECT c.relname FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'r' ORDER BY 1 LOOP
    EXECUTE format('SELECT md5(string_agg(t::text, chr(10) ORDER BY t::text)) FROM public.%I t', v_table) INTO v_rows;
    v_all := v_all || v_table || ' ' || COALESCE(v_rows, 'empty') || E'\n';
  END LOOP;
  RETURN v_all;
END;
$$;
-- Every column of every table that the app may read, as one statement per table.
CREATE FUNCTION pg_temp.open_tables() RETURNS SETOF text LANGUAGE sql AS $$
  SELECT format('SELECT * FROM (SELECT %s FROM public.%I) t ORDER BY t::text', string_agg(quote_ident(a.attname), ', ' ORDER BY a.attnum), c.relname)
  FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
  WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'r' AND has_column_privilege('authenticated', c.oid, a.attnum, 'SELECT')
  GROUP BY c.relname
$$;

-- ---------------------------------------------------------------------------
-- 1. Alone
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.alone('e4', 'z1', 'f1', '1 2 99'), pg_temp.alone('e4', 'z2', 'f1', '3 4'), pg_temp.mine('e4', 'f1')],
  ARRAY['1 2 99, added 1 2 99', '1 2 3 4 99, added 3 4', '1: alone [1 2 3 4 99]'], 'Zoe finishes the series, and a special'
);
SELECT pg_temp.latest('e4', 'f1') AS z1 \gset
SELECT pg_temp.rows_of(:'z1') AS first_rows \gset
SELECT is(
  ARRAY[pg_temp.alone('e4', 'z3', 'f1', '1', :'z1'), pg_temp.mine('e4', 'f1')],
  ARRAY['1, added 1', '2: alone [1] | 1: alone [1 2 3 4 99]'], 'she starts again: a second viewing, from its first episode'
);
SELECT pg_temp.latest('e4', 'f1') AS z2 \gset
SELECT is(
  ARRAY[pg_temp.alone('e4', 'z3', 'f1', '1', :'z1'), pg_temp.alone('e4', 'z4', 'f1', '2', :'z1'), pg_temp.mine('e4', 'f1')],
  ARRAY['1, added 1, again', '1 2, added 2', '2: alone [1 2] | 1: alone [1 2 3 4 99]'],
  'sent again, the same answer; from another device that had not seen it, one rewatch and not two'
);
SELECT is(
  ARRAY[pg_temp.alone('e4', 'z5', 'f1', '3'), pg_temp.alone('e4', 'z1', 'f1', '1 2 99'), pg_temp.mine('e4', 'f1')],
  ARRAY['1 2 3, added 3', '1 2 3 4 99, added 1 2 99, again', '2: alone [1 2 3] | 1: alone [1 2 3 4 99]'],
  'the app already installed, which names no viewing, goes on in the rewatch; a key of before still answers'
);
SELECT is(
  ARRAY(SELECT split_part(a, ':', 1) FROM unnest(ARRAY[pg_temp.alone('e4', 'z3', 'f1', '1'), pg_temp.alone('e4', 'z3', 'f1', '1', :'z2'), pg_temp.alone('e4', 'z5', 'f1', '3', :'z1')]) a),
  array_fill('request_key_conflict'::text, ARRAY[3]), 'one key cannot be for two viewings'
);
SELECT is(
  ARRAY[pg_temp.alone('e4', 'z6', 'f1', '1', :'z2'), pg_temp.mine('e4', 'f1'), (pg_temp.rows_of(:'z1') = :'first_rows')::text],
  ARRAY['1, added 1', '3: alone [1] | 2: alone [1 2 3] | 1: alone [1 2 3 4 99]', 'true'],
  'started again before the end, a third time; the first viewing is the same, row by row'
);
SELECT is(
  ARRAY[pg_temp.alone('e4', 'y1', 'f2', '1'), pg_temp.alone('e4', 'y2', 'f2', '1', pg_temp.latest('e4', 'f2')), pg_temp.mine('e4', 'f2')],
  ARRAY['1, added 1', '1, added 1', '2: alone [1] | 1: alone [1]'], 'a film is watched again the same way'
);

-- ---------------------------------------------------------------------------
-- 2. In a room
-- ---------------------------------------------------------------------------

-- Phil misses 3 and 4, then catches up 3.
SELECT pg_temp.evening('a0', 'f1', '1 2', 'e1 e2 e3') AS a1 \gset
SELECT pg_temp.cycle('a0', 'f1') AS c1 \gset
SELECT pg_temp.written() AS before \gset
SELECT is(
  ARRAY[pg_temp.rewatch('e1', 'a0', :'c1'), pg_temp.rewatch('e2', 'a0', :'c1'), pg_temp.rewatch('e4', 'a0', :'c1'), pg_temp.rewatch('e5', 'a0', :'c1'), pg_temp.rewatch('e6', 'a0', :'c1'),
    pg_temp.rewatch('e1', 'b0', :'c1'), pg_temp.rewatch('e5', 'b0', :'c1'), pg_temp.rewatch('e1', 'a0', gen_random_uuid()::text), pg_temp.rewatch('e1', 'a0', NULL),
    pg_temp.run_as(NULL, 'SELECT * FROM public.start_room_rewatch(NULL, NULL)') ->> 'message'],
  ARRAY['episodes_left', 'room_unavailable', 'room_unavailable', 'room_unavailable', 'not_authenticated', 'room_unavailable', 'room_unavailable', 'room_unavailable', 'room_unavailable', 'permission denied for function start_room_rewatch'],
  'in the middle of a title, for anyone but the person who runs the room, or with another room''s viewing: refused'
);
SELECT is(pg_temp.written(), :'before', 'and nothing was written');
SELECT pg_temp.evening('a0', 'f1', '3 4', 'e1 e2') AS a2 \gset
SELECT is(
  ARRAY[pg_temp.alone('e3', 'p1', 'f1', '3', NULL, :'c1'), pg_temp.mine('e3', 'f1'), pg_temp.mine('e2', 'f1')],
  ARRAY['3, added 3', '1: Room A* #1 [1 2 3] missed 4', '1: Room A* #1 [1 2 3 4] missed -'], 'a catch-up is inside the viewing of the room; the gap is there while it is open'
);
-- Two deletions or corrections that leave something to watch.
SELECT is(
  ARRAY[
    pg_temp.as_('e1', 'SELECT revision FROM public.correct_watch_session(%L, %L, %L, 1, %L)', :'a2', pg_temp.eps('f1', '3'), ARRAY['50000000-0000-4000-8000-00000000a0e1', '50000000-0000-4000-8000-00000000a0e2']::text, 'k1') -> 0 ->> 'revision',
    pg_temp.rewatch('e1', 'a0', :'c1'),
    pg_temp.as_('e1', 'SELECT revision FROM public.correct_watch_session(%L, %L, %L, 2, %L)', :'a2', pg_temp.eps('f1', '3 4'), ARRAY['50000000-0000-4000-8000-00000000a0e1', '50000000-0000-4000-8000-00000000a0e2']::text, 'k2') -> 0 ->> 'revision'],
  ARRAY['2', 'episodes_left', '3'], 'corrected meanwhile, with an episode left: refused. Put back, it is finished'
);
SELECT pg_temp.evening('b0', 'f5', '1 2', 'e5 e3') AS b1 \gset
SELECT is(
  ARRAY[pg_temp.as_('e5', 'SELECT already_deleted FROM public.delete_watch_session(%L, 1)', :'b1') -> 0 ->> 'already_deleted', pg_temp.rewatch('e5', 'b0', pg_temp.cycle('b0', 'f5')), pg_temp.mine('e3', 'f5')],
  ARRAY['false', 'episodes_left', 'none'], 'deleted meanwhile: refused too, and the viewing left empty is not listed'
);
SELECT (SELECT md5(string_agg(t::text, chr(10) ORDER BY t::text)) FROM (SELECT s::text FROM public.watch_sessions s UNION ALL SELECT a::text FROM public.watch_session_attendees a UNION ALL SELECT e::text FROM public.watch_session_episodes e
  UNION ALL SELECT v::text FROM public.viewings v UNION ALL SELECT c::text FROM public.viewing_episode_coverage c) t) AS sessions \gset
SELECT is(
  ARRAY[pg_temp.rewatch('e1', 'a0', :'c1'), pg_temp.rewatch('e1', 'a0', :'c1'), pg_temp.cycles('a0', 'f1')],
  ARRAY['2', '2 again', '1 closed, 2 open'], 'finished: the room watches it again; asked twice, once'
);
SELECT is(
  (SELECT md5(string_agg(t::text, chr(10) ORDER BY t::text)) FROM (SELECT s::text FROM public.watch_sessions s UNION ALL SELECT a::text FROM public.watch_session_attendees a UNION ALL SELECT e::text FROM public.watch_session_episodes e
    UNION ALL SELECT v::text FROM public.viewings v UNION ALL SELECT c::text FROM public.viewing_episode_coverage c) t),
  :'sessions', 'no session, no viewing and no episode was touched'
);
SELECT pg_temp.cycle('a0', 'f1') AS c2 \gset
SELECT is(
  ARRAY[pg_temp.mine('e3', 'f1'), pg_temp.as_('e3', 'SELECT * FROM public.list_catch_ups()')::text, pg_temp.alone('e3', 'p2', 'f1', '4', NULL, :'c1'), pg_temp.alone('e3', 'p1', 'f1', '3', NULL, :'c1'),
    pg_temp.as_('e1', 'SELECT public.get_cycle_resume(%L) AS r', :'c2') -> 0 ->> 'r'],
  ARRAY['1: Room A* #1 [1 2 3]', '[]', 'cycle_closed: cycle ' || :'c1' || ' is closed', '3, added 3, again', '1'],
  'Phil''s gap left with the earlier viewing, his catch-up is kept, and the room is at the first episode'
);
SELECT is(
  ARRAY[pg_temp.rewatch('e1', 'a0', :'c2'), (pg_temp.evening('a0', 'f1', '1', 'e1 e2') ~ '^[0-9a-f-]{36}$')::text, pg_temp.mine('e3', 'f1'), pg_temp.mine('e2', 'f1'), pg_temp.as_('e3', 'SELECT episode_ordinals FROM public.list_catch_ups()')::text],
  ARRAY['episodes_left', 'true', '1: Room A* #1 [1 2 3]', '2: Room A* #2 [1] missed - | 1: Room A* #1 [1 2 3 4]', '[{"episode_ordinals": [1]}]'],
  'the first evening of the rewatch: it cannot be started over, and only what it has watched can be missed'
);
SELECT is(
  ARRAY[pg_temp.as_('e1', 'SELECT * FROM public.correct_watch_session(%L, %L, %L, 3, %L)', :'a2', pg_temp.eps('f1', '3'), '{50000000-0000-4000-8000-00000000a0e1}', 'k3') ->> 'message', pg_temp.as_('e1', 'SELECT * FROM public.delete_watch_session(%L, 1)', :'a1') ->> 'message'],
  ARRAY['cycle_closed', 'cycle_closed'], 'the earlier evenings are neither corrected nor deleted any more'
);
-- Up to date with a series still airing; then an episode comes out.
SELECT pg_temp.evening('a0', 'f3', '1 2', 'e1 e3') AS a3 \gset
SELECT pg_temp.cycle('a0', 'f3') AS c3 \gset
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal) VALUES ('20000000-0000-4000-8000-00000000f303', '10000000-0000-4000-8000-0000000000f3', 'regular', 1, 3, 3);
SELECT pg_temp.rewatch('e1', 'a0', :'c3') AS out_ \gset
DELETE FROM public.episodes WHERE id = '20000000-0000-4000-8000-00000000f303';
SELECT is(ARRAY[:'out_', pg_temp.rewatch('e1', 'a0', :'c3')], ARRAY['episodes_left', '2'], 'a series still airing: refused once a new episode is out, accepted when the room is up to date');
SELECT public.start_next_cycle('40000000-0000-4000-8000-0000000000a0', '10000000-0000-4000-8000-0000000000f4', '00000000-0000-4000-8000-0000000000e1') AS c4 \gset
SELECT is(pg_temp.rewatch('e1', 'a0', :'c4'), 'episodes_left', 'a title without a known episode is not finished');

-- ---------------------------------------------------------------------------
-- 3. Alone after a room, and what cannot be followed
-- ---------------------------------------------------------------------------

-- Noah saw f1 only in the room. Omar saw f5 with the room, which is still in it.
SELECT pg_temp.evening('b0', 'f5', '1', 'e5 e3') AS b2 \gset
SELECT is(
  ARRAY[pg_temp.alone('e2', 'n1', 'f1', '1'), pg_temp.mine('e2', 'f1'), pg_temp.alone('e5', 'o1', 'f5', '1'), pg_temp.mine('e5', 'f5')],
  ARRAY['1, added 1', '3: alone [1] | 2: Room A* #2 [1] missed - | 1: Room A* #1 [1 2 3 4]', '1, added 1', '2: alone [1] | 1: Room B* #1 [1] missed -'],
  'seen only in a room: alone is an ordinary recording, with a viewing of its own, whether the room''s is closed or open'
);
SELECT pg_temp.written() AS before \gset
SELECT is(
  ARRAY(SELECT pg_temp.alone(who, 'bad', work, '1', after, cycle) FROM (VALUES
    (1, 'e2', 'f1', (SELECT id::text FROM public.viewings WHERE cycle_id = :'c1' AND right(member_id::text, 2) = 'e2'), NULL),
    (2, 'e3', 'f1', (SELECT id::text FROM public.viewings WHERE catch_up_target_viewing_id IS NOT NULL), NULL),
    (3, 'e2', 'f1', :'z1', NULL), (4, 'e2', 'f1', gen_random_uuid()::text, NULL), (5, 'e4', 'f2', :'z1', NULL), (6, 'e2', 'f1', pg_temp.latest('e2', 'f1'), :'c2'), (7, 'e1', 'f1', :'z1', :'c2')) t(n, who, work, after, cycle) ORDER BY n),
  array_fill('viewing_unavailable'::text, ARRAY[7]),
  'a viewing of a room, a catch-up, someone else''s, an unknown one, another title''s, or with a catch-up: one answer'
);
SELECT is(
  ARRAY[pg_temp.as_('e2', 'SELECT * FROM public.record_solo_viewing(%L, %L, %L, NULL, %L)', '10000000-0000-4000-8000-0000000000f1', pg_temp.eps('f1', '1'), 'bad', :'z1'),
    pg_temp.as_('e2', 'SELECT * FROM public.record_solo_viewing(%L, %L, %L, NULL, %L)', '10000000-0000-4000-8000-0000000000f1', pg_temp.eps('f1', '1'), 'bad', gen_random_uuid()::text)],
  array_fill('{"code": "22023", "message": "viewing_unavailable", "detail": "", "hint": ""}'::jsonb, ARRAY[2]), 'word for word: nobody learns that a viewing exists'
);
SELECT is(pg_temp.written(), :'before', 'nothing was written');

-- ---------------------------------------------------------------------------
-- 4. One's own viewings, whatever becomes of the room
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.mine('e4', 'f3'), pg_temp.as_('e4', 'SELECT * FROM public.list_viewings(%L)', gen_random_uuid()::text)::text, pg_temp.as_('e4', 'SELECT * FROM public.list_viewings(NULL)')::text, pg_temp.mine('e6', 'f1'),
    pg_temp.run_as(NULL, 'SELECT * FROM public.list_viewings(NULL)') ->> 'message'],
  ARRAY['none', '[]', '[]', 'not_authenticated', 'permission denied for function list_viewings'], 'never seen, unknown, none, an anonymous sign-in and nobody'
);
SELECT is(
  (SELECT string_agg(who || ' ' || (SELECT count(*) || ' read, ' || count(*) FILTER (WHERE right(o.member_id::text, 2) <> who) FROM jsonb_array_elements(pg_temp.as_(who, 'SELECT viewing_id FROM public.list_viewings(%L)', '10000000-0000-4000-8000-0000000000f1')) v
    JOIN public.viewings o ON o.id = (v ->> 'viewing_id')::uuid), '; ' ORDER BY who) FROM unnest('{e1,e2,e3,e4}'::text[]) who),
  'e1 2 read, 0; e2 3 read, 0; e3 1 read, 0; e4 3 read, 0', 'nobody reads another person''s viewing'
);
SELECT is(
  (SELECT ARRAY[(v ->> 'first_recorded_at')::timestamptz = min(c.recorded_at), (v ->> 'last_recorded_at')::timestamptz = max(c.recorded_at), min(c.recorded_at) < max(c.recorded_at)]
   FROM pg_temp.as_('e3', 'SELECT * FROM public.list_viewings(%L)', '10000000-0000-4000-8000-0000000000f1') r, LATERAL (SELECT r -> 0 AS v) x,
     public.viewings p JOIN public.viewing_episode_coverage c ON c.viewing_id = p.id
   WHERE (v ->> 'viewing_id')::uuid IN (p.id, p.catch_up_target_viewing_id) GROUP BY v),
  ARRAY[true, true, true], 'the dates are those of the first and the last recording, catch-up included'
);
-- Phil is removed, then let in again, and the room has another evening with him.
SELECT pg_temp.evening('a0', 'f1', '2', 'e1 e3') AS a4 \gset
SELECT is(pg_temp.mine('e3', 'f1'), '2: Room A* #2 [2] missed 1 | 1: Room A* #1 [1 2 3]', 'Phil is in the rewatch');
SELECT pg_temp.as_('e1', 'SELECT * FROM public.remove_member(%L, %L)', '40000000-0000-4000-8000-0000000000a0', '50000000-0000-4000-8000-00000000a0e3') AS x \gset
SELECT pg_temp.as_('e3', 'SELECT * FROM public.list_viewings(%L)', '10000000-0000-4000-8000-0000000000f1') AS gone \gset
SELECT is(
  ARRAY[pg_temp.mine('e3', 'f1'), (:'gone' ~ '0000000000a0|Room A|Lina|Noah')::text],
  ARRAY['2: left #2 [2] | 1: left #1 [1 2 3]', 'false'], 'removed: both are still his, without the name of the room, its identifier, anyone''s name or a gap'
);
INSERT INTO public.memberships (id, room_id, member_id, display_name_snapshot) VALUES ('50000000-0000-4000-8000-00000000a3e3', '40000000-0000-4000-8000-0000000000a0', '00000000-0000-4000-8000-0000000000e3', 'Phil');
SELECT pg_temp.evening('a0', 'f1', '3', 'e1 e3') AS a5, pg_temp.evening('a0', 'f1', '4', 'e1') AS a6 \gset
SELECT is(
  pg_temp.mine('e3', 'f1'), '3: Room A* #2 [3] missed 4 | 2: Room A* #2 [2] | 1: Room A* #1 [1 2 3]',
  'let in again: two viewings of the same one, with its name, and a gap only since he came back'
);
-- The room is archived: its name stays, nothing is left to catch up, no rewatch.
UPDATE public.rooms SET archived_at = now() WHERE id = '40000000-0000-4000-8000-0000000000a0';
SELECT is(
  ARRAY[pg_temp.mine('e3', 'f1'), pg_temp.rewatch('e1', 'a0', :'c2'), pg_temp.rewatch('e1', 'a0', :'c1'), pg_temp.rewatch('e2', 'a0', :'c2')],
  ARRAY['3: Room A* #2 [3] | 2: Room A* #2 [2] | 1: Room A* #1 [1 2 3]', 'room_archived', 'room_archived', 'room_unavailable'], 'archived: the name stays, and it watches nothing again'
);
UPDATE public.rooms SET archived_at = NULL WHERE id = '40000000-0000-4000-8000-0000000000a0';
-- Noah leaves, and Lina hands the room over to Phil, who can then start a rewatch.
SELECT pg_temp.as_('e2', 'SELECT * FROM public.leave_room(%L, %L)', '40000000-0000-4000-8000-0000000000a0', '50000000-0000-4000-8000-00000000a0e2') AS x,
  pg_temp.as_('e1', 'SELECT * FROM public.hand_over_room(%L, %L, %L)', '40000000-0000-4000-8000-0000000000a0', '50000000-0000-4000-8000-00000000a0e1', '50000000-0000-4000-8000-00000000a3e3') AS y \gset
SELECT is(
  ARRAY[pg_temp.mine('e2', 'f1'), pg_temp.mine('e1', 'f1'), pg_temp.rewatch('e1', 'a0', :'c2'), pg_temp.rewatch('e3', 'a0', :'c2'), pg_temp.rewatch('e3', 'a0', :'c1')],
  ARRAY['3: alone [1] | 2: left #2 [1] | 1: left #1 [1 2 3 4]', '2: left #2 [1 2 3 4] | 1: left #1 [1 2 3 4]', 'room_unavailable', '3', '2 again'],
  'gone by leaving or by handing over: no name either. The new creator starts the rewatch; an old viewing named gives the one that followed it'
);
UPDATE auth.users SET banned_until = 'infinity' WHERE id = '00000000-0000-4000-8000-0000000000e3';
SELECT is(ARRAY[pg_temp.mine('e3', 'f1'), pg_temp.rewatch('e3', 'a0', :'c2')], ARRAY['not_authenticated', 'not_authenticated'], 'someone blocked reads and starts nothing');
UPDATE auth.users SET banned_until = NULL WHERE id = '00000000-0000-4000-8000-0000000000e3';

-- ---------------------------------------------------------------------------
-- 5. Home, the list, the pin
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.as_('e4', 'SELECT public.set_library_status(%L, %L)', '10000000-0000-4000-8000-0000000000f1', 'completed')::text,
    pg_temp.as_('e4', 'SELECT status, seen_count, episode_count FROM public.list_library(NULL)')::text,
    (SELECT string_agg(concat_ws(' ', right(c ->> 'work_id', 2), c ->> 'resume_ordinal'), ', ' ORDER BY c ->> 'work_id') FROM jsonb_array_elements(pg_temp.as_('e4', 'SELECT * FROM public.list_resumes()')) c)],
  ARRAY['[{"set_library_status": ""}]', '[{"status": "completed", "seen_count": 4, "episode_count": 4}]', 'f1 2'],
  'during a rewatch, the list keeps what was ever seen, and Home goes on with the latest viewing'
);
SELECT pg_temp.mine('e4', 'f1') AS viewings \gset
SELECT is(
  ARRAY[pg_temp.as_('e4', 'SELECT public.add_rewatch_reminder(%L)', '10000000-0000-4000-8000-0000000000f1') ->> 'code', (pg_temp.mine('e4', 'f1') = :'viewings')::text,
    pg_temp.alone('e4', 'z7', 'f1', '1', pg_temp.latest('e4', 'f1')), pg_temp.as_('e4', 'SELECT * FROM public.list_rewatch_reminders(NULL)') #>> '{0,work_id}'],
  ARRAY[NULL, 'true', '1, added 1', '10000000-0000-4000-8000-0000000000f1'], 'a pin opens no viewing, and a rewatch leaves the pin'
);

-- ---------------------------------------------------------------------------
-- 6. S7 of #1: someone who has seen it all attends the first evening of a room
-- ---------------------------------------------------------------------------

-- Every function that the app has, but for those that write: a new read is called too, and one
-- with an argument unknown here fails the test.
CREATE FUNCTION pg_temp.reads() RETURNS SETOF text LANGUAGE sql AS $$
  SELECT format('SELECT * FROM public.%I(%s)', p.proname, COALESCE((
    SELECT string_agg(COALESCE(CASE a.name
      WHEN 'p_room_id' THEN quote_literal('40000000-0000-4000-8000-0000000000b0')
      WHEN 'p_cycle_id' THEN quote_literal(pg_temp.cycle('b0', 'f2'))
      WHEN 'p_session_id' THEN quote_literal((SELECT id FROM public.watch_sessions WHERE cycle_id = pg_temp.cycle('b0', 'f2')::uuid))
      WHEN 'p_work_id' THEN quote_literal('10000000-0000-4000-8000-0000000000f2')
      WHEN 'p_before_session_id' THEN 'NULL' WHEN 'p_token' THEN quote_literal(current_setting('test.token'))
      WHEN 'p_key' THEN quote_literal((SELECT confirmation_key FROM public.watch_sessions WHERE cycle_id = pg_temp.cycle('b0', 'f2')::uuid))
      WHEN 'p_expected_revision' THEN '2' WHEN 'p_episode_ids' THEN quote_literal(pg_temp.eps('f2', '1'))
      WHEN 'p_attendee_membership_ids' THEN quote_literal('{50000000-0000-4000-8000-00000000b0e5}')
    END, 'UNKNOWN_' || a.name), ', ' ORDER BY a.n)
    FROM unnest(p.proargnames[1:p.pronargs]) WITH ORDINALITY a(name, n)), ''))
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND has_function_privilege('authenticated', p.oid, 'EXECUTE')
    AND p.proname <> ALL ('{set_my_display_name,create_room,create_invitation,revoke_invitation,request_to_join,answer_join_request,remove_member,leave_room,hand_over_room,close_room,request_archive,answer_archive_request,cancel_archive_request,archive_room,mark_notifications_read,start_room_rewatch,confirm_watch_session,correct_watch_session,delete_watch_session,record_solo_viewing,rate_viewing,set_library_status,remove_from_library,add_rewatch_reminder,remove_rewatch_reminder,propose_title,withdraw_title,start_title,stop_title,move_title,reorder_playlist,freeze_playlist,unfreeze_playlist}')
  UNION ALL SELECT pg_temp.open_tables()
$$;
-- What one person reads. Their own lists apart: they are about the viewing itself.
CREATE FUNCTION pg_temp.seen(p_who text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_object_agg(q, pg_temp.as_(p_who, replace(q, '%', '%%'))) FROM pg_temp.reads() q
$$;
-- Omar and Phil watch the film in room B, where it is the title in progress; another waits, and
-- there is a link. Phil had seen it alone; Omar had not. Phil was forgotten, then added.
SELECT pg_temp.as_('e5', 'SELECT * FROM public.propose_title(%L, %L)', '40000000-0000-4000-8000-0000000000b0', '10000000-0000-4000-8000-0000000000f2') -> 0 ->> 'entry_id' AS entry \gset
SELECT pg_temp.as_('e5', 'SELECT * FROM public.start_title(%L, %L)', '40000000-0000-4000-8000-0000000000b0', :'entry') AS x, pg_temp.as_('e3', 'SELECT * FROM public.propose_title(%L, %L)', '40000000-0000-4000-8000-0000000000b0', '10000000-0000-4000-8000-0000000000f3') AS y,
  pg_temp.as_('e5', 'SELECT * FROM public.create_invitation(%L)', '40000000-0000-4000-8000-0000000000b0') AS z \gset
SELECT pg_temp.as_('e5', 'SELECT public.freeze_playlist(%L, %L)', '40000000-0000-4000-8000-0000000000b0', ARRAY(SELECT id FROM public.playlist_entries WHERE room_id = '40000000-0000-4000-8000-0000000000b0' AND position IS NOT NULL ORDER BY position)::text) AS frozen \gset
SELECT set_config('test.token', :'z'::jsonb -> 0 ->> 'token', true) AS token \gset
SELECT is(ARRAY[pg_temp.alone('e3', 'seen', 'f2', '1'), pg_temp.mine('e3', 'f2')], ARRAY['1, added 1', '1: alone [1]'], 'Phil has seen the film');
SELECT pg_temp.latest('e3', 'f2') AS own \gset
SELECT pg_temp.rows_of(:'own') AS own_rows, pg_temp.evening('b0', 'f2', '1', 'e5') AS film \gset
SELECT pg_temp.as_('e5', 'SELECT * FROM public.correct_watch_session(%L, %L, %L, 1, %L)', :'film', pg_temp.eps('f2', '1'), '{50000000-0000-4000-8000-00000000b0e5,50000000-0000-4000-8000-00000000b0e3}', 'k4') AS x \gset
SELECT pg_temp.seen('e5') AS omar, pg_temp.seen('e3') AS phil \gset
SELECT is(
  ARRAY[(SELECT string_agg(r.key || r.value::text, '; ') FROM jsonb_each(:'omar'::jsonb) r WHERE r.key ~ 'UNKNOWN_' OR r.value ? 'code'),
    (SELECT string_agg(f, ', ') FROM unnest('{get_cycle_progress,get_cycle_resume,get_current_title,get_last_attendees,get_confirmation,list_room_sessions,list_room_members,list_playlist,list_playlist_groups,get_playlist_freeze,list_deleted_sessions,list_session_corrections,list_invitations,list_viewings,preview_session_correction,preview_session_deletion}'::text[]) f
      WHERE NOT EXISTS (SELECT 1 FROM jsonb_each(:'omar'::jsonb) r WHERE r.key LIKE '%public.' || f || '(%' AND jsonb_typeof(r.value) = 'array' AND r.value <> '[]'))],
  ARRAY[NULL, NULL]::text[], 'every read was called and accepted, and each one of the room had something to give'
);
SELECT is(
  ARRAY[(pg_temp.rows_of(:'own') = :'own_rows')::text, pg_temp.mine('e3', 'f2'), pg_temp.as_('e5', 'SELECT display_name, covered_episode_ids = outstanding_episode_ids AS x, outstanding_episode_ids AS o FROM public.get_cycle_progress(%L) ORDER BY display_name', pg_temp.cycle('b0', 'f2'))::text],
  ARRAY['true', '2: Room B* #1 [1] missed - | 1: alone [1]', '[{"o": [], "x": false, "display_name": "Omar"}, {"o": [], "x": false, "display_name": "Phil"}]'],
  'his earlier viewing is the same, and he has a place in the room like anyone else'
);
-- Without the earlier viewing, everything else being the same.
DELETE FROM public.viewing_episode_coverage WHERE viewing_id = :'own';
DELETE FROM public.viewings WHERE id = :'own';
SELECT is(
  (SELECT COALESCE(string_agg(o.key, ', '), 'none') FROM jsonb_each(:'omar'::jsonb) o FULL JOIN jsonb_each(pg_temp.seen('e5')) n ON n.key = o.key WHERE o.value IS DISTINCT FROM n.value),
  'none', 'the person who runs the room reads the same, word for word, whether or not Phil had seen the film'
);
SELECT is(
  (SELECT string_agg(substring(o.key from 'public\.(\w+)'), ', ' ORDER BY substring(o.key from 'public\.(\w+)')) FROM jsonb_each(:'phil'::jsonb) o FULL JOIN jsonb_each(pg_temp.seen('e3')) n ON n.key = o.key WHERE o.value IS DISTINCT FROM n.value),
  'list_viewings, viewing_episode_coverage, viewings', 'Phil himself reads the difference only in his own viewings: the comparison does see'
);

-- ---------------------------------------------------------------------------
-- 7. Rights
-- ---------------------------------------------------------------------------

SELECT is(
  (SELECT string_agg(p.oid::regprocedure::text || CASE WHEN has_function_privilege('authenticated', p.oid, 'EXECUTE') THEN ' open' ELSE ' closed' END || CASE WHEN has_function_privilege('anon', p.oid, 'EXECUTE') THEN ' ANON' ELSE '' END, ', ' ORDER BY p.oid::regprocedure::text)
   FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('start_next_cycle', 'start_room_rewatch', 'list_viewings', 'record_solo_viewing')),
  'list_viewings(uuid) open, record_solo_viewing(uuid,uuid[],text,uuid,uuid) open, start_next_cycle(uuid,uuid,uuid) closed, start_room_rewatch(uuid,uuid) open',
  'the former operation is gone, and its internal version has no grant'
);

SELECT * FROM finish();
ROLLBACK;
