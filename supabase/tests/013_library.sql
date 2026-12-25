-- #21: a person's own list, as the app calls it.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(28);

-- Lina created room A; Phil and Noah are members. Zoe is in no room. Ann signed in
-- anonymously, and is a member of room A on purpose.
INSERT INTO auth.users (id, email, raw_user_meta_data)
SELECT ('00000000-0000-4000-8000-0000000000' || who)::uuid, CASE WHEN who <> 'e6' THEN who || '-list@example.test' END, jsonb_build_object('display_name', name)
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

INSERT INTO public.rooms (id, name, creator_id) VALUES ('40000000-0000-4000-8000-0000000000e1', 'Room A', '00000000-0000-4000-8000-0000000000e1');
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at)
SELECT ('50000000-0000-4000-8000-0000000000' || m.who)::uuid, '40000000-0000-4000-8000-0000000000e1',
  ('00000000-0000-4000-8000-0000000000' || m.who)::uuid, m.role, m.name, '2026-01-01T18:00:00Z'
FROM (VALUES ('e1', 'creator', 'Lina'), ('e2', 'member', 'Noah'), ('e3', 'member', 'Phil'), ('e6', 'member', 'Ann')) m(who, role, name);

-- a1: 12 episodes in two seasons, and a special (99). a2: a film. a3: an announced
-- season without episodes. a4: nothing known. a5: only a specials season is empty.
INSERT INTO public.works (id, kind, title)
SELECT ('10000000-0000-4000-8000-0000000000' || w)::uuid, kind, w
FROM (VALUES ('a1', 'series'), ('a2', 'film'), ('a3', 'series'), ('a4', 'series'), ('a5', 'series')) t(w, kind);
INSERT INTO public.segments (id, work_id, season_number)
SELECT ('30000000-0000-4000-8000-00000000' || w || lpad(s::text, 2, '0'))::uuid, ('10000000-0000-4000-8000-0000000000' || w)::uuid, s
FROM (VALUES ('a1', 0), ('a1', 1), ('a1', 2), ('a3', 1), ('a3', 2), ('a5', 0), ('a5', 1)) t(w, s);
INSERT INTO public.episodes (id, work_id, segment_id, kind, season_number, episode_number, ordinal)
SELECT ('20000000-0000-4000-8000-00000000' || w || lpad(n::text, 2, '0'))::uuid, ('10000000-0000-4000-8000-0000000000' || w)::uuid,
  ('30000000-0000-4000-8000-00000000' || w || lpad(s::text, 2, '0'))::uuid, CASE s WHEN 0 THEN 'special' ELSE 'regular' END, s, n, CASE WHEN s > 0 THEN n END
FROM (
  SELECT 'a1', CASE WHEN n > 6 THEN 2 ELSE 1 END, n FROM generate_series(1, 12) n
  UNION ALL SELECT 'a3', 1, n FROM generate_series(1, 3) n
  UNION ALL SELECT 'a5', 1, n FROM generate_series(1, 3) n
  UNION ALL VALUES ('a1', 0, 99)
) t(w, s, n);
INSERT INTO public.episodes (id, work_id, kind, ordinal) VALUES ('20000000-0000-4000-8000-00000000a201', '10000000-0000-4000-8000-0000000000a2', 'film', 1);

CREATE FUNCTION pg_temp.eps(p_work text, p_episodes text) RETURNS text LANGUAGE sql AS $$
  SELECT ARRAY(SELECT '20000000-0000-4000-8000-00000000' || p_work || lpad(e, 2, '0') FROM unnest(string_to_array(p_episodes, ' ')) e)::text
$$;
CREATE FUNCTION pg_temp.alone(p_who text, p_key text, p_work text, p_episodes text, p_cycle text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN 'saved' ELSE r ->> 'message' END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.record_solo_viewing(%L, %L, %L, %L)',
    '10000000-0000-4000-8000-0000000000' || p_work, pg_temp.eps(p_work, p_episodes), p_key, p_cycle) r
$$;
CREATE FUNCTION pg_temp.put(p_who text, p_work text, p_status text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN 'ok' ELSE r ->> 'message' END
  FROM pg_temp.as_(p_who, 'SELECT public.set_library_status(p_work_id => %L, p_status => %L)', '10000000-0000-4000-8000-0000000000' || p_work, p_status) r
$$;
CREATE FUNCTION pg_temp.take(p_who text, p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(r -> 0 ->> 'remove_from_library', r ->> 'message')
  FROM pg_temp.as_(p_who, 'SELECT public.remove_from_library(p_work_id => %L)', '10000000-0000-4000-8000-0000000000' || p_work) r
$$;
-- The list in short: title status seen/known, "?" when the number is not known.
CREATE FUNCTION pg_temp.list(p_who text, p_work text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN r ? 'code' THEN r ->> 'message' ELSE COALESCE((
    SELECT string_agg(concat_ws(' ', right(t ->> 'work_id', 2), t ->> 'status', (t ->> 'seen_count') || '/' || COALESCE(t ->> 'episode_count', '?')), ', ' ORDER BY n)
    FROM jsonb_array_elements(r) WITH ORDINALITY x(t, n)), '-') END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.list_library(p_work_id => %L)', '10000000-0000-4000-8000-0000000000' || p_work) r
$$;
CREATE FUNCTION pg_temp.viewed() RETURNS text LANGUAGE sql AS $$
  SELECT md5(concat((SELECT string_agg(v::text, ',' ORDER BY id) FROM public.viewings v), (SELECT string_agg(c::text, ',' ORDER BY viewing_id, episode_id) FROM public.viewing_episode_coverage c)))
$$;

-- ---------------------------------------------------------------------------
-- 1. Adding, changing, taking out, putting back
-- ---------------------------------------------------------------------------

SELECT is(pg_temp.list('e4'), '-', 'a new list is empty');
SELECT is(
  ARRAY(SELECT pg_temp.put('e4', 'a1', s) || ' ' || pg_temp.list('e4') FROM unnest(ARRAY['planned', 'watching', 'on_hold', 'completed', 'dropped']) s),
  ARRAY['ok a1 planned 0/12', 'ok a1 watching 0/12', 'ok a1 on_hold 0/12', 'ok a1 completed 0/12', 'ok a1 dropped 0/12'],
  'the five statuses, from any to any; the title is there once'
);
SELECT is(ARRAY[pg_temp.put('e4', 'a1', 'dropped'), pg_temp.list('e4')], ARRAY['ok', 'a1 dropped 0/12'], 'the same status sent twice changes nothing');
SELECT is(
  ARRAY[pg_temp.put('e4', 'a1', 'done'), pg_temp.put('e4', 'a1', ''), pg_temp.put('e4', 'a1', NULL), pg_temp.put('e4', 'ff', 'planned'), pg_temp.put('e4', NULL, 'planned')],
  ARRAY['library_status_invalid', 'library_status_invalid', 'library_status_invalid', 'work_unavailable', 'work_unavailable'],
  'another status, or a title Tied does not know, is refused'
);
SELECT is(pg_temp.list('e4'), 'a1 dropped 0/12', 'and leaves the list as it was');

SELECT pg_temp.alone('e4', 'z1', 'a1', '1 2 3') AS saved \gset
SELECT pg_temp.viewed() AS viewed \gset
SELECT is(
  ARRAY[pg_temp.take('e4', 'a1'), pg_temp.list('e4'), pg_temp.take('e4', 'a1'), pg_temp.take('e4', 'ff')],
  ARRAY['true', '-', 'false', 'false'], 'taken out; a second time, or a title that was never there, says so'
);
SELECT is(ARRAY[pg_temp.put('e4', 'a1', 'dropped'), pg_temp.list('e4')], ARRAY['ok', 'a1 dropped 3/12'], 'put back with its status, the progress is there again');
SELECT is(pg_temp.viewed(), :'viewed', 'none of this touched a viewing');
SELECT is(
  ARRAY[pg_temp.list('e4', 'a1'), pg_temp.list('e4', 'a2'), pg_temp.list('e4', 'ff')], ARRAY['a1 dropped 3/12', '-', '-'],
  'one title: its row, or none, whether it is out of the list or unknown'
);

-- ---------------------------------------------------------------------------
-- 2. What the progress counts
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY(SELECT pg_temp.put('e3', w, 'watching') FROM unnest(ARRAY['a5', 'a4', 'a3', 'a2', 'a1']) w) || pg_temp.list('e3'),
  ARRAY['ok', 'ok', 'ok', 'ok', 'ok', 'a1 watching 0/12, a2 watching 0/1, a3 watching 0/?, a4 watching 0/?, a5 watching 0/3'],
  'the number is unknown with an empty season or no episode at all; an empty specials season does not matter'
);
SELECT is(
  ARRAY[pg_temp.alone('e3', 'p1', 'a1', '1 2 3 99'), pg_temp.alone('e3', 'p2', 'a2', '1'), pg_temp.alone('e3', 'p3', 'a3', '1 2'), pg_temp.list('e3')],
  ARRAY['saved', 'saved', 'saved', 'a1 watching 3/12, a2 watching 1/1, a3 watching 2/?, a4 watching 0/?, a5 watching 0/3'],
  'alone: a special does not count, a film does, and what was seen stays when the number is unknown'
);

SELECT pg_temp.as_('e1', 'SELECT * FROM public.confirm_watch_session(%L, %L, NULL, %L, %L, %L, 1)', '40000000-0000-4000-8000-0000000000e1', '10000000-0000-4000-8000-0000000000a1', 's1',
  pg_temp.eps('a1', '3 4 5'), '{50000000-0000-4000-8000-0000000000e1,50000000-0000-4000-8000-0000000000e3}') -> 0 ->> 'cycle_id' AS cycle \gset
SELECT is(pg_temp.list('e3', 'a1'), 'a1 watching 5/12', 'in a room too; the episode seen in both counts once');
SELECT pg_temp.as_('e1', 'SELECT * FROM public.confirm_watch_session(%L, %L, %L, %L, %L, %L, 6)', '40000000-0000-4000-8000-0000000000e1', '10000000-0000-4000-8000-0000000000a1', :'cycle', 's2',
  pg_temp.eps('a1', '6 7 8 9'), '{50000000-0000-4000-8000-0000000000e1}') AS missed \gset
SELECT is(pg_temp.list('e3', 'a1'), 'a1 watching 5/12', 'an evening of the room without him counts for nothing');
SELECT is(ARRAY[pg_temp.alone('e3', 'p4', 'a1', '6 7', :'cycle'), pg_temp.list('e3', 'a1')], ARRAY['saved', 'a1 watching 7/12'], 'a catch-up counts');

-- A second viewing alone, as #53 will open, or as recorded before #49.
WITH v AS (
  INSERT INTO public.viewings (kind, member_id, work_id) VALUES ('solo', '00000000-0000-4000-8000-0000000000e3', '10000000-0000-4000-8000-0000000000a1') RETURNING id, work_id
)
SELECT id AS second FROM v \gset
INSERT INTO public.viewing_episode_coverage (viewing_id, work_id, episode_id, source)
SELECT :'second', '10000000-0000-4000-8000-0000000000a1', unnest(pg_temp.eps('a1', '1 12')::uuid[]), 'solo';
SELECT is(pg_temp.list('e3', 'a1'), 'a1 watching 8/12', 'several viewings alone are added up, each episode once');

SELECT is(ARRAY[pg_temp.list('e1'), pg_temp.list('e2')], ARRAY['-', '-'], 'no evening, alone or in a room, puts a title in a list');
SELECT is(
  ARRAY[pg_temp.put('e3', 'a1', 'planned'), pg_temp.alone('e3', 'p5', 'a1', '4 5 6 7 8 9 10 11'), pg_temp.list('e3', 'a1')],
  ARRAY['ok', 'saved', 'a1 planned 12/12'], 'nor changes a status, even with everything seen'
);
UPDATE public.works SET title = '?', airing = NULL WHERE id = '10000000-0000-4000-8000-0000000000a1';
SELECT is(pg_temp.list('e3', 'a1'), 'a1 planned 12/12', 'a title purged from the catalog stays, with its status and progress');

-- ---------------------------------------------------------------------------
-- 3. Private to the person
-- ---------------------------------------------------------------------------

SELECT pg_temp.list('e3') AS his \gset
SELECT is(
  ARRAY[pg_temp.list('e1', 'a1'), pg_temp.list('e4', 'a2'), pg_temp.take('e1', 'a1'), pg_temp.put('e1', 'a1', 'dropped'), pg_temp.list('e1'), pg_temp.take('e1', 'a1')],
  ARRAY['-', '-', 'false', 'ok', 'a1 dropped 7/12', 'true'],
  'the creator of his room and someone outside neither read nor change it: each acts on their own'
);
SELECT is(pg_temp.list('e3'), :'his', 'his list has not moved');
SELECT is(
  ARRAY(SELECT DISTINCT pg_temp.run_as(w, sql) ->> 'message' FROM
    (VALUES ('00000000-0000-4000-8000-0000000000e1'::uuid), ('00000000-0000-4000-8000-0000000000e3'), (NULL)) p(w),
    (VALUES ('SELECT status FROM public.library_entries'), ('DELETE FROM public.library_entries'),
      ('UPDATE public.library_entries SET status = ''planned'''), ('INSERT INTO public.library_entries DEFAULT VALUES')) q(sql)),
  ARRAY['permission denied for table library_entries'], 'the table is closed: to a member of his room, to himself and to nobody signed in'
);
SELECT is(
  ARRAY[pg_temp.list('e6'), pg_temp.put('e6', 'a1', 'planned'), pg_temp.take('e6', 'a1')]
    || ARRAY(SELECT pg_temp.run_as(NULL, sql) ->> 'message' FROM (VALUES (1, 'SELECT * FROM public.list_library(NULL)'), (2, 'SELECT public.set_library_status(NULL, NULL)'), (3, 'SELECT public.remove_from_library(NULL)')) q(n, sql) ORDER BY n),
  ARRAY['not_authenticated', 'not_authenticated', 'not_authenticated', 'permission denied for function list_library', 'permission denied for function set_library_status', 'permission denied for function remove_from_library'],
  'an anonymous sign-in, and nobody signed in'
);
SELECT pg_temp.as_('e1', 'SELECT * FROM public.remove_member(%L, %L)', '40000000-0000-4000-8000-0000000000e1', '50000000-0000-4000-8000-0000000000e3') AS removed \gset
SELECT is(
  ARRAY[pg_temp.list('e3'), pg_temp.put('e3', 'a1', 'completed'), pg_temp.list('e3', 'a1')], ARRAY[:'his', 'ok', 'a1 completed 12/12'],
  'once removed from the room, his list and what he saw there are still his'
);

INSERT INTO auth.users (id, email) VALUES ('00000000-0000-4000-8000-0000000000e5', 'e5-list@example.test');
SELECT is(pg_temp.put('e5', 'a1', 'planned'), 'ok', 'a list needs no display name');
SELECT throws_ok(
  $$ DELETE FROM public.profiles WHERE id = '00000000-0000-4000-8000-0000000000e5' $$, '23503',
  'update or delete on table "profiles" violates foreign key constraint "library_entries_member_id_fkey" on table "library_entries"',
  'an account that only has a list is not deleted without a word'
);

-- The erasure by hand (#67) keeps the profile: it has to name the table.
SELECT is(pg_temp.put('e4', 'a2', 'planned'), 'ok', 'someone else has a list');
UPDATE public.profiles SET display_name = NULL WHERE id = '00000000-0000-4000-8000-0000000000e3';
SELECT is(
  (SELECT string_agg(right(member_id::text, 2) || ' ' || n, ', ' ORDER BY member_id) FROM (SELECT member_id, count(*) AS n FROM public.library_entries GROUP BY 1) l),
  'e3 5, e4 2, e5 1', 'taking the name off the profile leaves the list'
);
DELETE FROM public.library_entries WHERE member_id = '00000000-0000-4000-8000-0000000000e3';
SELECT is(
  (SELECT string_agg(right(member_id::text, 2) || ' ' || n, ', ' ORDER BY member_id) FROM (SELECT member_id, count(*) AS n FROM public.library_entries GROUP BY 1) l),
  'e4 2, e5 1', 'deleted by name, it goes, and nobody else''s'
);

SELECT * FROM finish();

ROLLBACK;
