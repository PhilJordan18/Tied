-- #25: the titles a person pins to watch again, as the app calls it.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(21);

-- Lina created room A; Phil and Noah are members. Zoe is in no room. Ann signed in
-- anonymously, and is a member of room A on purpose.
INSERT INTO auth.users (id, email, raw_user_meta_data)
SELECT ('00000000-0000-4000-8000-0000000000' || who)::uuid, CASE WHEN who <> 'e6' THEN who || '-pin@example.test' END, jsonb_build_object('display_name', name)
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
CREATE FUNCTION pg_temp.call(p_who text, p_function text, p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN r ? 'code' THEN r ->> 'message' ELSE COALESCE(NULLIF(r -> 0 ->> p_function, ''), 'ok') END
  FROM pg_temp.as_(p_who, 'SELECT public.%I(p_work_id => %L)', p_function, '10000000-0000-4000-8000-0000000000' || p_work) r
$$;
CREATE FUNCTION pg_temp.pin(p_who text, p_work text) RETURNS text LANGUAGE sql AS $$ SELECT pg_temp.call(p_who, 'add_rewatch_reminder', p_work) $$;
CREATE FUNCTION pg_temp.unpin(p_who text, p_work text) RETURNS text LANGUAGE sql AS $$ SELECT pg_temp.call(p_who, 'remove_rewatch_reminder', p_work) $$;
CREATE FUNCTION pg_temp.pins(p_who text, p_work text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) <> 'array' THEN r ->> 'message' ELSE COALESCE((SELECT string_agg(right(t ->> 'work_id', 2), ' ' ORDER BY n) FROM jsonb_array_elements(r) WITH ORDINALITY x(t, n)), '-') END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.list_rewatch_reminders(p_work_id => %L)', '10000000-0000-4000-8000-0000000000' || p_work) r
$$;
-- Every row of every other table, one line per table.
CREATE FUNCTION pg_temp.stored() RETURNS text LANGUAGE plpgsql AS $$
DECLARE v_table text; v_rows text; v_all text := '';
BEGIN
  FOR v_table IN SELECT c.relname FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'r' AND c.relname <> 'rewatch_reminders' ORDER BY 1 LOOP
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
-- Everything one person reads of the room, of Home, of their list and of their history.
CREATE FUNCTION pg_temp.reads(p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(q || pg_temp.as_(p_who, q)::text, E'\n' ORDER BY q) FROM (
    SELECT format('SELECT * FROM public.%s(%L)', f, '40000000-0000-4000-8000-0000000000e1')
      FROM unnest(ARRAY['list_room_members', 'list_deleted_sessions', 'get_current_title', 'list_playlist', 'list_playlist_groups', 'get_last_attendees', 'get_archive_request', 'list_invitations', 'list_join_requests']) f
    UNION ALL SELECT format('SELECT * FROM public.list_room_sessions(%L, NULL)', '40000000-0000-4000-8000-0000000000e1')
    UNION ALL SELECT format('SELECT * FROM public.%s(%L)', f, cc.id) FROM unnest(ARRAY['get_cycle_progress', 'get_cycle_resume']) f, public.collective_cycles cc
    UNION ALL SELECT format('SELECT * FROM public.list_session_corrections(%L)', s.id) FROM public.watch_sessions s
    UNION ALL SELECT unnest(ARRAY['SELECT * FROM public.list_resumes()', 'SELECT * FROM public.list_catch_ups()', 'SELECT * FROM public.list_library(NULL)', 'SELECT * FROM public.my_join_requests()', 'SELECT * FROM public.list_notifications()'])
    UNION ALL SELECT pg_temp.open_tables()
    UNION ALL SELECT format('SELECT * FROM public.get_confirmation(%L, %L)', '40000000-0000-4000-8000-0000000000e1', 's1')
  ) c(q)
$$;

-- The room watched 1 to 5 of a1 with Lina and Phil, then 6 and 7 without him. Phil has a1 in
-- his list, and watched the film alone. The first evening was corrected: Noah was there too.
-- The film is the title in progress, a4 waits, and there is a link.
SELECT pg_temp.as_('e1', 'SELECT * FROM public.confirm_watch_session(%L, %L, NULL, %L, %L, %L, 1)', '40000000-0000-4000-8000-0000000000e1', '10000000-0000-4000-8000-0000000000a1', 's1',
  pg_temp.eps('a1', '1 2 3 4 5'), '{50000000-0000-4000-8000-0000000000e1,50000000-0000-4000-8000-0000000000e3}') -> 0 ->> 'cycle_id' AS cycle \gset
SELECT pg_temp.as_('e1', 'SELECT * FROM public.confirm_watch_session(%L, %L, %L, %L, %L, %L, 6)', '40000000-0000-4000-8000-0000000000e1', '10000000-0000-4000-8000-0000000000a1', :'cycle', 's2',
  pg_temp.eps('a1', '6 7'), '{50000000-0000-4000-8000-0000000000e1}') AS missed \gset
SELECT pg_temp.as_('e3', 'SELECT public.set_library_status(%L, %L)', '10000000-0000-4000-8000-0000000000a1', 'completed'), pg_temp.alone('e3', 'p1', 'a2', '1') \gset
SELECT pg_temp.as_('e1', 'SELECT * FROM public.correct_watch_session(%L, %L, %L, 1, %L)', (SELECT id::text FROM public.watch_sessions WHERE confirmation_key = 's1'), pg_temp.eps('a1', '1 2 3 4 5'),
  '{50000000-0000-4000-8000-0000000000e1,50000000-0000-4000-8000-0000000000e2,50000000-0000-4000-8000-0000000000e3}', 'c1') AS corrected \gset
SELECT pg_temp.as_('e2', 'SELECT * FROM public.propose_title(%L, %L)', '40000000-0000-4000-8000-0000000000e1', '10000000-0000-4000-8000-0000000000a2') -> 0 ->> 'entry_id' AS film \gset
SELECT pg_temp.as_('e1', 'SELECT * FROM public.start_title(%L, %L)', '40000000-0000-4000-8000-0000000000e1', :'film') AS started,
  pg_temp.as_('e1', 'SELECT * FROM public.propose_title(%L, %L)', '40000000-0000-4000-8000-0000000000e1', '10000000-0000-4000-8000-0000000000a4') AS waiting, pg_temp.as_('e1', 'SELECT * FROM public.create_invitation(%L)', '40000000-0000-4000-8000-0000000000e1') AS link \gset
SELECT is(
  ARRAY[(SELECT count(*) FROM public.watch_session_corrections), (SELECT count(*) FROM public.playlist_entries WHERE position IS NULL), (SELECT count(*) FROM public.playlist_entries WHERE position = 1), (SELECT count(*) FROM public.invitations)],
  ARRAY[1, 1, 1, 1]::bigint[], 'the room has a correction, a title in progress, one that waits and a link'
);
SELECT is(
  ARRAY[pg_temp.alone('e2', 'p2', 'a3', '1'), pg_temp.as_('e3', 'SELECT * FROM public.list_catch_ups()') -> 0 ->> 'episode_ordinals', pg_temp.as_('e2', 'SELECT * FROM public.get_cycle_progress(%L)', :'cycle') ->> 'code'],
  ARRAY['saved', '[6, 7]', NULL], 'the scene: something to read for everyone'
);

-- ---------------------------------------------------------------------------
-- 1. Pinning, and nothing else
-- ---------------------------------------------------------------------------

SELECT string_agg(pg_temp.reads(w), '' ORDER BY w) AS reads FROM unnest(ARRAY['e1', 'e2', 'e3', 'e4']) w \gset
SELECT pg_temp.stored() AS stored \gset
SELECT is(
  ARRAY[pg_temp.reads('e1') LIKE '%"code": %', pg_temp.reads('e2') || pg_temp.reads('e3') || pg_temp.reads('e4') LIKE '%permission denied%'], ARRAY[false, false],
  'the reads compared are real ones: none is refused to the creator, and no table to the others'
);
SELECT is(
  ARRAY[pg_temp.pins('e3'), pg_temp.pin('e3', 'a2'), pg_temp.pin('e3', 'a1'), pg_temp.pin('e3', 'a1'), pg_temp.pins('e3'), pg_temp.pins('e3', 'a2'), pg_temp.pins('e3', 'a4')],
  ARRAY['-', 'ok', 'ok', 'ok', 'a1 a2', 'a2', '-'], 'pinned once, even sent twice; all of them, or one title'
);
SELECT is(pg_temp.stored(), :'stored', 'no other table has changed: no viewing, no status, no notification');
SELECT is(
  (SELECT string_agg(pg_temp.reads(w), '' ORDER BY w) FROM unnest(ARRAY['e1', 'e2', 'e3', 'e4']) w), :'reads',
  'every read of the room, of Home, of the list and of the history says the same: to the creator, a member, himself and someone outside'
);
SELECT is(
  (SELECT array_agg(DISTINCT k) FROM jsonb_array_elements(pg_temp.as_('e3', 'SELECT * FROM public.list_rewatch_reminders(NULL)')) t, jsonb_object_keys(t) k), ARRAY['work_id'], 'a title, and nothing about it'
);
SELECT is(
  ARRAY[pg_temp.unpin('e3', 'a1'), pg_temp.unpin('e3', 'a1'), pg_temp.pins('e3'), pg_temp.pin('e3', 'a1'), pg_temp.pins('e3')], ARRAY['true', 'false', 'a2', 'ok', 'a1 a2'], 'taken off, once more without an error, then put back in its place'
);
SELECT is(
  ARRAY[pg_temp.pin('e3', 'ff'), pg_temp.pin('e3', NULL), pg_temp.unpin('e3', 'ff'), pg_temp.unpin('e3', NULL), pg_temp.pins('e3', 'ff'), pg_temp.pins('e3')],
  ARRAY['work_unavailable', 'work_unavailable', 'false', 'false', '-', 'a1 a2'], 'an unknown title, or none'
);
SELECT is(pg_temp.pin('e3', 'a4'), 'ok', 'a title never seen, out of his list and without a known episode');

-- ---------------------------------------------------------------------------
-- 2. Nothing else takes a pin off
-- ---------------------------------------------------------------------------

SELECT id AS session_ FROM public.watch_sessions WHERE confirmation_key = 's2' \gset
SELECT is(
  ARRAY[
    (SELECT string_agg(DISTINCT COALESCE(pg_temp.as_('e3', 'SELECT public.set_library_status(%L, %L)', '10000000-0000-4000-8000-0000000000a1', s) ->> 'message', 'ok') || ' ' || pg_temp.pins('e3'), ', ')
      FROM unnest(ARRAY['planned', 'watching', 'on_hold', 'completed', 'dropped']) s),
    pg_temp.as_('e3', 'SELECT public.remove_from_library(%L)', '10000000-0000-4000-8000-0000000000a1') -> 0 ->> 'remove_from_library', pg_temp.pins('e3'),
    pg_temp.alone('e3', 'p3', 'a1', '1 2 3'),
    pg_temp.as_('e1', 'SELECT * FROM public.correct_watch_session(%L, %L, %L, 1, %L)', :'session_', pg_temp.eps('a1', '6 7'), '{50000000-0000-4000-8000-0000000000e1,50000000-0000-4000-8000-0000000000e3}', 'c2') ->> 'message', pg_temp.pins('e3'),
    pg_temp.as_('e1', 'SELECT * FROM public.delete_watch_session(%L, 2)', :'session_') -> 0 ->> 'resume_ordinal', pg_temp.pins('e3')],
  ARRAY['ok a1 a2 a4', 'true', 'a1 a2 a4', 'saved', NULL, 'a1 a2 a4', '6', 'a1 a2 a4'], 'a status, leaving the list, watching it again, a session corrected, then deleted'
);
UPDATE public.works SET title = '?', airing = NULL WHERE id = '10000000-0000-4000-8000-0000000000a2';
SELECT is(ARRAY[pg_temp.pins('e3'), pg_temp.unpin('e3', 'a2'), pg_temp.pins('e3')], ARRAY['a1 a2 a4', 'true', 'a1 a4'], 'a title purged from the catalog stays pinned, and can be taken off');

-- ---------------------------------------------------------------------------
-- 3. Private to the person
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.pins('e1'), pg_temp.pins('e2', 'a1'), pg_temp.pins('e4'), pg_temp.unpin('e1', 'a1'), pg_temp.pin('e1', 'a5'), pg_temp.pin('e1', 'a1'), pg_temp.unpin('e1', 'a1'), pg_temp.pins('e1'), pg_temp.pins('e3')],
  ARRAY['-', '-', '-', 'false', 'ok', 'ok', 'true', 'a5', 'a1 a4'], 'the creator of his room, a member and someone outside: each acts on their own'
);
SELECT is(
  ARRAY(SELECT DISTINCT pg_temp.run_as(w, sql) ->> 'message' FROM
    (VALUES ('00000000-0000-4000-8000-0000000000e1'::uuid), ('00000000-0000-4000-8000-0000000000e3'), (NULL)) p(w),
    (VALUES ('SELECT work_id FROM public.rewatch_reminders'), ('DELETE FROM public.rewatch_reminders'),
      ('UPDATE public.rewatch_reminders SET work_id = work_id'), ('INSERT INTO public.rewatch_reminders DEFAULT VALUES')) q(sql)),
  ARRAY['permission denied for table rewatch_reminders'], 'the table is closed: to the creator of his room, to himself and to nobody signed in'
);
SELECT is(
  ARRAY[pg_temp.pins('e6'), pg_temp.pin('e6', 'a1'), pg_temp.unpin('e6', 'a1')]
    || ARRAY(SELECT pg_temp.run_as(NULL, format('SELECT public.%s(NULL)', f)) ->> 'message' FROM unnest(ARRAY['list_rewatch_reminders', 'add_rewatch_reminder', 'remove_rewatch_reminder']) WITH ORDINALITY q(f, n) ORDER BY n),
  ARRAY['not_authenticated', 'not_authenticated', 'not_authenticated', 'permission denied for function list_rewatch_reminders', 'permission denied for function add_rewatch_reminder', 'permission denied for function remove_rewatch_reminder'],
  'an anonymous sign-in, and nobody signed in'
);
SELECT pg_temp.as_('e1', 'SELECT * FROM public.remove_member(%L, %L)', '40000000-0000-4000-8000-0000000000e1', '50000000-0000-4000-8000-0000000000e3') AS removed \gset
SELECT is(ARRAY[pg_temp.pins('e3'), pg_temp.pin('e3', 'a3'), pg_temp.pins('e3')], ARRAY['a1 a4', 'ok', 'a1 a3 a4'], 'once removed from the room, his pins are still his');
SELECT is(
  ARRAY[pg_temp.pin('e2', 'a3'), pg_temp.as_('e2', 'SELECT * FROM public.leave_room(%L, %L)', '40000000-0000-4000-8000-0000000000e1', '50000000-0000-4000-8000-0000000000e2') ->> 'message', pg_temp.pins('e2')], ARRAY['ok', NULL, 'a3'], 'nor does leaving it take one off'
);

INSERT INTO auth.users (id, email) VALUES ('00000000-0000-4000-8000-0000000000e5', 'e5-pin@example.test');
SELECT is(pg_temp.pin('e5', 'a1'), 'ok', 'a pin needs no display name');
SELECT throws_ok(
  $$ DELETE FROM public.profiles WHERE id = '00000000-0000-4000-8000-0000000000e5' $$, '23503',
  'update or delete on table "profiles" violates foreign key constraint "rewatch_reminders_member_id_fkey" on table "rewatch_reminders"',
  'an account that only has a pin is not deleted without a word'
);
-- The erasure by hand (#67) keeps the profile: it has to name the table.
UPDATE public.profiles SET display_name = NULL WHERE id = '00000000-0000-4000-8000-0000000000e3';
CREATE FUNCTION pg_temp.counts() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(right(member_id::text, 2) || ' ' || n, ', ' ORDER BY member_id) FROM (SELECT member_id, count(*) AS n FROM public.rewatch_reminders GROUP BY 1) l
$$;
SELECT is(pg_temp.counts(), 'e1 1, e2 1, e3 3, e5 1', 'taking the name off the profile leaves the pins');
DELETE FROM public.rewatch_reminders WHERE member_id = '00000000-0000-4000-8000-0000000000e3';
SELECT is(pg_temp.counts(), 'e1 1, e2 1, e5 1', 'deleted by name, they go, and nobody else''s');

SELECT * FROM finish();

ROLLBACK;
