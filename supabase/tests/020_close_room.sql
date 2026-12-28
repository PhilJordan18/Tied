-- #64: someone alone in their room leaves, and the room closes.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(18);

-- Room A: Lina is alone; Phil has left it, and Max asks to join. Room C: Lina is alone too,
-- and Max asks to join as well. Room B: Omar and Bob, who is blocked. Room D: Omar took over
-- from Lina, and Noah is there. Room E: Zoe is alone, and it is already archived. Room F: Zoe
-- created it and is gone, which no operation makes; Noah is there. Ann signed in anonymously.
INSERT INTO auth.users (id, email, raw_user_meta_data, banned_until)
SELECT ('00000000-0000-4000-8000-0000000000' || who)::uuid, CASE WHEN who <> '66' THEN who || '-close@example.test' END,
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
CREATE FUNCTION pg_temp.own(p_who text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_array(
    pg_temp.as_(p_who, 'SELECT id, display_name FROM public.profiles'),
    pg_temp.as_(p_who, 'SELECT id, room_id, member_id, role, display_name_snapshot, started_at FROM public.memberships ORDER BY id'),
    pg_temp.as_(p_who, 'SELECT id, kind, member_id, work_id, room_id, cycle_id, membership_id, catch_up_target_viewing_id, created_at FROM public.viewings ORDER BY id'),
    pg_temp.as_(p_who, 'SELECT viewing_id, work_id, episode_id, source, recorded_at FROM public.viewing_episode_coverage ORDER BY 1, 3'),
    pg_temp.as_(p_who, 'SELECT * FROM public.list_library(NULL)'),
    pg_temp.as_(p_who, 'SELECT * FROM public.my_join_requests()'))
$$;
CREATE FUNCTION pg_temp.hand(p_who text, p_room text, p_membership text, p_successor text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, 'SELECT * FROM public.hand_over_room(%L, %L, %L)', p_room, p_membership, p_successor)
$$;
CREATE FUNCTION pg_temp.close(p_who text, p_room text, p_membership text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, 'SELECT * FROM public.close_room(%L, %L)', p_room, p_membership)
$$;
-- Every row of a room, but for what closing it changes: the archive date, the end of the
-- creator's membership, and the requests.
CREATE FUNCTION pg_temp.kept(p_room uuid) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_array(
    (SELECT to_jsonb(r) - 'archived_at' - 'updated_at' FROM public.rooms r WHERE id = p_room),
    (SELECT jsonb_agg(CASE m.role WHEN 'creator' THEN to_jsonb(m) - 'ended_at' - 'end_reason' ELSE to_jsonb(m) END ORDER BY m.id) FROM public.memberships m WHERE room_id = p_room),
    (SELECT jsonb_agg(to_jsonb(i) ORDER BY id) FROM public.invitations i WHERE room_id = p_room),
    (SELECT jsonb_agg(to_jsonb(p) ORDER BY id) FROM public.playlist_entries p WHERE room_id = p_room),
    (SELECT jsonb_agg(to_jsonb(c) ORDER BY id) FROM public.collective_cycles c WHERE room_id = p_room),
    (SELECT jsonb_agg(to_jsonb(s) ORDER BY id) FROM public.watch_sessions s WHERE room_id = p_room),
    (SELECT jsonb_agg(to_jsonb(e) ORDER BY e.episode_id) FROM public.watch_session_episodes e JOIN public.watch_sessions s ON s.id = e.session_id WHERE s.room_id = p_room),
    (SELECT jsonb_agg(to_jsonb(a) ORDER BY membership_id) FROM public.watch_session_attendees a WHERE room_id = p_room),
    (SELECT jsonb_agg(to_jsonb(v) ORDER BY id) FROM public.viewings v WHERE room_id = p_room))
$$;
-- Archived or not, how many people, how many requests waiting, and its links.
CREATE FUNCTION pg_temp.state(p_room text) RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws(' ', CASE WHEN r.archived_at IS NULL THEN 'open' ELSE 'closed' END,
    (SELECT count(*) FROM public.memberships m WHERE m.room_id = r.id AND m.ended_at IS NULL),
    (SELECT count(*) FROM public.join_requests q WHERE q.room_id = r.id AND q.closed_at IS NULL), pg_temp.links(p_room))
  FROM public.rooms r WHERE r.id = p_room::uuid
$$;
-- What one person reads of a room: rows of its six tables, then four functions.
CREATE FUNCTION pg_temp.reads(p_who text, p_room text) RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws(' ',
    jsonb_array_length(pg_temp.as_(p_who, 'SELECT id FROM public.rooms WHERE id = %L', p_room)),
    jsonb_array_length(pg_temp.as_(p_who, 'SELECT id FROM public.playlist_entries WHERE room_id = %L', p_room)),
    jsonb_array_length(pg_temp.as_(p_who, 'SELECT id FROM public.collective_cycles WHERE room_id = %L', p_room)),
    jsonb_array_length(pg_temp.as_(p_who, 'SELECT id FROM public.watch_sessions WHERE room_id = %L', p_room)),
    jsonb_array_length(pg_temp.as_(p_who, 'SELECT session_id FROM public.watch_session_episodes')),
    jsonb_array_length(pg_temp.as_(p_who, 'SELECT session_id FROM public.watch_session_attendees WHERE room_id = %L', p_room)),
    COALESCE(pg_temp.as_(p_who, 'SELECT count(*) AS n FROM public.list_room_members(%L)', p_room) #>> '{0,n}', 'refused'),
    COALESCE(pg_temp.as_(p_who, 'SELECT count(*) AS n FROM public.list_room_sessions(%L, NULL)', p_room) #>> '{0,n}', 'refused'),
    COALESCE(pg_temp.as_(p_who, 'SELECT count(*) AS n FROM public.list_playlist(%L)', p_room) #>> '{0,n}', 'refused'),
    COALESCE(pg_temp.as_(p_who, 'SELECT count(*) AS n FROM public.list_invitations(%L)', p_room) #>> '{0,n}', 'refused'))
$$;

\set ra 40000000-0000-4000-8000-0000000000a0
\set rb 40000000-0000-4000-8000-0000000000b0
\set rc 40000000-0000-4000-8000-0000000000c0
\set rd 40000000-0000-4000-8000-0000000000d0
\set re 40000000-0000-4000-8000-0000000000e0
\set rf 40000000-0000-4000-8000-0000000000f0
\set lina 50000000-0000-4000-8000-0000000000a1
\set phil 50000000-0000-4000-8000-0000000000a3
\set omar 50000000-0000-4000-8000-0000000000b5
\set bob 50000000-0000-4000-8000-0000000000b7
\set lina_c 50000000-0000-4000-8000-0000000000c1
\set lina_d 50000000-0000-4000-8000-0000000000d1
\set noah_d 50000000-0000-4000-8000-0000000000d2
\set omar_d 50000000-0000-4000-8000-0000000000d5
\set zoe_e 50000000-0000-4000-8000-0000000000e4
\set zoe_f 50000000-0000-4000-8000-0000000000f4
INSERT INTO public.rooms (id, name, creator_id, create_request_key, create_request_hash)
SELECT ('40000000-0000-4000-8000-0000000000' || room || '0')::uuid, 'Room ' || room, ('00000000-0000-4000-8000-00000000006' || who)::uuid, room, encode(sha256(('Room ' || room)::bytea), 'hex')
FROM (VALUES ('a', '1'), ('b', '5'), ('c', '1'), ('d', '1'), ('e', '4'), ('f', '4')) r(room, who);
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at, ended_at, end_reason)
SELECT ('50000000-0000-4000-8000-0000000000' || id)::uuid, ('40000000-0000-4000-8000-0000000000' || left(id, 1) || '0')::uuid,
  ('00000000-0000-4000-8000-00000000006' || right(id, 1))::uuid, role, name, '2026-01-01', ended::timestamptz, reason
FROM (VALUES
  ('a1', 'creator', 'Lina', NULL, NULL), ('a3', 'member', 'Phil', NULL, NULL),
  ('b5', 'creator', 'Omar', NULL, NULL), ('b7', 'member', 'Bob', NULL, NULL), ('c1', 'creator', 'Lina', NULL, NULL),
  ('d1', 'creator', 'Lina', '2026-01-02', 'succession'), ('d5', 'creator', 'Omar', NULL, NULL), ('d2', 'member', 'Noah', NULL, NULL),
  ('e4', 'creator', 'Zoe', NULL, NULL), ('f4', 'creator', 'Zoe', '2026-01-02', 'left'), ('f2', 'member', 'Noah', NULL, NULL)
) m(id, role, name, ended, reason);
INSERT INTO public.works (id, kind, title, airing) VALUES
  ('10000000-0000-4000-8000-000000000061', 'series', 'Series', false), ('10000000-0000-4000-8000-000000000062', 'film', 'Film', NULL);
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
SELECT ('20000000-0000-4000-8000-00000000006' || n)::uuid, '10000000-0000-4000-8000-000000000061'::uuid, 'regular', 1, n, n FROM generate_series(1, 4) n
UNION ALL SELECT '20000000-0000-4000-8000-000000000069'::uuid, '10000000-0000-4000-8000-000000000062'::uuid, 'film', NULL, NULL, 1;

SELECT pg_temp.as_('61', 'SELECT * FROM public.propose_title(%L, %L)', :'ra', '10000000-0000-4000-8000-000000000062') AS proposed \gset
SELECT pg_temp.as_('61', 'SELECT public.start_next_cycle(%L, %L) AS id', :'ra', '10000000-0000-4000-8000-000000000061') -> 0 ->> 'id' AS cycle \gset
SELECT pg_temp.as_('61', 'SELECT * FROM public.confirm_watch_session(%L, %L, %L, %L, ARRAY[%L]::uuid[], %L, 1)', :'ra', '10000000-0000-4000-8000-000000000061', :'cycle', 's1', '20000000-0000-4000-8000-000000000061', format('{%s,%s}', :'lina', :'phil')) AS evening \gset
SELECT pg_temp.as_('61', 'SELECT * FROM public.record_solo_viewing(%L, ARRAY[%L]::uuid[], %L)', '10000000-0000-4000-8000-000000000062', '20000000-0000-4000-8000-000000000069', 'solo') AS solo \gset
SELECT pg_temp.as_('61', 'SELECT public.set_library_status(%L, %L)', '10000000-0000-4000-8000-000000000061', 'watching') AS listed \gset
SELECT pg_temp.new_link('61', :'ra') AS la \gset
SELECT pg_temp.new_link('61', :'rc') AS lc \gset
SELECT pg_temp.new_link('65', :'rb') AS lb \gset
SELECT pg_temp.ask('68', :'la') AS asked_a \gset
SELECT pg_temp.ask('68', :'lc') AS asked_c \gset
SELECT id AS request FROM public.join_requests WHERE room_id = :'ra' \gset
UPDATE public.rooms SET archived_at = now() WHERE id = :'re';

-- ---------------------------------------------------------------------------
-- 1. Who can close what
-- ---------------------------------------------------------------------------

SELECT is(pg_temp.close('61', :'ra', :'lina'), pg_temp.err('23514', 'members_remain'), 'a room with someone else in it does not close');
SELECT pg_temp.leave('63', :'ra', :'phil') AS phil_left \gset
SELECT is(
  ARRAY[
    pg_temp.close('63', :'ra', :'lina'), pg_temp.close('63', :'ra', :'phil'), pg_temp.close('64', :'ra', :'lina'), pg_temp.close('62', :'rd', :'noah_d'),
    pg_temp.close('61', :'rc', :'lina'), pg_temp.close('61', gen_random_uuid()::text, :'lina'), pg_temp.close('61', :'ra', gen_random_uuid()::text),
    pg_temp.close('61', :'ra', NULL), pg_temp.close('61', NULL, :'lina')
  ],
  array_fill(pg_temp.err('42501', 'room_unavailable'), ARRAY[9]),
  'someone else, someone who left, a member, another room, an unknown one and none get one answer'
);
SELECT is(
  ARRAY[pg_temp.close('61', :'rd', :'lina_d'), pg_temp.close('64', :'rf', :'zoe_f')],
  array_fill(pg_temp.err('42501', 'room_unavailable'), ARRAY[2]),
  'a room handed over, and one still open, do not look closed'
);
SELECT is(
  ARRAY[pg_temp.close('66', :'ra', :'lina') ->> 'message', pg_temp.close('67', :'rb', :'omar') ->> 'message', pg_temp.run_as(NULL, 'SELECT * FROM public.close_room(NULL, NULL)') ->> 'code'],
  ARRAY['not_authenticated', 'not_authenticated', '42501'],
  'an anonymous sign-in, someone blocked and nobody are refused'
);
SELECT is(pg_temp.close('64', :'re', :'zoe_e'), pg_temp.err('23514', 'room_archived'), 'a room archived before keeps its last member');
CREATE FUNCTION pg_temp.fail() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'midway'; END $$;
GRANT EXECUTE ON FUNCTION pg_temp.fail() TO PUBLIC;
CREATE TRIGGER fail_trg AFTER UPDATE ON public.rooms FOR EACH ROW EXECUTE FUNCTION pg_temp.fail();
SELECT pg_temp.close('61', :'ra', :'lina') ->> 'message' AS at_room \gset
DROP TRIGGER fail_trg ON public.rooms;
CREATE TRIGGER fail_trg AFTER UPDATE ON public.memberships FOR EACH ROW EXECUTE FUNCTION pg_temp.fail();
SELECT pg_temp.close('61', :'ra', :'lina') ->> 'message' AS at_end \gset
DROP TRIGGER fail_trg ON public.memberships;
SELECT is(
  ARRAY[:'at_room', :'at_end', pg_temp.state(:'ra'), pg_temp.state(:'rb'), pg_temp.state(:'rd'), pg_temp.state(:'re'), pg_temp.state(:'rf')],
  ARRAY['midway', 'midway', 'open 1 1 live', 'open 2 0 live', 'open 2 0', 'closed 1 0', 'open 1 0'],
  'failing at the archive or at the departure, and after all this, every room is as it was'
);

-- ---------------------------------------------------------------------------
-- 2. Closing
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.reads('61', :'ra'), pg_temp.reads('63', :'ra')],
  ARRAY['1 1 1 1 1 2 1 1 1 1', '0 0 0 0 0 0 refused refused refused refused'],
  'before: Lina reads her room, Phil who left does not'
);
SELECT pg_temp.own('61') AS own61 \gset
SELECT pg_temp.own('63') AS own63 \gset
SELECT pg_temp.kept(:'ra') AS kept \gset
SELECT pg_temp.close('61', :'ra', :'lina') AS closed \gset
SELECT is(
  :'closed'::jsonb,
  (SELECT jsonb_build_array(jsonb_build_object('membership_id', m.id, 'ended_at', m.ended_at)) FROM public.memberships m JOIN public.rooms r ON r.id = m.room_id
    WHERE m.id = :'lina' AND m.end_reason = 'left' AND r.archived_at = m.ended_at),
  'Lina, alone, leaves: her membership ends at the instant the room is archived'
);
SELECT is(
  ARRAY[pg_temp.state(:'ra'), (SELECT outcome FROM public.join_requests WHERE id = :'request'), pg_temp.ask('68', :'la') ->> 'message'],
  ARRAY['closed 0 0 live', 'closed', 'invitation_unavailable'],
  'the request waiting is closed without a refusal, and the link opens nothing'
);
SELECT is(
  ARRAY[pg_temp.reads('61', :'ra'), pg_temp.reads('63', :'ra'), pg_temp.reads('68', :'ra')],
  array_fill('0 0 0 0 0 0 refused refused refused refused'::text, ARRAY[3]),
  'nobody reads the room any more: Lina, Phil who left before, and Max'
);
SELECT is(pg_temp.kept(:'ra'), :'kept'::jsonb, 'nothing of it is erased');
SELECT is(ARRAY[pg_temp.own('61'), pg_temp.own('63')], ARRAY[:'own61'::jsonb, :'own63'::jsonb], 'Lina and Phil keep everything of their own');
SELECT is(pg_temp.state(:'rc'), 'open 1 1 live', 'her other room keeps its link and its request, and stays open');
SELECT is(
  (SELECT jsonb_agg(r ->> 'room_name') FROM jsonb_array_elements(pg_temp.as_('61', 'SELECT * FROM public.list_resumes()')) r WHERE r ->> 'room_id' IS NOT NULL),
  '["Room c"]'::jsonb,
  'and is the only one Home still shows'
);
SELECT is(
  ARRAY[pg_temp.as_('61', 'SELECT * FROM public.create_room(%L, %L)', 'a', 'Room a') ->> 'message', pg_temp.as_('61', 'SELECT * FROM public.create_invitation(%L)', :'ra') ->> 'message'],
  ARRAY['room_unavailable', 'room_unavailable'],
  'neither the creation sent again nor a new link opens it'
);

-- ---------------------------------------------------------------------------
-- 3. Sending again, and the operations beside it
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.close('61', :'ra', :'lina'), pg_temp.leave('61', :'ra', :'lina'), pg_temp.hand('61', :'ra', :'lina', NULL)],
  ARRAY[:'closed'::jsonb, :'closed'::jsonb, pg_temp.err('42501', 'room_unavailable')],
  'closing again and leaving return the same row; handing over does not pretend to have worked'
);

-- ---------------------------------------------------------------------------
-- 4. Someone blocked is still there
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.close('65', :'rb', :'omar') ->> 'message', pg_temp.hand('65', :'rb', :'omar', NULL) ->> 'message', pg_temp.state(:'rb')],
  ARRAY['members_remain', 'no_successor', 'open 2 0 live'],
  'with only someone blocked, Omar can neither close the room nor hand it over'
);
SELECT pg_temp.remove('65', :'rb', :'bob') AS removed \gset
SELECT is(
  ARRAY[jsonb_typeof(pg_temp.close('65', :'rb', :'omar')), pg_temp.state(:'rb')],
  ARRAY['array', 'closed 0 0 ended'],
  'once he has removed them, he can close it'
);

SELECT * FROM finish();
ROLLBACK;
