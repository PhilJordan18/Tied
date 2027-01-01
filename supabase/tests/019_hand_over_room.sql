-- #63: the creator leaves, and a member takes over.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(36);

-- Room A: Lina created it; Bob (blocked), Phil then Noah joined. Max asks to join.
-- Room B: Omar and Bob. Room C: Omar, then Phil and Noah on the same date; Zoe joined
-- first, left, and came back last. Ann signed in anonymously.
INSERT INTO auth.users (id, email, raw_user_meta_data, banned_until)
SELECT ('00000000-0000-4000-8000-0000000000' || who)::uuid, CASE WHEN who <> '66' THEN who || '-hand@example.test' END,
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
-- "ok" or the message of the refusal; whatever the call did is undone.
CREATE FUNCTION pg_temp.try(p_who text, p_sql text, VARIADIC p_args text[]) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v_answer jsonb;
BEGIN
  BEGIN
    v_answer := pg_temp.as_(p_who, p_sql, VARIADIC p_args);
    RAISE EXCEPTION 'undo';
  EXCEPTION WHEN raise_exception THEN NULL;
  END;
  RETURN CASE WHEN jsonb_typeof(v_answer) = 'array' THEN 'ok' ELSE v_answer ->> 'message' END;
END;
$$;
-- What only the creator does: list, make and end a link, read and answer a request, remove
-- a member, take out someone else's proposal, start a title again.
CREATE FUNCTION pg_temp.rights(p_who text, p_link text, p_request text, p_member text, p_entry text) RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws(' ',
    pg_temp.try(p_who, 'SELECT * FROM public.list_invitations(%L)', '40000000-0000-4000-8000-0000000000a0'),
    pg_temp.try(p_who, 'SELECT * FROM public.create_invitation(%L)', '40000000-0000-4000-8000-0000000000a0'),
    pg_temp.try(p_who, 'SELECT * FROM public.revoke_invitation(%L)', p_link),
    pg_temp.try(p_who, 'SELECT * FROM public.list_join_requests(%L)', '40000000-0000-4000-8000-0000000000a0'),
    pg_temp.try(p_who, 'SELECT * FROM public.answer_join_request(%L, true, %L)', p_request, 'Max'),
    pg_temp.try(p_who, 'SELECT * FROM public.remove_member(%L, %L)', '40000000-0000-4000-8000-0000000000a0', p_member),
    pg_temp.try(p_who, 'SELECT public.withdraw_title(%L, %L)', '40000000-0000-4000-8000-0000000000a0', p_entry),
    pg_temp.try(p_who, 'SELECT * FROM public.start_room_rewatch(%L, %L)', '40000000-0000-4000-8000-0000000000a0',
      (SELECT id::text FROM public.collective_cycles WHERE room_id = '40000000-0000-4000-8000-0000000000a0' AND work_id = '10000000-0000-4000-8000-000000000064')))
$$;
-- The open memberships of a room, oldest first, the creator with a star.
CREATE FUNCTION pg_temp.people(p_room text) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(display_name_snapshot || CASE role WHEN 'creator' THEN '*' ELSE '' END, ' ' ORDER BY started_at, id)
  FROM public.memberships WHERE room_id = p_room::uuid AND ended_at IS NULL
$$;
-- What those who stay read, but for the roles and the creator's rights on the playlist.
CREATE FUNCTION pg_temp.room(p_who text, p_room text, p_cycle text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_array(
    pg_temp.as_(p_who, 'SELECT session_id, work_id, cycle_id, cycle_number, confirmed_at, episode_ordinals, attended, other_attendee_names FROM public.list_room_sessions(%L, NULL)', p_room),
    pg_temp.as_(p_who, 'SELECT entry_id, work_id, proposer_display_name, created_at FROM public.list_playlist(%L)', p_room),
    pg_temp.as_(p_who, 'SELECT * FROM public.get_current_title(%L)', p_room),
    pg_temp.as_(p_who, 'SELECT * FROM public.get_cycle_progress(%L) WHERE display_name <> %L', p_cycle, 'Lina'),
    pg_temp.as_(p_who, 'SELECT * FROM public.list_catch_ups()'))
$$;

\set ra 40000000-0000-4000-8000-0000000000a0
\set rb 40000000-0000-4000-8000-0000000000b0
\set rc 40000000-0000-4000-8000-0000000000c0
\set lina 50000000-0000-4000-8000-0000000000a1
\set noah 50000000-0000-4000-8000-0000000000a2
\set phil 50000000-0000-4000-8000-0000000000a3
\set bob 50000000-0000-4000-8000-0000000000a7
\set omar_b 50000000-0000-4000-8000-0000000000b5
\set omar_c 50000000-0000-4000-8000-0000000000c5
INSERT INTO public.rooms (id, name, creator_id, create_request_key, create_request_hash) VALUES
  (:'ra', 'Room A', '00000000-0000-4000-8000-000000000061', 'first', encode(sha256('Room A'), 'hex')),
  (:'rb', 'Room B', '00000000-0000-4000-8000-000000000065', NULL, NULL), (:'rc', 'Room C', '00000000-0000-4000-8000-000000000065', NULL, NULL);
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at, ended_at, end_reason)
SELECT ('50000000-0000-4000-8000-0000000000' || id)::uuid, ('40000000-0000-4000-8000-0000000000' || left(id, 1) || '0')::uuid,
  ('00000000-0000-4000-8000-00000000006' || who)::uuid, role, name, started::timestamptz, ended::timestamptz, reason
FROM (VALUES
  ('a1', '1', 'creator', 'Lina', '2026-01-01', NULL, NULL), ('a7', '7', 'member', 'Bob', '2026-01-02', NULL, NULL),
  ('a3', '3', 'member', 'Phil', '2026-01-03', NULL, NULL), ('a2', '2', 'member', 'Noah', '2026-01-04', NULL, NULL),
  ('b5', '5', 'creator', 'Omar', '2026-01-01', NULL, NULL), ('b7', '7', 'member', 'Bob', '2026-01-02', NULL, NULL),
  ('c5', '5', 'creator', 'Omar', '2026-01-01', NULL, NULL), ('c0', '4', 'member', 'Zoe', '2026-01-02', '2026-01-03', 'left'),
  -- As when a room is closed (#64): it must not pass for a handover either.
  ('c9', '4', 'creator', 'Zoe', '2025-01-02', '2025-01-03', 'left'),
  ('c3', '3', 'member', 'Phil', '2026-01-04', NULL, NULL), ('c2', '2', 'member', 'Noah', '2026-01-04', NULL, NULL),
  ('c4', '4', 'member', 'Zoe', '2026-01-05', NULL, NULL)
) m(id, who, role, name, started, ended, reason);
INSERT INTO public.works (id, kind, title, airing) VALUES
  ('10000000-0000-4000-8000-000000000061', 'series', 'Series', false), ('10000000-0000-4000-8000-000000000062', 'film', 'Film', NULL),
  ('10000000-0000-4000-8000-000000000063', 'film', 'Film 2', NULL), ('10000000-0000-4000-8000-000000000064', 'film', 'Film 3', NULL);
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
SELECT ('20000000-0000-4000-8000-00000000006' || n)::uuid, '10000000-0000-4000-8000-000000000061'::uuid, 'regular', 1, n, n FROM generate_series(1, 4) n
UNION ALL SELECT '20000000-0000-4000-8000-000000000069'::uuid, '10000000-0000-4000-8000-000000000062'::uuid, 'film', NULL, NULL, 1
UNION ALL SELECT '20000000-0000-4000-8000-000000000068'::uuid, '10000000-0000-4000-8000-000000000063'::uuid, 'film', NULL, NULL, 1
UNION ALL SELECT '20000000-0000-4000-8000-000000000067'::uuid, '10000000-0000-4000-8000-000000000064'::uuid, 'film', NULL, NULL, 1;

SELECT pg_temp.as_('61', 'SELECT * FROM public.propose_title(%L, %L)', :'ra', '10000000-0000-4000-8000-000000000061') -> 0 ->> 'entry_id' AS current \gset
SELECT pg_temp.as_('61', 'SELECT * FROM public.start_title(%L, %L)', :'ra', :'current') AS started \gset
SELECT pg_temp.as_('62', 'SELECT * FROM public.propose_title(%L, %L)', :'ra', '10000000-0000-4000-8000-000000000062') -> 0 ->> 'entry_id' AS of_noah \gset
SELECT pg_temp.as_('63', 'SELECT * FROM public.propose_title(%L, %L)', :'ra', '10000000-0000-4000-8000-000000000063') -> 0 ->> 'entry_id' AS of_phil \gset
SELECT public.start_next_cycle(:'ra', '10000000-0000-4000-8000-000000000061', '00000000-0000-4000-8000-000000000061') AS cycle \gset
-- The room has finished a film: it can watch it again.
SELECT pg_temp.as_('61', 'SELECT * FROM public.confirm_watch_session(%L, %L, NULL, %L, ARRAY[%L]::uuid[], %L, 1)', :'ra', '10000000-0000-4000-8000-000000000064', 's0', '20000000-0000-4000-8000-000000000067', format('{%s,%s,%s}', :'lina', :'noah', :'phil')) AS s0 \gset
-- Phil missed the second evening: he has something to catch up.
SELECT pg_temp.as_('61', 'SELECT * FROM public.confirm_watch_session(%L, %L, %L, %L, ARRAY[%L]::uuid[], %L, 1)', :'ra', '10000000-0000-4000-8000-000000000061', :'cycle', 's1', '20000000-0000-4000-8000-000000000061', format('{%s,%s,%s}', :'lina', :'noah', :'phil')) AS s1 \gset
SELECT pg_temp.as_('61', 'SELECT * FROM public.confirm_watch_session(%L, %L, %L, %L, ARRAY[%L]::uuid[], %L, 2)', :'ra', '10000000-0000-4000-8000-000000000061', :'cycle', 's2', '20000000-0000-4000-8000-000000000062', format('{%s,%s}', :'lina', :'noah')) AS s2 \gset
SELECT pg_temp.new_link('61', :'ra') AS la \gset
SELECT id AS link FROM public.invitations WHERE room_id = :'ra' \gset
SELECT pg_temp.ask('68', :'la') -> 0 ->> 'request_id' AS request \gset
SELECT pg_temp.new_link('65', :'rb') AS lb \gset

-- ---------------------------------------------------------------------------
-- 1. Who can hand over what, to whom
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[
    pg_temp.hand('63', :'ra', :'lina', :'phil'), pg_temp.hand('63', :'ra', :'phil', :'noah'), pg_temp.hand('64', :'ra', :'lina', NULL), pg_temp.hand('65', :'ra', :'lina', NULL),
    pg_temp.hand('61', :'rb', :'lina', NULL), pg_temp.hand('65', :'rb', :'omar_c', NULL), pg_temp.hand('61', gen_random_uuid()::text, :'lina', NULL),
    pg_temp.hand('61', :'ra', gen_random_uuid()::text, NULL), pg_temp.hand('61', :'ra', NULL, NULL), pg_temp.hand('61', NULL, :'lina', NULL)
  ],
  array_fill(pg_temp.err('42501', 'room_unavailable'), ARRAY[10]),
  'a member, someone outside, another creator, another room, an unknown one and none get one answer'
);
SELECT is(
  ARRAY[pg_temp.hand('64', :'rc', '50000000-0000-4000-8000-0000000000c0', NULL), pg_temp.hand('64', :'rc', '50000000-0000-4000-8000-0000000000c9', NULL)],
  array_fill(pg_temp.err('42501', 'room_unavailable'), ARRAY[2]),
  'an old membership ended by leaving does not look like a handover'
);
SELECT is(
  ARRAY[pg_temp.hand('66', :'ra', :'lina', NULL) ->> 'message', pg_temp.hand('67', :'ra', :'lina', NULL) ->> 'message', pg_temp.run_as(NULL, 'SELECT * FROM public.hand_over_room(NULL, NULL, NULL)') ->> 'code'],
  ARRAY['not_authenticated', 'not_authenticated', '42501'],
  'an anonymous sign-in, someone blocked and nobody are refused'
);
SELECT is(
  ARRAY[
    pg_temp.hand('61', :'ra', :'lina', :'bob'), pg_temp.hand('61', :'ra', :'lina', :'lina'), pg_temp.hand('61', :'ra', :'lina', '50000000-0000-4000-8000-0000000000c2'),
    pg_temp.hand('61', :'ra', :'lina', gen_random_uuid()::text), pg_temp.hand('65', :'rc', :'omar_c', '50000000-0000-4000-8000-0000000000c0')
  ],
  array_fill(pg_temp.err('22023', 'member_unavailable'), ARRAY[5]),
  'someone blocked, oneself, a member of another room, someone unknown and someone who left cannot be chosen'
);
SELECT is(pg_temp.hand('65', :'rb', :'omar_b', NULL), pg_temp.err('23514', 'no_successor'), 'nobody takes over when only someone blocked remains');
SELECT is(pg_temp.leave('61', :'ra', :'lina'), pg_temp.err('23514', 'creator_cannot_leave'), 'leaving the ordinary way is still refused');
CREATE FUNCTION pg_temp.fail() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'midway'; END $$;
GRANT EXECUTE ON FUNCTION pg_temp.fail() TO PUBLIC;
CREATE TRIGGER fail_trg AFTER UPDATE ON public.invitations FOR EACH ROW EXECUTE FUNCTION pg_temp.fail();
SELECT pg_temp.hand('61', :'ra', :'lina', :'phil') ->> 'message' AS at_link \gset
DROP TRIGGER fail_trg ON public.invitations;
CREATE TRIGGER fail_trg AFTER UPDATE ON public.memberships FOR EACH ROW WHEN (NEW.ended_at IS NOT NULL) EXECUTE FUNCTION pg_temp.fail();
SELECT pg_temp.hand('61', :'ra', :'lina', :'phil') ->> 'message' AS at_end \gset
DROP TRIGGER fail_trg ON public.memberships;
CREATE TRIGGER fail_trg AFTER UPDATE ON public.memberships FOR EACH ROW WHEN (NEW.role IS DISTINCT FROM OLD.role) EXECUTE FUNCTION pg_temp.fail();
SELECT pg_temp.hand('61', :'ra', :'lina', :'phil') ->> 'message' AS at_role \gset
DROP TRIGGER fail_trg ON public.memberships;
SELECT is(ARRAY[:'at_link', :'at_end', :'at_role'], ARRAY['midway', 'midway', 'midway'], 'it fails at the link, at the departure and at the role');
SELECT is(
  ARRAY[pg_temp.people(:'ra'), pg_temp.people(:'rb'), pg_temp.people(:'rc'), pg_temp.links(:'ra'), pg_temp.waiting('61', :'ra')::text],
  ARRAY['Lina* Bob Phil Noah', 'Omar* Bob', 'Omar* Noah Phil Zoe', 'live', '["Max"]'],
  'after all this, the people, the link and the request are as they were'
);

-- ---------------------------------------------------------------------------
-- 2. A member is chosen
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.rights('61', :'link', :'request', :'noah', :'of_phil'), pg_temp.rights('62', :'link', :'request', :'phil', :'of_phil'), pg_temp.rights('63', :'link', :'request', :'noah', :'of_noah')],
  ARRAY['ok ok ok ok ok ok ok ok'] || array_fill('room_unavailable room_unavailable room_unavailable room_unavailable room_unavailable room_unavailable proposal_not_yours room_unavailable'::text, ARRAY[2]),
  'before: Lina has every right of the creator, Noah and Phil none'
);
SELECT pg_temp.as_('62', 'SELECT can_withdraw AS c FROM public.list_playlist(%L) ORDER BY entry_id = %L', :'ra', :'of_phil') AS offered \gset
SELECT pg_temp.own('61') AS own61 \gset
SELECT pg_temp.own('62') AS own62 \gset
SELECT pg_temp.room('62', :'ra', :'cycle') AS room62 \gset
SELECT pg_temp.room('63', :'ra', :'cycle') AS room63 \gset
SELECT is(
  ARRAY[jsonb_array_length(:'room63'::jsonb -> 0), jsonb_array_length(:'room63'::jsonb -> 1), jsonb_array_length(:'room63'::jsonb -> 2), jsonb_array_length(:'room63'::jsonb -> 3), jsonb_array_length(:'room63'::jsonb -> 4), jsonb_array_length(:'own61'::jsonb -> 3)],
  ARRAY[3, 2, 1, 3, 1, 3],
  'there is something to compare: evenings, playlist, title, progress, a gap, and what Lina watched'
);
SELECT pg_temp.hand('61', :'ra', :'lina', :'noah') AS handed \gset
SELECT is(
  :'handed'::jsonb,
  (SELECT jsonb_build_array(jsonb_build_object('membership_id', id, 'ended_at', ended_at)) FROM public.memberships WHERE id = :'lina' AND end_reason = 'succession'),
  'Lina hands the room over to Noah'
);
SELECT is(pg_temp.people(:'ra'), 'Bob Phil Noah*', 'Noah, chosen, not the oldest, is the creator, and nobody else moves');
SELECT is((SELECT creator_id::text FROM public.rooms WHERE id = :'ra'), '00000000-0000-4000-8000-000000000061', 'the room still says who created it');
SELECT is(
  ARRAY[pg_temp.links(:'ra'), pg_temp.waiting('62', :'ra')::text, (SELECT outcome FROM public.join_requests WHERE id = :'request'), pg_temp.links(:'rb')],
  ARRAY['ended', '[]', 'closed', 'live'],
  'the link and the request waiting on it end, without a refusal; the link of another room stays'
);
SELECT is(
  ARRAY[pg_temp.room('62', :'ra', :'cycle'), pg_temp.room('63', :'ra', :'cycle')],
  ARRAY[:'room62'::jsonb, :'room63'::jsonb],
  'Noah and Phil read the same evenings, playlist, title, progress and gap as before'
);
SELECT is(
  jsonb_set(pg_temp.own('62'), '{1,0,role}', '"member"'),
  :'own62'::jsonb,
  'the membership of Noah is the same, but for the role, and so is his history'
);
SELECT is(pg_temp.own('61'), :'own61'::jsonb, 'Lina keeps everything of her own');
SELECT is(
  ARRAY[(SELECT count(*) FROM jsonb_array_elements(pg_temp.as_('61', 'SELECT * FROM public.list_resumes()')) r WHERE r ->> 'room_id' IS NOT NULL),
    jsonb_array_length(pg_temp.as_('61', 'SELECT id FROM public.rooms')), jsonb_array_length(pg_temp.as_('61', 'SELECT id FROM public.watch_sessions')), jsonb_array_length(pg_temp.as_('61', 'SELECT id FROM public.playlist_entries'))],
  ARRAY[0, 0, 0, 0]::bigint[],
  'and reads nothing more of the room'
);
SELECT pg_temp.new_link('62', :'ra') AS la2 \gset
SELECT id AS link2 FROM public.invitations WHERE room_id = :'ra' AND revoked_at IS NULL \gset
SELECT is(pg_temp.ask('68', :'la') ->> 'message', 'invitation_unavailable', 'the link of Lina no longer works');
SELECT pg_temp.ask('68', :'la2') -> 0 ->> 'request_id' AS request2 \gset
SELECT is(
  pg_temp.rights('62', :'link2', :'request2', :'phil', :'of_phil'),
  'ok ok ok ok ok ok ok ok',
  'Noah has every right of the creator, and Max can ask again with his link'
);
SELECT is(
  ARRAY[:'offered'::jsonb, pg_temp.as_('62', 'SELECT can_withdraw AS c FROM public.list_playlist(%L) ORDER BY entry_id = %L', :'ra', :'of_phil')],
  ARRAY['[{"c": true}, {"c": false}]', '[{"c": true}, {"c": true}]']::jsonb[],
  'and the playlist now offers him to take out the proposal of Phil too'
);
SELECT is(
  pg_temp.rights('61', :'link2', :'request2', :'phil', :'of_phil'),
  'room_unavailable room_unavailable room_unavailable room_unavailable room_unavailable room_unavailable room_unavailable room_unavailable',
  'Lina has none, with the same session'
);
SELECT is(
  pg_temp.rights('63', :'link2', :'request2', :'noah', :'of_noah'),
  'room_unavailable room_unavailable room_unavailable room_unavailable room_unavailable room_unavailable proposal_not_yours room_unavailable',
  'nor has Phil'
);
SELECT is(
  pg_temp.as_('61', 'SELECT * FROM public.create_room(%L, %L)', 'first', 'Room A') ->> 'message',
  'room_unavailable',
  'the creation sent again does not give the room back'
);

-- ---------------------------------------------------------------------------
-- 3. Sending again, and coming back
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.hand('61', :'ra', :'lina', :'noah'), pg_temp.hand('61', :'ra', :'lina', :'phil'), pg_temp.hand('61', :'ra', :'lina', NULL), to_jsonb(pg_temp.people(:'ra')), to_jsonb(pg_temp.links(:'ra'))],
  ARRAY[:'handed'::jsonb, :'handed'::jsonb, :'handed'::jsonb, '"Bob Phil Noah*"', '"ended live"'],
  'sent again, with another name too, it returns the same row and changes nothing'
);
SELECT is(pg_temp.leave('61', :'ra', :'lina'), :'handed'::jsonb, 'so does leaving with the old membership');
SELECT pg_temp.ask('61', :'la2') -> 0 ->> 'request_id' AS back \gset
SELECT is(pg_temp.answer('62', :'back', 'true', 'Lina') -> 0 ->> 'outcome', 'accepted', 'Lina asks to come back, and Noah decides');
SELECT is(pg_temp.people(:'ra'), 'Bob Phil Noah* Lina', 'she is back as a member');
SELECT is(
  ARRAY[pg_temp.hand('61', :'ra', :'lina', :'phil'), to_jsonb(pg_temp.people(:'ra'))],
  ARRAY[:'handed'::jsonb, '"Bob Phil Noah* Lina"'],
  'the first request, arriving late, moves neither her nor Noah'
);
SELECT is(
  ARRAY[pg_temp.remove('62', :'ra', :'lina') ->> 'message', pg_temp.people(:'ra'), pg_temp.links(:'ra')],
  ARRAY['creator_not_removable', 'Bob Phil Noah* Lina', 'ended live'],
  'removing her old membership is refused, and changes nothing'
);
SELECT id AS lina2 FROM public.memberships WHERE room_id = :'ra' AND member_id = '00000000-0000-4000-8000-000000000061' AND ended_at IS NULL \gset
SELECT pg_temp.remove('62', :'ra', :'lina2') AS removed \gset
SELECT is(
  ARRAY[pg_temp.people(:'ra'), pg_temp.links(:'ra'), pg_temp.hand('61', :'ra', :'lina2', NULL) ->> 'message'],
  ARRAY['Bob Phil Noah*', 'ended ended', 'room_unavailable'],
  'she is removed through the new one, which is no handover either'
);

-- ---------------------------------------------------------------------------
-- 4. Nobody is chosen
-- ---------------------------------------------------------------------------

SELECT pg_temp.hand('62', :'ra', :'noah', NULL) AS second \gset
SELECT is(pg_temp.people(:'ra'), 'Bob Phil*', 'the oldest takes over, someone blocked aside');
SELECT is(pg_temp.hand('63', :'ra', :'phil', NULL), pg_temp.err('23514', 'no_successor'), 'then nobody is left who can');
SELECT pg_temp.as_('65', 'SELECT display_name FROM public.list_room_members(%L) WHERE role = %L', :'rc', 'member') -> 0 ->> 'display_name' AS first_listed \gset
SELECT pg_temp.hand('65', :'rc', :'omar_c', NULL) AS third \gset
SELECT is(
  ARRAY[:'first_listed', pg_temp.people(:'rc')],
  ARRAY['Noah', 'Noah* Phil Zoe'],
  'on the same date, the one listed first; someone who came back counts from their return'
);

-- ---------------------------------------------------------------------------
-- 5. Archived room
-- ---------------------------------------------------------------------------

UPDATE public.rooms SET archived_at = now() WHERE id IN (:'ra', :'rc');
SELECT is(
  ARRAY[pg_temp.hand('62', :'rc', '50000000-0000-4000-8000-0000000000c2', NULL) ->> 'message', pg_temp.people(:'rc')],
  ARRAY['room_archived', 'Noah* Phil Zoe'],
  'an archived room keeps its creator'
);
SELECT is(pg_temp.hand('61', :'ra', :'lina', NULL), :'handed'::jsonb, 'someone who had handed it over before gets the same row');

SELECT * FROM finish();
ROLLBACK;
