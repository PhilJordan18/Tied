-- #58: the room's creator removes a member.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(24);

-- Lina created room A; Noah and Phil are members. Omar created room B. Max asks
-- to join room A. Zoe is in no room. Ann signed in anonymously.
INSERT INTO auth.users (id, email, raw_user_meta_data)
VALUES
  ('00000000-0000-4000-8000-000000000061', 'r-lina@example.test', '{"display_name":"Lina"}'),
  ('00000000-0000-4000-8000-000000000062', 'r-noah@example.test', '{"display_name":"Noah"}'),
  ('00000000-0000-4000-8000-000000000063', 'r-phil@example.test', '{"display_name":"Phil"}'),
  ('00000000-0000-4000-8000-000000000064', 'r-zoe@example.test', '{"display_name":"Zoe"}'),
  ('00000000-0000-4000-8000-000000000065', 'r-omar@example.test', '{"display_name":"Omar"}'),
  ('00000000-0000-4000-8000-000000000066', NULL, '{"display_name":"Ann"}'),
  ('00000000-0000-4000-8000-000000000068', 'r-max@example.test', '{"display_name":"Max"}');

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
CREATE FUNCTION pg_temp.look(p_who text, p_token text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, 'SELECT * FROM public.preview_invitation(%L)', p_token)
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
      ('confirm()', format('SELECT public.confirm_watch_session(%L, %L, %L, %L, ARRAY[%L]::uuid[], %L, 0)', p_room, '10000000-0000-4000-8000-000000000061', p_cycle, 'w', '20000000-0000-4000-8000-000000000061', '{}')),
      ('remove()', format('SELECT * FROM public.remove_member(%L, %L)', p_room, '50000000-0000-4000-8000-000000000062')),
      ('catch-up()', format('SELECT public.record_solo_viewing(%L, ARRAY[%L]::uuid[], %L, %L)', '10000000-0000-4000-8000-000000000061', '20000000-0000-4000-8000-000000000061', 'w', p_cycle))
  ) s(name, sql), LATERAL pg_temp.as_(p_who, replace(s.sql, '%', '%%')) r
$$;

SELECT pg_temp.as_('61', $q$ SELECT * FROM public.create_room('a', 'Room A') $q$) -> 0 ->> 'id' AS ra \gset
SELECT pg_temp.as_('65', $q$ SELECT * FROM public.create_room('b', 'Room B') $q$) -> 0 ->> 'id' AS rb \gset
INSERT INTO public.memberships (id, room_id, member_id, display_name_snapshot) VALUES
  ('50000000-0000-4000-8000-000000000062', :'ra', '00000000-0000-4000-8000-000000000062', 'Noah'),
  ('50000000-0000-4000-8000-000000000063', :'ra', '00000000-0000-4000-8000-000000000063', 'Phil');
SELECT id AS ma FROM public.memberships WHERE room_id = :'ra' AND role = 'creator' \gset
SELECT id AS mb FROM public.memberships WHERE room_id = :'rb' \gset
INSERT INTO public.works (id, kind, title) VALUES ('10000000-0000-4000-8000-000000000061', 'film', 'Film');
INSERT INTO public.episodes (id, work_id, kind, ordinal) VALUES ('20000000-0000-4000-8000-000000000061', '10000000-0000-4000-8000-000000000061', 'film', 1);
INSERT INTO public.playlist_entries (room_id, work_id, proposer_id, proposer_display_name_snapshot, position)
  VALUES (:'ra', '10000000-0000-4000-8000-000000000061', '00000000-0000-4000-8000-000000000061', 'Lina', 1);
SELECT public.start_next_cycle(:'ra', '10000000-0000-4000-8000-000000000061', '00000000-0000-4000-8000-000000000061') AS cycle \gset
SELECT pg_temp.as_('61', 'SELECT public.confirm_watch_session(%L, %L, %L, %L, ARRAY[%L]::uuid[], ARRAY(SELECT membership_id FROM public.list_room_members(%L)), 1) AS id',
  :'ra', '10000000-0000-4000-8000-000000000061', :'cycle', 's1', '20000000-0000-4000-8000-000000000061', :'ra') AS session \gset
SELECT pg_temp.as_('63', 'SELECT public.record_solo_viewing(%L, ARRAY[%L]::uuid[], %L) AS id', '10000000-0000-4000-8000-000000000061', '20000000-0000-4000-8000-000000000061', 'solo') AS solo \gset
SELECT pg_temp.new_link('61', :'ra') AS la \gset
SELECT pg_temp.new_link('65', :'rb') AS lb \gset
SELECT pg_temp.ask('68', :'la') -> 0 ->> 'request_id' AS qm \gset
SELECT pg_temp.ask('68', :'lb') AS asked_b \gset

-- ---------------------------------------------------------------------------
-- 1. Who can remove whom
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.remove('62', :'ra', '50000000-0000-4000-8000-000000000063'), pg_temp.remove('63', :'ra', '50000000-0000-4000-8000-000000000063'), pg_temp.remove('64', :'ra', '50000000-0000-4000-8000-000000000063'), pg_temp.remove('65', :'ra', '50000000-0000-4000-8000-000000000063'), pg_temp.remove('62', :'ra', :'ma'), pg_temp.remove('61', :'rb', :'mb'), pg_temp.remove('61', gen_random_uuid()::text, '50000000-0000-4000-8000-000000000063'), pg_temp.remove('61', NULL, '50000000-0000-4000-8000-000000000063')],
  array_fill(pg_temp.err('42501', 'room_unavailable'), ARRAY[8]),
  'member, oneself, someone outside, creator of another room and unknown room get one answer'
);
SELECT is(
  ARRAY[pg_temp.remove('66', :'ra', '50000000-0000-4000-8000-000000000063') ->> 'message', pg_temp.run_as(NULL, 'SELECT * FROM public.remove_member(NULL, NULL)') ->> 'code'],
  ARRAY['not_authenticated', '42501'],
  'an anonymous sign-in and nobody are refused'
);
SELECT is(
  pg_temp.remove('61', :'ra', :'ma'),
  pg_temp.err('23514', 'creator_not_removable'),
  'the creator cannot be removed, by themself either'
);
SELECT is(
  ARRAY[pg_temp.remove('61', :'ra', :'mb'), pg_temp.remove('65', :'rb', '50000000-0000-4000-8000-000000000063'), pg_temp.remove('61', :'ra', gen_random_uuid()::text), pg_temp.remove('61', :'ra', NULL)],
  array_fill(pg_temp.err('22023', 'member_unavailable'), ARRAY[4]),
  'a membership of another room and an unknown one get one answer'
);
CREATE FUNCTION pg_temp.fail() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'midway'; END $$;
GRANT EXECUTE ON FUNCTION pg_temp.fail() TO PUBLIC;
CREATE TRIGGER fail_trg BEFORE UPDATE ON public.memberships FOR EACH ROW EXECUTE FUNCTION pg_temp.fail();
SELECT is(
  pg_temp.remove('61', :'ra', '50000000-0000-4000-8000-000000000063') ->> 'message',
  'midway',
  'a removal fails midway'
);
DROP TRIGGER fail_trg ON public.memberships;
SELECT is(
  ARRAY[pg_temp.links(:'ra'), pg_temp.links(:'rb'), pg_temp.waiting('61', :'ra')::text, (SELECT count(*)::text FROM public.memberships WHERE ended_at IS NOT NULL)],
  ARRAY['live', 'live', '["Max"]', '0'],
  'after all this, the members, the links and the request are as they were'
);

-- ---------------------------------------------------------------------------
-- 2. Removal
-- ---------------------------------------------------------------------------

SELECT pg_temp.as_('63', 'SELECT id, kind, room_id, created_at FROM public.viewings ORDER BY id') AS history \gset
SELECT pg_temp.remove('61', :'ra', '50000000-0000-4000-8000-000000000063') AS removed \gset
SELECT is(
  :'removed'::jsonb,
  (SELECT jsonb_build_array(jsonb_build_object('membership_id', id, 'ended_at', ended_at)) FROM public.memberships WHERE id = '50000000-0000-4000-8000-000000000063' AND end_reason = 'removed'),
  'the creator removes a member'
);
SELECT is(
  (SELECT string_agg(m.display_name_snapshot, ' ' ORDER BY m.display_name_snapshot) FROM public.memberships m WHERE m.room_id = :'ra' AND m.ended_at IS NULL),
  'Lina Noah',
  'and nobody else'
);
SELECT is(
  ARRAY[pg_temp.links(:'ra'), pg_temp.waiting('61', :'ra')::text, pg_temp.answer('61', :'qm', 'true', 'Max') ->> 'message'],
  ARRAY['ended', '[]', 'join_request_closed'],
  'the link of the room and the request waiting on it end too'
);
SELECT is(
  ARRAY[pg_temp.links(:'rb'), pg_temp.waiting('65', :'rb')::text],
  ARRAY['live', '["Max"]'],
  'those of another room do not'
);
SELECT is(
  pg_temp.seen('63', :'ra', :'cycle'),
  '{"rooms": 0, "playlist_entries": 0, "collective_cycles": 0, "watch_sessions": 0, "watch_session_episodes": 0, "watch_session_attendees": 0, "profiles": 1, "memberships": 1, "viewings": 2, "library_entries": "permission denied for table library_entries", "rewatch_reminders": "permission denied for table rewatch_reminders", "solo_recordings": "permission denied for table solo_recordings", "viewing_episode_coverage": 2, "invitations": "permission denied for table invitations", "join_requests": "permission denied for table join_requests", "notifications": "permission denied for table notifications", "archive_requests": "permission denied for table archive_requests", "playlist_freezes": "permission denied for table playlist_freezes", "watch_session_corrections": "permission denied for table watch_session_corrections", "external_mappings": "permission denied for table external_mappings", "catalog_refresh_issues": "permission denied for table catalog_refresh_issues", "members()": "room_unavailable", "progress()": "room_unavailable", "resume()": "room_unavailable", "last()": "room_unavailable", "playlist()": "room_unavailable", "propose()": "room_unavailable", "withdraw()": "room_unavailable", "history()": "room_unavailable", "current()": "room_unavailable", "start()": "room_unavailable", "stop()": "room_unavailable", "move()": "room_unavailable", "links()": "room_unavailable", "new link()": "room_unavailable", "requests()": "room_unavailable", "cycle()": "room_unavailable", "confirm()": "room_unavailable", "remove()": "room_unavailable", "catch-up()": "room_unavailable"}'::jsonb,
  'with the same session, every read and write of the room is refused: their own admission and history remain'
);
SELECT is(
  pg_temp.as_('63', 'SELECT id, kind, room_id, created_at FROM public.viewings ORDER BY id'),
  :'history'::jsonb,
  'their history is the same as before, the viewing made in the room included'
);
SELECT is(
  (pg_temp.as_('63', 'SELECT * FROM public.my_join_requests()') || pg_temp.as_('63', 'SELECT id, display_name FROM public.profiles') || pg_temp.as_('63', 'SELECT id, room_id, member_id, role, display_name_snapshot, started_at, ended_at, end_reason FROM public.memberships'))::text ~ 'Lina|Noah|Max',
  false,
  'what they still read names nobody else'
);
SELECT is(
  pg_temp.as_('62', 'SELECT display_name_snapshot AS n FROM public.watch_session_attendees ORDER BY 1'),
  '[{"n": "Lina"}, {"n": "Noah"}, {"n": "Phil"}]'::jsonb,
  'the past session still names them for the members'
);

-- ---------------------------------------------------------------------------
-- 3. Coming back, and repeating
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.look('63', :'la'), pg_temp.ask('63', :'la')],
  array_fill(pg_temp.err('42501', 'invitation_unavailable'), ARRAY[2]),
  'the old link no longer works'
);
SELECT pg_temp.new_link('61', :'ra') AS la2 \gset
SELECT is(
  pg_temp.remove('61', :'ra', '50000000-0000-4000-8000-000000000063'),
  :'removed'::jsonb,
  'removing again returns the same row'
);
SELECT is(
  pg_temp.links(:'ra'),
  'ended live',
  'and leaves the new link live'
);
INSERT INTO public.memberships (room_id, member_id, display_name_snapshot, started_at, ended_at, end_reason)
  VALUES (:'ra', '00000000-0000-4000-8000-000000000064', 'Zoe', now() - interval '1 day', clock_timestamp(), 'left');
SELECT is(
  pg_temp.ask('64', :'la2') -> 0 ->> 'state',
  'waiting',
  'someone who left by themselves can ask again with the same link'
);
SELECT pg_temp.ask('63', :'la2') -> 0 ->> 'request_id' AS qp \gset
SELECT is(
  pg_temp.answer('61', :'qp', 'true', 'Phil') -> 0 ->> 'outcome',
  'accepted',
  'with a newer link they can ask, and the creator decides'
);
SELECT is(
  (SELECT count(*) || ' ' || count(ended_at) FROM public.memberships WHERE room_id = :'ra' AND member_id = '00000000-0000-4000-8000-000000000063'),
  '2 1',
  'coming back is a new membership'
);
SELECT is(
  pg_temp.remove('61', :'ra', '50000000-0000-4000-8000-000000000063') || to_jsonb((SELECT count(*) FROM public.memberships WHERE room_id = :'ra' AND ended_at IS NULL)),
  :'removed'::jsonb || '3'::jsonb,
  'the old membership does not remove the new one'
);
UPDATE public.invitations SET created_at = created_at - interval '8 days', expires_at = expires_at - interval '8 days' WHERE room_id = :'ra' AND revoked_at IS NULL;
SELECT pg_temp.remove('61', :'ra', '50000000-0000-4000-8000-000000000062') AS noah \gset
SELECT is(
  ARRAY[pg_temp.links(:'ra'), (SELECT string_agg(r ->> 'state', ' ') FROM jsonb_array_elements(pg_temp.as_('61', 'SELECT * FROM public.list_invitations(%L)', :'ra')) r)],
  ARRAY['ended ended', 'revoked expired'],
  'an expired link is ended as well, and still reads as expired'
);

-- ---------------------------------------------------------------------------
-- 4. Archived room
-- ---------------------------------------------------------------------------

SELECT id AS mp FROM public.memberships WHERE room_id = :'ra' AND ended_at IS NULL AND role = 'member' \gset
SELECT pg_temp.new_link('61', :'ra') AS la3 \gset
UPDATE public.rooms SET archived_at = now() WHERE id = :'ra';
SELECT is(
  pg_temp.remove('61', :'ra', :'mp'),
  pg_temp.err('23514', 'room_archived'),
  'nobody is removed from an archived room'
);
SELECT is(
  ARRAY[pg_temp.links(:'ra'), (SELECT (ended_at IS NULL)::text FROM public.memberships WHERE id = :'mp')],
  ARRAY['ended ended live', 'true'],
  'and nothing changed'
);

SELECT * FROM finish();
ROLLBACK;
