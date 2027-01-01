-- #59: a member leaves a room, and what they keep.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(36);

-- Lina created room A; Noah and Phil are members. Omar created room B. Max asks to join
-- room A. Zoe is in no room. Ann signed in anonymously. Bob is blocked, a member of A.
INSERT INTO auth.users (id, email, raw_user_meta_data, banned_until)
SELECT ('00000000-0000-4000-8000-0000000000' || who)::uuid, CASE WHEN who <> '66' THEN who || '-leave@example.test' END,
  jsonb_build_object('display_name', name), CASE WHEN who = '67' THEN 'infinity'::timestamptz END
FROM (VALUES ('61', 'Lina'), ('62', 'Noah'), ('63', 'Phil'), ('64', 'Zoe'), ('65', 'Omar'), ('66', 'Ann'), ('67', 'Bob'), ('68', 'Max')) p(who, name);

-- Runs one statement as a person, or without a session when the ID is NULL.
-- Returns the rows, or the whole error as the API would give it.
CREATE FUNCTION pg_temp.run_as(p_person uuid, p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_rows jsonb;
  v_code text; v_message text; v_detail text; v_hint text;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN p_person IS NULL THEN '' ELSE
    jsonb_build_object('sub', p_person, 'role', 'authenticated', 'is_anonymous', p_person = '00000000-0000-4000-8000-000000000066')::text END, true);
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
CREATE FUNCTION pg_temp.refusal(p_message text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('code', '42501', 'message', p_message, 'detail', '', 'hint', '')
$$;

-- One person's call, by the last two digits of their ID.
CREATE FUNCTION pg_temp.as_(p_who text, p_sql text, VARIADIC p_args text[] DEFAULT '{}') RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.run_as(('00000000-0000-4000-8000-0000000000' || p_who)::uuid, format(p_sql, VARIADIC p_args))
$$;
CREATE FUNCTION pg_temp.err(p_code text, p_message text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('code', p_code, 'message', p_message, 'detail', '', 'hint', '')
$$;
CREATE FUNCTION pg_temp.new_link(p_who text, p_room text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, 'SELECT * FROM public.create_invitation(%L)', p_room) -> 0 ->> 'token'
$$;
CREATE FUNCTION pg_temp.ask(p_who text, p_token text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, 'SELECT * FROM public.request_to_join(%L)', p_token)
$$;
CREATE FUNCTION pg_temp.waiting(p_who text, p_room text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array'
    THEN (SELECT COALESCE(jsonb_agg(q ->> 'display_name'), '[]') FROM jsonb_array_elements(r) q) ELSE r END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.list_join_requests(%L)', p_room) r
$$;
CREATE FUNCTION pg_temp.answer(p_who text, p_request text, p_accept text, p_name text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, 'SELECT * FROM public.answer_join_request(%L, %L, %L)', p_request, p_accept, p_name)
$$;
CREATE FUNCTION pg_temp.remove(p_who text, p_room text, p_membership text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, 'SELECT * FROM public.remove_member(%L, %L)', p_room, p_membership)
$$;
CREATE FUNCTION pg_temp.leave(p_who text, p_room text, p_membership text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, 'SELECT * FROM public.leave_room(%L, %L)', p_room, p_membership)
$$;
CREATE FUNCTION pg_temp.links(p_room text) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(CASE WHEN revoked_at IS NULL THEN 'live' ELSE 'ended' END, ' ' ORDER BY created_at)
  FROM public.invitations WHERE room_id = p_room::uuid
$$;

-- Every table and room function, read by one person: number of rows, or the refusal.
CREATE FUNCTION pg_temp.seen(p_who text, p_room text, p_cycle text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_object_agg(s.name, CASE WHEN jsonb_typeof(r) = 'array' THEN to_jsonb(jsonb_array_length(r)) ELSE r -> 'message' END)
  FROM (
    SELECT c.relname::text, format('SELECT 1 AS one FROM public.%I', c.relname)
    FROM pg_catalog.pg_class c
    WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')
      AND c.relname NOT IN ('works', 'segments', 'episodes', 'editorial_relations')
    UNION ALL VALUES
      ('members()', format('SELECT * FROM public.list_room_members(%L)', p_room)),
      ('progress()', format('SELECT * FROM public.get_cycle_progress(%L)', p_cycle)),
      ('resume()', format('SELECT public.get_cycle_resume(%L)', p_cycle)),
      ('last()', format('SELECT * FROM public.get_last_attendees(%L)', p_room)),
      ('playlist()', format('SELECT * FROM public.list_playlist(%L)', p_room)),
      ('propose()', format('SELECT * FROM public.propose_title(%L, %L)', p_room, '99999999-0000-4000-8000-000000000000')),
      ('withdraw()', format('SELECT public.withdraw_title(%L, %L)', p_room, '99999999-0000-4000-8000-000000000000')),
      ('history()', format('SELECT * FROM public.list_room_sessions(%L, NULL)', p_room)),
      ('current()', format('SELECT * FROM public.get_current_title(%L)', p_room)),
      ('start()', format('SELECT * FROM public.start_title(%L, %L)', p_room, '99999999-0000-4000-8000-000000000000')),
      ('stop()', format('SELECT public.stop_title(%L, %L, true)', p_room, '99999999-0000-4000-8000-000000000000')),
      ('move()', format('SELECT public.move_title(%L, %L, NULL)', p_room, '99999999-0000-4000-8000-000000000000')),
      ('links()', format('SELECT * FROM public.list_invitations(%L)', p_room)),
      ('new link()', format('SELECT * FROM public.create_invitation(%L)', p_room)),
      ('requests()', format('SELECT * FROM public.list_join_requests(%L)', p_room)),
      ('cycle()', format('SELECT * FROM public.start_room_rewatch(%L, %L)', p_room, p_cycle)),
      ('confirm()', format('SELECT public.confirm_watch_session(%L, %L, %L, %L, ARRAY[%L]::uuid[], %L, 0)', p_room, '10000000-0000-4000-8000-000000000061', p_cycle, 's1', '20000000-0000-4000-8000-000000000061', '{}')),
      ('someone else leaves()', format('SELECT * FROM public.leave_room(%L, %L)', p_room, '50000000-0000-4000-8000-000000000061')),
      ('saved?()', format('SELECT public.get_confirmation(%L, %L)', p_room, 's1')),
      ('remove()', format('SELECT * FROM public.remove_member(%L, %L)', p_room, '50000000-0000-4000-8000-000000000062')),
      ('catch-up()', format('SELECT public.record_solo_viewing(%L, ARRAY[%L]::uuid[], %L, %L)', '10000000-0000-4000-8000-000000000061', '20000000-0000-4000-8000-000000000061', 'w', p_cycle))
  ) s(name, sql), LATERAL pg_temp.as_(p_who, replace(s.sql, '%', '%%')) r
$$;

-- Everything a person reads of their own, whatever the room says.
CREATE FUNCTION pg_temp.own(p_who text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_array(
    pg_temp.as_(p_who, 'SELECT id, display_name FROM public.profiles'),
    pg_temp.as_(p_who, 'SELECT id, room_id, member_id, role, display_name_snapshot, started_at FROM public.memberships ORDER BY id'),
    pg_temp.as_(p_who, 'SELECT id, kind, member_id, work_id, room_id, cycle_id, membership_id, catch_up_target_viewing_id, created_at FROM public.viewings ORDER BY id'),
    pg_temp.as_(p_who, 'SELECT viewing_id, work_id, episode_id, source, recorded_at FROM public.viewing_episode_coverage ORDER BY 1, 3'),
    pg_temp.as_(p_who, 'SELECT * FROM public.list_library(NULL)'),
    pg_temp.as_(p_who, 'SELECT * FROM public.my_join_requests()'))
$$;
-- What the people who stay see, names included.
CREATE FUNCTION pg_temp.room(p_who text, p_room text, p_cycle text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_array(
    pg_temp.as_(p_who, 'SELECT session_id, work_id, cycle_id, cycle_number, confirmed_at, episode_ordinals, attended, other_attendee_names FROM public.list_room_sessions(%L, NULL)', p_room),
    pg_temp.as_(p_who, 'SELECT * FROM public.list_playlist(%L)', p_room),
    pg_temp.as_(p_who, 'SELECT * FROM public.get_current_title(%L)', p_room),
    pg_temp.as_(p_who, 'SELECT public.get_cycle_resume(%L)', p_cycle),
    pg_temp.as_(p_who, 'SELECT display_name_snapshot FROM public.watch_session_attendees ORDER BY 1'))
$$;
CREATE FUNCTION pg_temp.watch(p_room text, p_cycle text, p_episode integer, p_with text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.as_('61', 'SELECT * FROM public.confirm_watch_session(%L, %L, %L, %L, ARRAY[%L]::uuid[], %L, %L)',
    p_room, '10000000-0000-4000-8000-000000000061', p_cycle, 's' || p_episode, '20000000-0000-4000-8000-00000000006' || p_episode, p_with, p_episode::text)
$$;
-- The row leave_room and remove_member return, then the reason.
CREATE FUNCTION pg_temp.end_of(p_membership text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_array(jsonb_build_object('membership_id', id, 'ended_at', ended_at)) || to_jsonb(end_reason) FROM public.memberships WHERE id = p_membership::uuid
$$;

INSERT INTO public.rooms (id, name, creator_id) VALUES
  ('40000000-0000-4000-8000-000000000061', 'Room A', '00000000-0000-4000-8000-000000000061'),
  ('40000000-0000-4000-8000-000000000065', 'Room B', '00000000-0000-4000-8000-000000000065');
\set ra 40000000-0000-4000-8000-000000000061
\set rb 40000000-0000-4000-8000-000000000065
\set lina 50000000-0000-4000-8000-000000000061
\set noah 50000000-0000-4000-8000-000000000062
\set phil 50000000-0000-4000-8000-000000000063
\set omar 50000000-0000-4000-8000-000000000065
\set bob 50000000-0000-4000-8000-000000000067
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at) VALUES
  (:'lina', :'ra', '00000000-0000-4000-8000-000000000061', 'creator', 'Lina', '2026-01-01'),
  (:'noah', :'ra', '00000000-0000-4000-8000-000000000062', 'member', 'Noah', '2026-01-01'),
  (:'phil', :'ra', '00000000-0000-4000-8000-000000000063', 'member', 'Phil', '2026-01-01'),
  (:'bob', :'ra', '00000000-0000-4000-8000-000000000067', 'member', 'Bob', '2026-01-01'),
  (:'omar', :'rb', '00000000-0000-4000-8000-000000000065', 'creator', 'Omar', '2026-01-01');
INSERT INTO public.works (id, kind, title, airing) VALUES
  ('10000000-0000-4000-8000-000000000061', 'series', 'Series', false), ('10000000-0000-4000-8000-000000000062', 'film', 'Film', NULL);
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
SELECT ('20000000-0000-4000-8000-00000000006' || n)::uuid, '10000000-0000-4000-8000-000000000061'::uuid, 'regular', 1, n, n FROM generate_series(1, 4) n
UNION ALL SELECT '20000000-0000-4000-8000-000000000069'::uuid, '10000000-0000-4000-8000-000000000062'::uuid, 'film', NULL, NULL, 1;

SELECT pg_temp.as_('61', 'SELECT * FROM public.propose_title(%L, %L)', :'ra', '10000000-0000-4000-8000-000000000061') -> 0 ->> 'entry_id' AS entry \gset
SELECT pg_temp.as_('61', 'SELECT * FROM public.start_title(%L, %L)', :'ra', :'entry') AS started \gset
SELECT pg_temp.as_('63', 'SELECT * FROM public.propose_title(%L, %L)', :'ra', '10000000-0000-4000-8000-000000000062') AS proposed \gset
SELECT public.start_next_cycle(:'ra', '10000000-0000-4000-8000-000000000061', '00000000-0000-4000-8000-000000000061') AS cycle \gset
SELECT pg_temp.watch(:'ra', :'cycle', 1, format('{%s,%s,%s}', :'lina', :'noah', :'phil')) AS evening \gset
SELECT pg_temp.as_(who, 'SELECT * FROM public.record_solo_viewing(%L, ARRAY[%L]::uuid[], %L)', '10000000-0000-4000-8000-000000000061', '20000000-0000-4000-8000-000000000064', 'solo')
FROM unnest(ARRAY['62', '63']) who \g /dev/null
SELECT pg_temp.as_('63', 'SELECT public.set_library_status(%L, %L)', '10000000-0000-4000-8000-000000000061', 'watching') AS listed \gset
SELECT pg_temp.new_link('61', :'ra') AS la \gset
SELECT pg_temp.ask('68', :'la') -> 0 ->> 'state' AS asked \gset

-- ---------------------------------------------------------------------------
-- 1. Who can leave what
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[
    pg_temp.leave('62', :'ra', :'phil'), pg_temp.leave('61', :'ra', :'phil'), pg_temp.leave('64', :'ra', :'phil'), pg_temp.leave('65', :'ra', :'phil'),
    pg_temp.leave('63', :'rb', :'phil'), pg_temp.leave('63', :'ra', :'omar'), pg_temp.leave('63', gen_random_uuid()::text, :'phil'),
    pg_temp.leave('63', :'ra', gen_random_uuid()::text), pg_temp.leave('63', :'ra', NULL), pg_temp.leave('63', NULL, :'phil')
  ],
  array_fill(pg_temp.err('42501', 'room_unavailable'), ARRAY[10]),
  'the membership of someone else, by the creator too, another room, an unknown one and none get one answer'
);
SELECT is(
  ARRAY[pg_temp.leave('66', :'ra', :'phil') ->> 'message', pg_temp.leave('67', :'ra', :'bob') ->> 'message', pg_temp.run_as(NULL, 'SELECT * FROM public.leave_room(NULL, NULL)') ->> 'code'],
  ARRAY['not_authenticated', 'not_authenticated', '42501'],
  'an anonymous sign-in, someone blocked and nobody are refused'
);
SELECT is(
  ARRAY[pg_temp.leave('61', :'ra', :'lina'), pg_temp.leave('65', :'rb', :'omar')],
  array_fill(pg_temp.err('23514', 'creator_cannot_leave'), ARRAY[2]),
  'the creator cannot leave, alone in the room or not'
);
CREATE FUNCTION pg_temp.fail() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'midway'; END $$;
GRANT EXECUTE ON FUNCTION pg_temp.fail() TO PUBLIC;
CREATE TRIGGER fail_trg AFTER UPDATE ON public.memberships FOR EACH ROW EXECUTE FUNCTION pg_temp.fail();
SELECT is(pg_temp.leave('63', :'ra', :'phil') ->> 'message', 'midway', 'leaving fails midway');
DROP TRIGGER fail_trg ON public.memberships;
SELECT is(
  ARRAY[(SELECT count(*)::text FROM public.memberships WHERE ended_at IS NOT NULL), pg_temp.links(:'ra'), pg_temp.waiting('61', :'ra')::text],
  ARRAY['0', 'live', '["Max"]'],
  'after all this, the members, the link and the request are as they were'
);

-- ---------------------------------------------------------------------------
-- 2. Leaving
-- ---------------------------------------------------------------------------

SELECT pg_temp.own('63') AS own \gset
SELECT pg_temp.room('62', :'ra', :'cycle') AS room \gset
SELECT is(
  ARRAY[jsonb_array_length(:'own'::jsonb -> 2), jsonb_array_length(:'own'::jsonb -> 3), (:'own'::jsonb #>> '{4,0,seen_count}')::int, jsonb_array_length(:'room'::jsonb -> 0), jsonb_array_length(:'room'::jsonb -> 1), jsonb_array_length(:'room'::jsonb -> 4)],
  ARRAY[2, 2, 2, 1, 1, 3],
  'there is something to keep: two viewings, two episodes, one evening, their proposal, three names'
);
SELECT pg_temp.leave('63', :'ra', :'phil') AS left_ \gset
SELECT is(pg_temp.end_of(:'phil'), :'left_'::jsonb || '"left"', 'a member leaves');
SELECT is(
  pg_temp.as_('62', 'SELECT display_name AS n FROM public.list_room_members(%L) ORDER BY 1', :'ra'),
  '[{"n": "Bob"}, {"n": "Lina"}, {"n": "Noah"}]'::jsonb,
  'and nobody else: the others no longer see them among the members'
);
SELECT is(
  ARRAY[pg_temp.links(:'ra'), pg_temp.waiting('61', :'ra')::text],
  ARRAY['live', '["Max"]'],
  'the link of the room and the request waiting on it stay'
);
SELECT is(
  pg_temp.seen('63', :'ra', :'cycle'),
  '{"rooms": 0, "playlist_entries": 0, "collective_cycles": 0, "watch_sessions": 0, "watch_session_episodes": 0, "watch_session_attendees": 0, "profiles": 1, "memberships": 1, "viewings": 2, "library_entries": "permission denied for table library_entries", "rewatch_reminders": "permission denied for table rewatch_reminders", "solo_recordings": "permission denied for table solo_recordings", "viewing_episode_coverage": 2, "invitations": "permission denied for table invitations", "join_requests": "permission denied for table join_requests", "notifications": "permission denied for table notifications", "archive_requests": "permission denied for table archive_requests", "playlist_freezes": "permission denied for table playlist_freezes", "watch_session_corrections": "permission denied for table watch_session_corrections", "external_mappings": "permission denied for table external_mappings", "catalog_refresh_issues": "permission denied for table catalog_refresh_issues", "members()": "room_unavailable", "progress()": "room_unavailable", "resume()": "room_unavailable", "last()": "room_unavailable", "playlist()": "room_unavailable", "propose()": "room_unavailable", "withdraw()": "room_unavailable", "history()": "room_unavailable", "current()": "room_unavailable", "start()": "room_unavailable", "stop()": "room_unavailable", "move()": "room_unavailable", "links()": "room_unavailable", "new link()": "room_unavailable", "requests()": "room_unavailable", "cycle()": "room_unavailable", "confirm()": "room_unavailable", "someone else leaves()": "room_unavailable", "saved?()": "room_unavailable", "remove()": "room_unavailable", "catch-up()": "room_unavailable"}'::jsonb,
  'with the same session, every read and write of the room is refused, a known key included'
);
SELECT is(pg_temp.own('63'), :'own'::jsonb, 'everything of their own is the same as before');
SELECT is(
  (pg_temp.own('63') || pg_temp.as_('63', 'SELECT * FROM public.list_resumes()') || pg_temp.as_('63', 'SELECT * FROM public.list_catch_ups()'))::text ~ 'Lina|Noah|Bob|Max|Room A',
  false,
  'and names nobody else, nor the room'
);
SELECT is(
  ARRAY[(SELECT count(*) FROM jsonb_array_elements(pg_temp.as_('63', 'SELECT * FROM public.list_resumes()')) r WHERE r ->> 'room_id' IS NOT NULL), jsonb_array_length(pg_temp.as_('63', 'SELECT * FROM public.list_catch_ups()'))],
  ARRAY[0, 0]::bigint[],
  'the room has left what they can resume or catch up'
);
SELECT is(pg_temp.room('62', :'ra', :'cycle'), :'room'::jsonb, 'those who stay see the same evenings, playlist, title and names');
SELECT is(
  pg_temp.watch(:'ra', :'cycle', 2, format('{%s,%s}', :'lina', :'phil')) ->> 'message',
  'invalid_attendee_admission',
  'nobody can add them to a new evening'
);
SELECT is(
  ARRAY[pg_temp.leave('63', :'ra', :'phil'), pg_temp.end_of(:'phil') -> 1],
  ARRAY[:'left_'::jsonb, '"left"'],
  'leaving again returns the same row'
);

-- ---------------------------------------------------------------------------
-- 3. Coming back
-- ---------------------------------------------------------------------------

SELECT is(jsonb_typeof(pg_temp.watch(:'ra', :'cycle', 2, format('{%s,%s}', :'lina', :'noah'))), 'array', 'the room goes on without them');
SELECT pg_temp.ask('63', :'la') -> 0 ->> 'request_id' AS back \gset
SELECT is(pg_temp.answer('61', :'back', 'true', 'Phil') -> 0 ->> 'outcome', 'accepted', 'they can ask again with the same link, and the creator decides');
SELECT id AS phil2 FROM public.memberships WHERE room_id = :'ra' AND member_id = '00000000-0000-4000-8000-000000000063' AND ended_at IS NULL \gset
SELECT is(pg_temp.end_of(:'phil'), :'left_'::jsonb || '"left"', 'coming back is a new membership: the old one is as it was');
SELECT is(
  ARRAY[pg_temp.leave('63', :'ra', :'phil'), to_jsonb((SELECT count(*) FROM public.memberships WHERE id = :'phil2' AND ended_at IS NULL))],
  ARRAY[:'left_'::jsonb, '1'],
  'the first request, arriving late, does not make them leave again'
);
SELECT is(
  ARRAY[pg_temp.remove('61', :'ra', :'phil'), pg_temp.end_of(:'phil') -> 1, to_jsonb(pg_temp.links(:'ra')), to_jsonb((SELECT count(*) FROM public.memberships WHERE id = :'phil2' AND ended_at IS NULL))],
  ARRAY[:'left_'::jsonb, '"left"', '"live"', '1'],
  'nor does removing the old membership change anything while they are back'
);
SELECT is(jsonb_typeof(pg_temp.watch(:'ra', :'cycle', 3, format('{%s}', :'lina'))), 'array', 'an evening without them, once back');
SELECT is(
  pg_temp.as_('63', 'SELECT episode_ordinals AS n FROM public.list_catch_ups()'),
  '[{"n": [3]}]'::jsonb,
  'only that one is to catch up, not what the room watched while they were away'
);
SELECT is(
  (SELECT array_agg(v ORDER BY v) FROM (SELECT jsonb_array_elements(:'own'::jsonb -> 2) EXCEPT SELECT jsonb_array_elements(pg_temp.own('63') -> 2)) q(v)),
  NULL,
  'the viewings made before are all still there'
);

-- ---------------------------------------------------------------------------
-- 4. Leaving just before being removed
-- ---------------------------------------------------------------------------

SELECT pg_temp.as_('63', 'SELECT * FROM public.record_solo_viewing(%L, ARRAY[%L]::uuid[], %L, %L)', '10000000-0000-4000-8000-000000000061', '20000000-0000-4000-8000-000000000063', 'up', :'cycle') AS caught_up \gset
SELECT pg_temp.own('63') AS own2 \gset
SELECT pg_temp.leave('63', :'ra', :'phil2') AS left2 \gset
SELECT is(
  ARRAY[pg_temp.own('63'), to_jsonb((SELECT count(*) FROM jsonb_array_elements(pg_temp.own('63') -> 2) v WHERE v ->> 'catch_up_target_viewing_id' IS NOT NULL))],
  ARRAY[:'own2'::jsonb, '1'],
  'leaving a second time, they also keep what they caught up'
);
SELECT pg_temp.ask('63', :'la') -> 0 ->> 'state' AS asked_again \gset
SELECT is(pg_temp.remove('61', :'ra', :'phil2'), :'left2'::jsonb, 'the creator removes someone who has just left: the date does not move');
SELECT is(
  ARRAY[:'asked_again', pg_temp.end_of(:'phil2') ->> 1, pg_temp.links(:'ra'), pg_temp.waiting('61', :'ra')::text, pg_temp.ask('63', :'la') ->> 'message'],
  ARRAY['waiting', 'removed', 'ended', '[]', 'invitation_unavailable'],
  'they are removed: the link they knew ends, with the requests waiting on it'
);
SELECT pg_temp.new_link('61', :'ra') AS la2 \gset
SELECT is(
  ARRAY[pg_temp.remove('61', :'ra', :'phil2'), to_jsonb(pg_temp.links(:'ra')), pg_temp.leave('63', :'ra', :'phil2'), pg_temp.end_of(:'phil2') -> 1],
  ARRAY[:'left2'::jsonb, '"ended live"', :'left2'::jsonb, '"removed"'],
  'removing or leaving again changes nothing, and the new link stays live'
);
SELECT pg_temp.leave('62', :'ra', :'noah') AS left3 \gset
SELECT pg_temp.new_link('61', :'ra') AS la3 \gset
SELECT pg_temp.ask('68', :'la3') AS asked3 \gset
SELECT pg_temp.ask('62', :'la3') AS asked4 \gset
SELECT is(
  ARRAY[pg_temp.remove('61', :'ra', :'noah'), pg_temp.end_of(:'noah') -> 1, to_jsonb(pg_temp.links(:'ra')), pg_temp.waiting('61', :'ra')],
  ARRAY[:'left3'::jsonb, '"removed"', '"ended ended live"', '["Max", "Noah"]'],
  'a link created after they left stays live, with its requests, theirs included'
);
UPDATE public.memberships SET end_reason = 'left', ended_at = (SELECT max(created_at) FROM public.invitations WHERE room_id = :'ra') WHERE id = :'noah';
SELECT pg_temp.remove('61', :'ra', :'noah') AS same_instant \gset
SELECT is(pg_temp.links(:'ra'), 'ended ended ended', 'one created at the very instant they left ends');
SELECT is(
  pg_temp.seen('62', :'ra', :'cycle'),
  '{"rooms": 0, "playlist_entries": 0, "collective_cycles": 0, "watch_sessions": 0, "watch_session_episodes": 0, "watch_session_attendees": 0, "profiles": 1, "memberships": 1, "viewings": 2, "library_entries": "permission denied for table library_entries", "rewatch_reminders": "permission denied for table rewatch_reminders", "solo_recordings": "permission denied for table solo_recordings", "viewing_episode_coverage": 3, "invitations": "permission denied for table invitations", "join_requests": "permission denied for table join_requests", "notifications": "permission denied for table notifications", "archive_requests": "permission denied for table archive_requests", "playlist_freezes": "permission denied for table playlist_freezes", "watch_session_corrections": "permission denied for table watch_session_corrections", "external_mappings": "permission denied for table external_mappings", "catalog_refresh_issues": "permission denied for table catalog_refresh_issues", "members()": "room_unavailable", "progress()": "room_unavailable", "resume()": "room_unavailable", "last()": "room_unavailable", "playlist()": "room_unavailable", "propose()": "room_unavailable", "withdraw()": "room_unavailable", "history()": "room_unavailable", "current()": "room_unavailable", "start()": "room_unavailable", "stop()": "room_unavailable", "move()": "room_unavailable", "links()": "room_unavailable", "new link()": "room_unavailable", "requests()": "room_unavailable", "cycle()": "room_unavailable", "confirm()": "room_unavailable", "someone else leaves()": "room_unavailable", "saved?()": "room_unavailable", "remove()": "room_unavailable", "catch-up()": "room_unavailable"}'::jsonb,
  'someone who left then was removed reads exactly as much as someone who left'
);

-- A clock set back: the link looks newer than the removal.
SELECT pg_temp.new_link('61', :'ra') AS la4 \gset
UPDATE public.invitations SET created_at = created_at + interval '1 minute' WHERE room_id = :'ra' AND revoked_at IS NULL;
INSERT INTO public.memberships (id, room_id, member_id, display_name_snapshot, started_at)
VALUES ('50000000-0000-4000-8000-000000000069', :'ra', '00000000-0000-4000-8000-000000000068', 'Max', '2026-01-01');
SELECT pg_temp.remove('61', :'ra', '50000000-0000-4000-8000-000000000069') AS max_out \gset
SELECT is(pg_temp.links(:'ra'), 'ended ended ended ended', 'removing someone still in the room ends its link, whatever its date');

-- ---------------------------------------------------------------------------
-- 5. Archived room
-- ---------------------------------------------------------------------------

INSERT INTO public.memberships (id, room_id, member_id, display_name_snapshot, started_at)
VALUES ('50000000-0000-4000-8000-000000000064', :'ra', '00000000-0000-4000-8000-000000000064', 'Zoe', '2026-01-01');
UPDATE public.rooms SET archived_at = now() WHERE id = :'ra';
SELECT pg_temp.leave('64', :'ra', '50000000-0000-4000-8000-000000000064') AS zoe_out \gset
SELECT is(:'zoe_out'::jsonb, (SELECT jsonb_agg(jsonb_build_object('membership_id', id, 'ended_at', ended_at)) FROM public.memberships WHERE id = '50000000-0000-4000-8000-000000000064'), 'a member leaves an archived room (#61)');
SELECT is((SELECT end_reason FROM public.memberships WHERE id = '50000000-0000-4000-8000-000000000064'), 'left', 'and the reason is the same as elsewhere');
SELECT is(pg_temp.leave('63', :'ra', :'phil2'), :'left2'::jsonb, 'someone who had left before gets the same row, not a refusal');
SELECT is(pg_temp.leave('61', :'ra', :'lina') -> 0 ->> 'membership_id', :'lina', 'the creator leaves it too (#61)');

SELECT * FROM finish();
ROLLBACK;
