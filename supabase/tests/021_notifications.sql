-- #62: someone removed from a room, or who now manages one, is told.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(23);

-- Room A: Lina, with Noah, Phil, Max and Bob, who is blocked. Room B: Lina and Max. Omar
-- creates his own room below. Ann signed in anonymously.
INSERT INTO auth.users (id, email, raw_user_meta_data, banned_until)
SELECT ('00000000-0000-4000-8000-0000000000' || who)::uuid, CASE WHEN who <> '76' THEN who || '-notify@example.test' END,
  jsonb_build_object('display_name', name), CASE WHEN who = '77' THEN 'infinity'::timestamptz END
FROM (VALUES ('71', 'Lina'), ('72', 'Noah'), ('73', 'Phil'), ('74', 'Max'), ('75', 'Omar'), ('76', 'Ann'), ('77', 'Bob')) p(who, name);

-- Runs one statement as a person, or without a session when the ID is NULL.
-- Returns the rows, or the whole error as the API would give it.
CREATE FUNCTION pg_temp.run_as(p_person uuid, p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_rows jsonb;
  v_code text; v_message text; v_detail text; v_hint text;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN p_person IS NULL THEN '' ELSE
    jsonb_build_object('sub', p_person, 'role', 'authenticated', 'is_anonymous', p_person = '00000000-0000-4000-8000-000000000076')::text END, true);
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
CREATE FUNCTION pg_temp.hand(p_who text, p_room text, p_membership text, p_successor text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, 'SELECT * FROM public.hand_over_room(%L, %L, %L)', p_room, p_membership, p_successor)
$$;
CREATE FUNCTION pg_temp.close(p_who text, p_room text, p_membership text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, 'SELECT * FROM public.close_room(%L, %L)', p_room, p_membership)
$$;
CREATE FUNCTION pg_temp.told(p_who text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, 'SELECT * FROM public.list_notifications()')
$$;
-- The same, short: what, which room, whether it opens, whether it is read. Newest first.
CREATE FUNCTION pg_temp.news(p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN COALESCE((
    SELECT string_agg(concat_ws(' ', n ->> 'kind', n ->> 'room_name', CASE WHEN n ->> 'room_id' IS NULL THEN 'shut' ELSE 'opens' END,
      CASE WHEN n ->> 'read_at' IS NULL THEN 'new' ELSE 'read' END), ', ' ORDER BY o)
    FROM jsonb_array_elements(r) WITH ORDINALITY e(n, o)), 'none') ELSE r ->> 'message' END
  FROM pg_temp.told(p_who) r
$$;
CREATE FUNCTION pg_temp.mark(p_who text, p_ids uuid[]) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN 'done' ELSE r ->> 'message' END
  FROM pg_temp.as_(p_who, 'SELECT public.mark_notifications_read(%L)', p_ids::text) r
$$;
CREATE FUNCTION pg_temp.membership(p_who text, p_room text) RETURNS text LANGUAGE sql AS $$
  SELECT id::text FROM public.memberships WHERE room_id = p_room::uuid AND right(member_id::text, 2) = p_who AND ended_at IS NULL
$$;
-- Someone comes in with a new link of the creator's.
CREATE FUNCTION pg_temp.come_in(p_creator text, p_who text, p_room text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  v_request text := pg_temp.ask(p_who, pg_temp.new_link(p_creator, p_room)) #>> '{0,request_id}';
BEGIN
  PERFORM pg_temp.as_(p_creator, 'SELECT * FROM public.answer_join_request(%L, true, (SELECT q.display_name FROM public.list_join_requests(%L) q WHERE q.id = %L))', v_request, p_room, v_request);
  RETURN pg_temp.membership(p_who, p_room);
END;
$$;

\set ra 40000000-0000-4000-8000-0000000000a0
\set rb 40000000-0000-4000-8000-0000000000b0
INSERT INTO public.rooms (id, name, creator_id, create_request_key, create_request_hash)
SELECT ('40000000-0000-4000-8000-0000000000' || room || '0')::uuid, 'Room ' || room, '00000000-0000-4000-8000-000000000071', room, encode(sha256(('Room ' || room)::bytea), 'hex')
FROM (VALUES ('a'), ('b')) r(room);
INSERT INTO public.memberships (room_id, member_id, role, display_name_snapshot, started_at)
SELECT ('40000000-0000-4000-8000-0000000000' || room || '0')::uuid, ('00000000-0000-4000-8000-0000000000' || who)::uuid,
  CASE who WHEN '71' THEN 'creator' ELSE 'member' END, name, '2026-01-01'
FROM (VALUES ('a', '71', 'Lina'), ('a', '72', 'Noah'), ('a', '73', 'Phil'), ('a', '74', 'Max'), ('a', '77', 'Bob'), ('b', '71', 'Lina'), ('b', '74', 'Max')) m(room, who, name);
SELECT pg_temp.membership('71', :'ra') AS lina, pg_temp.membership('72', :'ra') AS noah, pg_temp.membership('73', :'ra') AS phil,
  pg_temp.membership('74', :'ra') AS max, pg_temp.membership('77', :'ra') AS bob, pg_temp.membership('71', :'rb') AS lina_b, pg_temp.membership('74', :'rb') AS max_b \gset

-- ---------------------------------------------------------------------------
-- 1. What tells nobody
-- ---------------------------------------------------------------------------

SELECT pg_temp.as_('75', 'SELECT * FROM public.create_room(%L, %L)', 'n1', 'Omar''s') #>> '{0,id}' AS rx \gset
SELECT pg_temp.membership('75', :'rx') AS omar \gset
SELECT pg_temp.come_in('75', '72', :'rx') AS noah_x \gset
SELECT pg_temp.leave('72', :'rx', :'noah_x') AS noah_left \gset
SELECT pg_temp.remove('75', :'rx', :'noah_x') AS noah_removed \gset
SELECT is(
  :'noah_removed'::jsonb,
  (SELECT jsonb_build_array(jsonb_build_object('membership_id', id, 'ended_at', ended_at)) FROM public.memberships WHERE id = :'noah_x'),
  'who removes someone already gone gets the usual answer'
);
SELECT pg_temp.close('75', :'rx', :'omar') AS omar_closed \gset
UPDATE public.memberships SET display_name_snapshot = 'Phil', role = role, ended_at = ended_at, end_reason = end_reason;
SELECT is(
  ARRAY[(SELECT string_agg(end_reason, ' ' ORDER BY role DESC) FROM public.memberships WHERE room_id = :'rx'), (SELECT count(*)::text FROM public.notifications)],
  ARRAY['removed left', '0'],
  'creating, coming in, leaving, being removed after having left, closing and any other change tell nobody'
);

-- ---------------------------------------------------------------------------
-- 2. A removal
-- ---------------------------------------------------------------------------

SELECT pg_temp.remove('71', :'ra', :'noah') AS removed \gset
SELECT is(
  pg_temp.told('72'),
  (SELECT jsonb_build_array(jsonb_build_object('id', id, 'kind', 'removed_from_room', 'room_name', 'Room a', 'room_id', NULL, 'created_at', created_at, 'read_at', NULL))
    FROM public.notifications WHERE membership_id = :'noah'),
  'Noah, removed, is told: the name of the room, and nothing that opens it'
);
SELECT is(
  ARRAY[:'removed'::jsonb, pg_temp.remove('71', :'ra', :'noah')],
  array_fill((SELECT jsonb_build_array(jsonb_build_object('membership_id', id, 'ended_at', ended_at)) FROM public.memberships WHERE id = :'noah'), ARRAY[2]),
  'Lina gets the answer she always got, twice'
);
SELECT is(
  ARRAY[pg_temp.news('72'), pg_temp.news('71'), pg_temp.news('73'), pg_temp.news('74'), pg_temp.as_('72', 'SELECT id FROM public.rooms')::text],
  ARRAY['removed_from_room Room a shut new', 'none', 'none', 'none', '[]'],
  'once only, nobody else is told, and Noah reads no room'
);

-- ---------------------------------------------------------------------------
-- 3. A handover
-- ---------------------------------------------------------------------------

SELECT pg_temp.hand('71', :'ra', :'lina', :'phil') AS handed \gset
SELECT is(pg_temp.hand('71', :'ra', :'lina', :'max'), :'handed'::jsonb, 'a handover sent again answers the same');
SELECT is(
  ARRAY[pg_temp.news('73'), pg_temp.told('73') #>> '{0,room_id}', pg_temp.news('71'), pg_temp.news('74')],
  ARRAY['became_creator Room a opens new', :'ra', 'none', 'none'],
  'Phil is told once that he manages the room, and can open it; Lina and Max are not told'
);
SELECT pg_temp.come_in('73', '72', :'ra') AS noah_back \gset
SELECT is(pg_temp.news('72'), 'removed_from_room Room a shut new', 'coming back tells nothing, and the old removal opens nothing');
SELECT pg_temp.remove('73', :'ra', :'noah_back') AS removed_again \gset
SELECT is(
  ARRAY[pg_temp.news('72'), (pg_temp.told('72') #>> '{0,id}')],
  ARRAY['removed_from_room Room a shut new, removed_from_room Room a shut new', (SELECT id::text FROM public.notifications WHERE membership_id = :'noah_back')],
  'removed a second time, he is told a second time, the newest first'
);
SELECT pg_temp.hand('73', :'ra', :'phil', NULL) AS handed_again \gset
SELECT is(
  ARRAY[pg_temp.news('73'), pg_temp.news('74')],
  ARRAY['none', 'became_creator Room a opens new'],
  'once Phil has left, his no longer shows the name of the room; Max, who takes over, is told'
);
UPDATE public.rooms SET name = 'Renamed' WHERE id = :'ra';
SELECT is(pg_temp.told('72') #>> '{0,room_name}', 'Room a', 'a new name does not reach someone removed before');

-- ---------------------------------------------------------------------------
-- 4. Who is refused
-- ---------------------------------------------------------------------------

SELECT pg_temp.remove('74', :'ra', :'bob') AS bob_removed \gset
SELECT is(
  ARRAY[pg_temp.news('77'), pg_temp.mark('77', '{}'), pg_temp.news('76'), pg_temp.mark('76', '{}'),
    pg_temp.run_as(NULL, 'SELECT * FROM public.list_notifications()') ->> 'code', pg_temp.run_as(NULL, 'SELECT public.mark_notifications_read(NULL)') ->> 'code'],
  ARRAY['not_authenticated', 'not_authenticated', 'not_authenticated', 'not_authenticated', '42501', '42501'],
  'someone blocked, an anonymous sign-in and nobody read and mark nothing'
);
UPDATE auth.users SET banned_until = NULL WHERE id = '00000000-0000-4000-8000-000000000077';
SELECT is(pg_temp.news('77'), 'removed_from_room Renamed shut new', 'Bob, unblocked, finds what happened meanwhile');
SELECT is(
  ARRAY(SELECT pg_temp.as_('72', q) ->> 'message' FROM unnest(ARRAY[
    'SELECT id FROM public.notifications', 'INSERT INTO public.notifications DEFAULT VALUES', 'UPDATE public.notifications SET read_at = NULL', 'DELETE FROM public.notifications'
  ]) q),
  array_fill('permission denied for table notifications'::text, ARRAY[4]),
  'nobody reaches the table itself'
);

-- ---------------------------------------------------------------------------
-- 5. Marking as read
-- ---------------------------------------------------------------------------

SELECT pg_temp.told('72') #>> '{0,id}' AS n1, pg_temp.told('72') #>> '{1,id}' AS n2, pg_temp.told('74') #>> '{0,id}' AS n_max \gset
SELECT is(
  ARRAY[pg_temp.mark('72', NULL), pg_temp.mark('72', '{}'), pg_temp.mark('72', ARRAY[NULL, gen_random_uuid()]), pg_temp.mark('72', ARRAY[:'n_max']::uuid[]),
    pg_temp.mark('72', array_fill(:'n1'::uuid, ARRAY[51])), pg_temp.news('72'), pg_temp.news('74')],
  ARRAY['done', 'done', 'done', 'done', 'too_many_notifications', 'removed_from_room Room a shut new, removed_from_room Room a shut new', 'became_creator Room a opens new'],
  'none, an unknown one and someone else''s change nothing and look the same; more than 50 are refused'
);
SELECT is(
  ARRAY[pg_temp.mark('72', array_fill(:'n1'::uuid, ARRAY[50])), pg_temp.news('72')],
  ARRAY['done', 'removed_from_room Room a shut read, removed_from_room Room a shut new'],
  'one sent fifty times is read, the other is not'
);
SELECT read_at AS first_read FROM public.notifications WHERE id = :'n1' \gset
-- On its own: a statement does not see what it has itself changed.
SELECT pg_temp.mark('72', ARRAY[:'n1', :'n2', :'n_max']::uuid[]) AS marked_both \gset
SELECT is(
  ARRAY[:'marked_both', pg_temp.news('72'), (SELECT read_at::text FROM public.notifications WHERE id = :'n1'), pg_temp.news('74')],
  ARRAY['done', 'removed_from_room Room a shut read, removed_from_room Room a shut read', :'first_read', 'became_creator Room a opens new'],
  'marking both keeps the first date, and leaves that of Max alone'
);
INSERT INTO public.notifications (membership_id, kind, room_name, created_at)
SELECT :'noah', 'removed_from_room', 'Old ' || n, clock_timestamp() - n * interval '1 day' FROM generate_series(1, 60) n;
SELECT is(
  (SELECT concat_ws(' ', count(*), min(n ->> 'created_at') = (SELECT to_jsonb(created_at) #>> '{}' FROM public.notifications WHERE room_name = 'Old 48')) FROM jsonb_array_elements(pg_temp.told('72')) n),
  '50 t',
  'the newest fifty are listed'
);

-- ---------------------------------------------------------------------------
-- 6. Ninety days
-- ---------------------------------------------------------------------------

DELETE FROM public.notifications WHERE room_name LIKE 'Old %';
CREATE FUNCTION pg_temp.kept(p_name text) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(right(m.member_id::text, 2) || ' ' || n.room_name, ', ' ORDER BY m.member_id, n.room_name)
  FROM public.notifications n JOIN public.memberships m ON m.id = n.membership_id WHERE n.room_name LIKE p_name
$$;
INSERT INTO public.notifications (membership_id, kind, room_name, created_at, read_at)
SELECT membership, 'removed_from_room', name, clock_timestamp() - age, CASE WHEN name = 'Past read' THEN clock_timestamp() END
FROM (VALUES (:'noah'::uuid), (:'bob'), (:'max_b')) m(membership),
  (VALUES ('Past', interval '90 days 1 minute'), ('Past read', interval '91 days'), ('Recent', interval '89 days 23 hours')) o(name, age);
SELECT is(
  ARRAY(SELECT n ->> 'room_name' FROM jsonb_array_elements(pg_temp.told('72')) n),
  ARRAY['Room a', 'Room a', 'Recent'],
  'after 90 days, read or not, one is no longer listed'
);
SELECT is(
  pg_temp.kept('%ec%') || ' / ' || pg_temp.kept('Past%'),
  '72 Recent, 74 Recent, 77 Recent / 74 Past, 74 Past read, 77 Past, 77 Past read',
  'Noah has read his list: his old ones are erased, and nobody else''s'
);
SELECT is(
  (SELECT string_agg(provolatile::text, '' ORDER BY proname) FROM pg_proc WHERE oid IN ('public.list_notifications()'::regprocedure, 'public.mark_notifications_read(uuid[])'::regprocedure)),
  'vv',
  'both write, and say so: the API does not run them in a read-only transaction'
);
SELECT pg_temp.remove('71', :'rb', :'max_b') AS max_removed \gset
SELECT is(
  ARRAY[pg_temp.kept('Past%'), pg_temp.kept('Recent'), pg_temp.kept('Room b')],
  ARRAY['77 Past, 77 Past read', '72 Recent, 74 Recent, 77 Recent', '74 Room b'],
  'Max receives one: his old ones are erased; Bob, who does neither, keeps his'
);
SELECT pg_temp.come_in('71', '74', :'rb') AS max_b \gset

-- ---------------------------------------------------------------------------
-- 7. Together or not at all
-- ---------------------------------------------------------------------------

SELECT pg_temp.new_link('71', :'rb') AS link_b \gset
SELECT jsonb_agg(to_jsonb(m) ORDER BY id) AS before_b FROM public.memberships m WHERE room_id = :'rb' \gset
CREATE FUNCTION pg_temp.fail() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'midway'; END $$;
GRANT EXECUTE ON FUNCTION pg_temp.fail() TO PUBLIC;
CREATE TRIGGER fail_trg BEFORE INSERT ON public.notifications FOR EACH ROW EXECUTE FUNCTION pg_temp.fail();
SELECT pg_temp.remove('71', :'rb', :'max_b') ->> 'message' AS at_removal \gset
SELECT pg_temp.hand('71', :'rb', :'lina_b', NULL) ->> 'message' AS at_handover \gset
DROP TRIGGER fail_trg ON public.notifications;
SELECT is(
  ARRAY[:'at_removal', :'at_handover', pg_temp.links(:'rb'), (SELECT jsonb_agg(to_jsonb(m) ORDER BY id)::text FROM public.memberships m WHERE room_id = :'rb')],
  ARRAY['midway', 'midway', 'ended live', :'before_b'],
  'if telling them fails, the removal and the handover have not happened'
);

SELECT * FROM finish();
ROLLBACK;
