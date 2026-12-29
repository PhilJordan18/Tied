-- #60: a room is archived when another member agrees, or at once by someone alone.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(44);

-- Lina runs every room below, with Noah, Phil and Max in some. Zoe comes in later. Omar is
-- in no room. Ann signed in anonymously, and is a member of room 1 on purpose.
INSERT INTO auth.users (id, email, raw_user_meta_data)
SELECT ('00000000-0000-4000-8000-0000000000' || who)::uuid, CASE WHEN who <> 'a6' THEN who || '-archive@example.test' END, jsonb_build_object('display_name', name)
FROM (VALUES ('a1', 'Lina'), ('a2', 'Noah'), ('a3', 'Phil'), ('a4', 'Max'), ('a5', 'Omar'), ('a6', 'Ann'), ('a7', 'Zoe')) p(who, name);

-- Runs one statement as a person, or without a session when the ID is NULL.
-- Returns the rows, or the whole error as the API would give it.
CREATE FUNCTION pg_temp.run_as(p_person uuid, p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_rows jsonb;
  v_code text; v_message text; v_detail text; v_hint text;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN p_person IS NULL THEN '' ELSE
    jsonb_build_object('sub', p_person, 'role', 'authenticated', 'is_anonymous', p_person = '00000000-0000-4000-8000-0000000000a6')::text END, true);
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
CREATE FUNCTION pg_temp.room(p_room text) RETURNS text LANGUAGE sql AS $$ SELECT '40000000-0000-4000-8000-0000000000' || p_room $$;
CREATE FUNCTION pg_temp.seat(p_room text, p_who text) RETURNS text LANGUAGE sql AS $$ SELECT '50000000-0000-4000-8000-00000000' || p_room || p_who $$;
-- A room of Lina's, and who is in it.
CREATE FUNCTION pg_temp.open_room(p_room text, p_others text) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.rooms (id, name, creator_id) VALUES (pg_temp.room(p_room)::uuid, 'Room ' || p_room, '00000000-0000-4000-8000-0000000000a1');
  INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at)
  SELECT pg_temp.seat(p_room, who)::uuid, pg_temp.room(p_room)::uuid, ('00000000-0000-4000-8000-0000000000' || who)::uuid,
    CASE who WHEN 'a1' THEN 'creator' ELSE 'member' END, (SELECT display_name FROM public.profiles WHERE id = ('00000000-0000-4000-8000-0000000000' || who)::uuid), '2026-01-01'
  FROM unnest(string_to_array(trim('a1 ' || p_others), ' ')) who;
$$;
CREATE FUNCTION pg_temp.short(p_answer jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(p_answer) = 'array' THEN COALESCE(p_answer -> 0 ->> 'state', CASE WHEN p_answer -> 0 ? 'archived_at' THEN 'archived' END, 'none') ELSE p_answer ->> 'message' END
$$;
CREATE FUNCTION pg_temp.ask(p_who text, p_room text, p_key text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.short(pg_temp.as_(p_who, 'SELECT * FROM public.request_archive(%L, %L, %L)', pg_temp.room(p_room), pg_temp.seat(p_room, p_who), p_key))
$$;
-- The latest request of a room, without going through anybody.
CREATE FUNCTION pg_temp.req(p_room text) RETURNS text LANGUAGE sql AS $$
  SELECT id::text FROM public.archive_requests WHERE room_id = pg_temp.room(p_room)::uuid ORDER BY requested_at DESC LIMIT 1
$$;
CREATE FUNCTION pg_temp.answer(p_who text, p_request text, p_accept text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.short(pg_temp.as_(p_who, 'SELECT * FROM public.answer_archive_request(%L, %L)', p_request, p_accept))
$$;
CREATE FUNCTION pg_temp.cancel(p_who text, p_request text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.short(pg_temp.as_(p_who, 'SELECT * FROM public.cancel_archive_request(%L)', p_request))
$$;
CREATE FUNCTION pg_temp.alone(p_who text, p_room text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.short(pg_temp.as_(p_who, 'SELECT * FROM public.archive_room(%L, %L)', pg_temp.room(p_room), pg_temp.seat(p_room, p_who)))
$$;
-- What someone reads: state, who asked, who agreed.
CREATE FUNCTION pg_temp.shown(p_who text, p_room text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN COALESCE((
    SELECT concat_ws(' ', q ->> 'state', q ->> 'requested_by_name', CASE WHEN (q ->> 'requested_by_me')::boolean THEN 'me' END,
      '/ ' || (q ->> 'agreed_by_name'), CASE WHEN (q ->> 'agreed_by_me')::boolean THEN 'me' END, CASE WHEN (q ->> 'closed_at' IS NULL) <> (q ->> 'state' = 'waiting') THEN 'BAD DATE' END)
    FROM jsonb_array_elements(r) q), 'none') ELSE r ->> 'message' END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.get_archive_request(%L)', pg_temp.room(p_room)) r
$$;
-- The notifications someone has about a room, oldest first.
CREATE FUNCTION pg_temp.news(p_who text, p_room text) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg((n ->> 'kind') || CASE WHEN n ->> 'room_id' IS NULL THEN ' shut' ELSE '' END, ', ' ORDER BY n ->> 'created_at'), 'none')
  FROM jsonb_array_elements(pg_temp.as_(p_who, 'SELECT * FROM public.list_notifications()')) n WHERE n ->> 'room_name' = 'Room ' || p_room
$$;
CREATE FUNCTION pg_temp.is_archived(p_room text) RETURNS boolean LANGUAGE sql AS $$
  SELECT archived_at IS NOT NULL FROM public.rooms WHERE id = pg_temp.room(p_room)::uuid
$$;
CREATE FUNCTION pg_temp.leave(p_who text, p_room text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, 'SELECT * FROM public.leave_room(%L, %L)', pg_temp.room(p_room), pg_temp.seat(p_room, p_who))
$$;
CREATE FUNCTION pg_temp.remove(p_room text, p_who text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.as_('a1', 'SELECT * FROM public.remove_member(%L, %L)', pg_temp.room(p_room), pg_temp.seat(p_room, p_who))
$$;
CREATE FUNCTION pg_temp.hand(p_room text, p_to text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.as_('a1', 'SELECT * FROM public.hand_over_room(%L, %L, %L)', pg_temp.room(p_room), pg_temp.seat(p_room, 'a1'), pg_temp.seat(p_room, p_to))
$$;
CREATE FUNCTION pg_temp.block(p_who text, p_until text) RETURNS void LANGUAGE sql AS $$
  UPDATE auth.users SET banned_until = p_until::timestamptz WHERE id = ('00000000-0000-4000-8000-0000000000' || p_who)::uuid
$$;
-- Everything these operations can touch.
CREATE FUNCTION pg_temp.everything() RETURNS text LANGUAGE sql AS $$
  SELECT md5(string_agg(x, ',' ORDER BY x)) FROM (
    SELECT 'r' || r::text FROM public.rooms r UNION ALL SELECT 'm' || m::text FROM public.memberships m UNION ALL SELECT 'q' || q::text FROM public.archive_requests q
    UNION ALL SELECT 'n' || n::text FROM public.notifications n UNION ALL SELECT 'i' || i::text FROM public.invitations i UNION ALL SELECT 'j' || j::text FROM public.join_requests j
  ) l(x)
$$;
INSERT INTO public.works (id, kind, title) VALUES ('10000000-0000-4000-8000-0000000000a1', 'film', 'Film'), ('10000000-0000-4000-8000-0000000000a2', 'film', 'Other');
INSERT INTO public.episodes (id, work_id, kind, ordinal) VALUES
  ('20000000-0000-4000-8000-0000000000a1', '10000000-0000-4000-8000-0000000000a1', 'film', 1), ('20000000-0000-4000-8000-0000000000a2', '10000000-0000-4000-8000-0000000000a2', 'film', 1);
CREATE FUNCTION pg_temp.evening(p_room text, p_who text, p_key text, p_film text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN 'saved' ELSE r ->> 'message' END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.confirm_watch_session(%L, %L, NULL, %L, ARRAY[%L]::uuid[], ARRAY[%L]::uuid[], 1)', pg_temp.room(p_room),
    '10000000-0000-4000-8000-0000000000' || p_film, p_key, '20000000-0000-4000-8000-0000000000' || p_film, pg_temp.seat(p_room, p_who)) r
$$;

-- ---------------------------------------------------------------------------
-- 1. Asking
-- ---------------------------------------------------------------------------

SELECT pg_temp.open_room('01', 'a2 a3 a4 a6') AS x \gset
SELECT pg_temp.everything() AS rows \gset
SELECT is(
  ARRAY[pg_temp.ask('a2', '01', 'k'), pg_temp.ask('a5', '01', 'k'), pg_temp.ask('a1', '99', 'k'),
    pg_temp.short(pg_temp.as_('a1', 'SELECT * FROM public.request_archive(%L, %L, %L)', pg_temp.room('01'), pg_temp.seat('01', 'a2'), 'k')),
    pg_temp.short(pg_temp.as_('a1', 'SELECT * FROM public.request_archive(%L, NULL, %L)', pg_temp.room('01'), 'k')), pg_temp.short(pg_temp.as_('a1', 'SELECT * FROM public.request_archive(NULL, NULL, NULL)'))],
  array_fill('room_unavailable'::text, ARRAY[6]), 'a member who does not run the room, an outsider, an unknown room and the admission of someone else get one answer'
);
SELECT is(ARRAY[pg_temp.ask('a1', '01', NULL), pg_temp.ask('a1', '01', '  '), pg_temp.ask('a1', '01', repeat('k', 201))], ARRAY['request_key_required', 'request_key_required', 'request_key_too_long'], 'the key');
SELECT is(
  ARRAY(SELECT pg_temp.as_('a6', call) ->> 'message' FROM unnest(ARRAY['SELECT * FROM public.request_archive(NULL, NULL, NULL)', 'SELECT * FROM public.answer_archive_request(NULL, NULL)',
    'SELECT * FROM public.cancel_archive_request(NULL)', 'SELECT * FROM public.archive_room(NULL, NULL)', 'SELECT * FROM public.get_archive_request(NULL)']) call)
  || ARRAY(SELECT pg_temp.run_as(NULL, call) ->> 'code' FROM unnest(ARRAY['SELECT * FROM public.request_archive(NULL, NULL, NULL)', 'SELECT * FROM public.answer_archive_request(NULL, NULL)',
    'SELECT * FROM public.cancel_archive_request(NULL)', 'SELECT * FROM public.archive_room(NULL, NULL)', 'SELECT * FROM public.get_archive_request(NULL)']) call),
  array_fill('not_authenticated'::text, ARRAY[5]) || array_fill('42501'::text, ARRAY[5]), 'an anonymous sign-in and nobody are refused everywhere'
);
SELECT is(
  ARRAY(SELECT pg_temp.as_('a1', call) ->> 'code' FROM unnest(ARRAY['SELECT * FROM public.archive_requests', 'DELETE FROM public.archive_requests', 'UPDATE public.rooms SET archived_at = now()',
    'SELECT public.lock_own_room(NULL)', 'SELECT public.notify_room(NULL, NULL, NULL, NULL)', 'SELECT public.close_archive_request(NULL, NULL, NULL, NULL)']) call),
  array_fill('42501'::text, ARRAY[6]), 'the table and what is internal are closed'
);
SELECT is(ARRAY[pg_temp.everything(), pg_temp.shown('a1', '01'), pg_temp.shown('a5', '01'), pg_temp.shown('a5', '99')], ARRAY[:'rows', 'none', 'room_unavailable', 'room_unavailable'], 'none of this left anything, and nobody outside reads anything');

SELECT is(pg_temp.ask('a1', '01', 'k1'), 'waiting', 'Lina asks');
SELECT is(
  ARRAY[pg_temp.shown('a1', '01'), pg_temp.shown('a2', '01'), pg_temp.shown('a4', '01'), pg_temp.shown('a5', '01')],
  ARRAY['waiting Lina me', 'waiting Lina', 'waiting Lina', 'room_unavailable'], 'everyone in the room reads it'
);
SELECT is(
  ARRAY[pg_temp.news('a1', '01'), pg_temp.news('a2', '01'), pg_temp.news('a3', '01'), pg_temp.news('a4', '01')], ARRAY['none', 'archive_requested', 'archive_requested', 'archive_requested'],
  'the others are told, once each'
);
SELECT pg_temp.everything() AS rows, pg_temp.req('01') AS q1 \gset
SELECT is(ARRAY[pg_temp.ask('a1', '01', 'k1'), pg_temp.ask('a1', '01', 'k2'), pg_temp.everything()], ARRAY['waiting', 'archive_request_open', :'rows'], 'sent again, it is the same request; a second one is refused');
SELECT is(ARRAY[pg_temp.evening('01', 'a2', 'e1', 'a1'), pg_temp.is_archived('01')::text], ARRAY['saved', 'false'], 'while it waits, the room works');

-- ---------------------------------------------------------------------------
-- 2. A refusal
-- ---------------------------------------------------------------------------

SELECT pg_temp.everything() AS rows \gset
SELECT is(
  ARRAY[pg_temp.answer('a1', :'q1', 'true'), pg_temp.answer('a5', :'q1', 'true'), pg_temp.answer('a2', '99999999-0000-4000-8000-000000000000', 'true'), pg_temp.answer('a2', NULL, 'true'), pg_temp.answer('a5', :'q1', NULL),
    pg_temp.cancel('a2', :'q1'), pg_temp.cancel('a5', :'q1'), pg_temp.cancel('a1', NULL)],
  array_fill('room_unavailable'::text, ARRAY[8]), 'nobody answers their own request or one from outside, nor cancels the request of someone else'
);
SELECT is(ARRAY[pg_temp.answer('a2', :'q1', NULL), pg_temp.everything()], ARRAY['answer_required', :'rows'], 'yes or no has to be said');
SELECT is(pg_temp.answer('a2', :'q1', 'false'), 'refused', 'Noah refuses, with two others in the room');
SELECT is(
  ARRAY[pg_temp.is_archived('01')::text, pg_temp.news('a1', '01'), pg_temp.news('a2', '01'), pg_temp.news('a3', '01'), pg_temp.shown('a1', '01'), pg_temp.shown('a2', '01'), pg_temp.shown('a3', '01')],
  ARRAY['false', 'archive_refused', 'none', 'none', 'refused Lina me', 'refused Lina', 'refused Lina'], 'the first answer decides: Lina is told, the others have nothing left to answer'
);
SELECT pg_temp.everything() AS rows \gset
SELECT is(
  ARRAY[pg_temp.answer('a2', :'q1', 'false'), pg_temp.answer('a2', :'q1', 'true'), pg_temp.answer('a3', :'q1', 'false'), pg_temp.answer('a3', :'q1', 'true'), pg_temp.cancel('a1', :'q1'), pg_temp.ask('a1', '01', 'k1'), pg_temp.everything()],
  ARRAY['refused', 'archive_request_closed', 'archive_request_closed', 'archive_request_closed', 'archive_request_closed', 'refused', :'rows'], 'his own answer sent again is known; anything else comes too late'
);
-- Two rooms alike, refused by Noah in one and by Phil in the other: Lina reads the same.
SELECT pg_temp.open_room('02', 'a2 a3 a4'), pg_temp.open_room('03', 'a2 a3 a4') \g /dev/null
SELECT pg_temp.ask('a1', '02', 'r'), pg_temp.ask('a1', '03', 'r') \g /dev/null
SELECT pg_temp.answer('a2', pg_temp.req('02'), 'false'), pg_temp.answer('a3', pg_temp.req('03'), 'false') \g /dev/null
CREATE FUNCTION pg_temp.all_she_reads(p_room text) RETURNS text LANGUAGE sql AS $$
  SELECT regexp_replace(replace(replace(concat_ws(E'\n', pg_temp.as_('a1', 'SELECT * FROM public.get_archive_request(%L)', pg_temp.room(p_room)),
    (SELECT jsonb_agg(n) FROM jsonb_array_elements(pg_temp.as_('a1', 'SELECT * FROM public.list_notifications()')) n WHERE n ->> 'room_id' = pg_temp.room(p_room)),
    pg_temp.as_('a1', 'SELECT * FROM public.list_room_members(%L)', pg_temp.room(p_room)), pg_temp.as_('a1', 'SELECT * FROM public.request_archive(%L, %L, %L)', pg_temp.room(p_room), pg_temp.seat(p_room, 'a1'), 'r'),
    pg_temp.as_('a1', 'SELECT id, room_id, member_id, role, display_name_snapshot, started_at, ended_at, end_reason FROM public.memberships WHERE room_id = %L ORDER BY id', pg_temp.room(p_room))),
    'Room ' || p_room, 'Room'), '-00000000' || p_room, '-00000000'), '"(id|request_id|room_id|created_at|requested_at|closed_at)": "[^"]*"', '\1', 'g')
$$;
SELECT is(pg_temp.all_she_reads('02'), pg_temp.all_she_reads('03'), 'with three others in the room, nothing Lina reads tells who refused');

-- ---------------------------------------------------------------------------
-- 3. Asking again, and cancelling
-- ---------------------------------------------------------------------------

SELECT is(pg_temp.ask('a1', '01', 'k3'), 'waiting', 'refused, she may ask again');
SELECT pg_temp.req('01') AS q3 \gset
SELECT is(ARRAY[pg_temp.cancel('a1', :'q3'), pg_temp.cancel('a1', :'q3'), pg_temp.shown('a1', '01'), pg_temp.shown('a2', '01'), pg_temp.news('a2', '01'), pg_temp.news('a1', '01')],
  ARRAY['cancelled', 'cancelled', 'cancelled Lina me', 'cancelled Lina', 'none', 'archive_refused'], 'she cancels, twice: nobody is told, and the others have nothing left to answer');
SELECT pg_temp.ask('a1', '01', 'k4') AS x \gset
SELECT pg_temp.req('01') AS q4 \gset
SELECT is(ARRAY[pg_temp.answer('a3', :'q3', 'true'), pg_temp.answer('a3', :'q1', 'true'), pg_temp.shown('a3', '01'), pg_temp.is_archived('01')::text],
  ARRAY['archive_request_closed', 'archive_request_closed', 'waiting Lina', 'false'], 'a yes on an old screen never agrees to the new request');
SELECT is(ARRAY(SELECT pg_temp.news(who, '01') FROM unnest(ARRAY['a2', 'a3', 'a4']) who), array_fill('archive_requested'::text, ARRAY[3]), 'however many times she asks, one notification each');

-- ---------------------------------------------------------------------------
-- 4. A yes
-- ---------------------------------------------------------------------------

-- Max leaves before. Omar waits with the link. Noah is blocked at that moment.
SELECT pg_temp.leave('a4', '01') AS x \gset
SELECT pg_temp.as_('a1', 'SELECT * FROM public.create_invitation(%L)', pg_temp.room('01')) -> 0 ->> 'token' AS link \gset
SELECT pg_temp.as_('a5', 'SELECT * FROM public.request_to_join(%L)', :'link') -> 0 ->> 'state' AS omar \gset
SELECT pg_temp.block('a2', 'infinity') AS x \gset
SELECT is(ARRAY[:'omar', pg_temp.answer('a2', :'q4', 'true'), pg_temp.answer('a3', :'q4', 'true')], ARRAY['waiting', 'not_authenticated', 'agreed'], 'Phil agrees; Noah, blocked, could not');
SELECT is(
  (SELECT ARRAY[r.archived_at = q.closed_at, q.answered_by_membership_id = pg_temp.seat('01', 'a3')::uuid, (SELECT bool_and(ended_at IS NULL) FROM public.memberships WHERE room_id = r.id AND right(id::text, 2) <> 'a4')]
   FROM public.rooms r JOIN public.archive_requests q ON q.room_id = r.id AND q.id = :'q4' WHERE r.id = pg_temp.room('01')::uuid),
  ARRAY[true, true, true], 'the room is archived at the instant of the answer, and everybody stays in it'
);
SELECT is(
  ARRAY[pg_temp.shown('a1', '01'), pg_temp.shown('a3', '01'), pg_temp.shown('a2', '01'), pg_temp.shown('a4', '01'), pg_temp.shown('a5', '01')],
  ARRAY['agreed Lina me / Phil', 'agreed Lina / Phil me', 'not_authenticated', 'room_unavailable', 'room_unavailable'], 'those of that moment read who asked and who agreed; not Max, who had left, nor Omar'
);
SELECT pg_temp.block('a2', NULL) AS x \gset
SELECT is(
  ARRAY[pg_temp.shown('a2', '01'), jsonb_array_length(pg_temp.as_('a2', 'SELECT * FROM public.list_room_sessions(%L, NULL)', pg_temp.room('01')))::text, jsonb_array_length(pg_temp.as_('a2', 'SELECT * FROM public.list_room_members(%L)', pg_temp.room('01')))::text,
    pg_temp.as_('a4', 'SELECT * FROM public.list_room_sessions(%L, NULL)', pg_temp.room('01')) ->> 'message'],
  ARRAY['agreed Lina / Phil', '1', '4', 'room_unavailable'], 'Noah, unblocked, reads the archive: he was a member. Max does not'
);
SELECT is(
  ARRAY[pg_temp.news('a1', '01'), pg_temp.news('a2', '01'), pg_temp.news('a3', '01'), pg_temp.news('a4', '01')],
  ARRAY['archive_refused, room_archived', 'room_archived', 'none', 'none'], 'everyone but Phil is told, and it can be opened'
);
SELECT is(
  ARRAY[pg_temp.as_('a7', 'SELECT * FROM public.preview_invitation(%L)', :'link') ->> 'message', (SELECT string_agg(outcome, ' ') FROM public.join_requests WHERE room_id = pg_temp.room('01')::uuid),
    pg_temp.evening('01', 'a2', 'e2', 'a2'), pg_temp.evening('01', 'a2', 'e1', 'a1'), pg_temp.as_('a2', 'SELECT * FROM public.propose_title(%L, %L)', pg_temp.room('01'), '10000000-0000-4000-8000-0000000000a2') ->> 'message'],
  ARRAY['invitation_unavailable', 'closed', 'room_archived', 'saved', 'room_archived'], 'the link and who waited are over; an evening kept on a phone is refused, one saved before is known'
);
SELECT pg_temp.everything() AS rows \gset
SELECT is(
  ARRAY[pg_temp.answer('a3', :'q4', 'true'), pg_temp.answer('a3', :'q4', 'false'), pg_temp.answer('a2', :'q4', 'true'), pg_temp.cancel('a1', :'q4'), pg_temp.ask('a1', '01', 'k4'), pg_temp.ask('a1', '01', 'k5'), pg_temp.alone('a1', '01'), pg_temp.cancel('a1', :'q3'), pg_temp.everything()],
  ARRAY['agreed', 'archive_request_closed', 'archive_request_closed', 'archive_request_closed', 'agreed', 'room_archived', 'archived', 'cancelled', :'rows'], 'sent again, each says what became of it, and nothing moves'
);

-- ---------------------------------------------------------------------------
-- 5. Who comes, goes or is blocked while it waits
-- ---------------------------------------------------------------------------

-- The room is handed over.
SELECT pg_temp.open_room('04', 'a2 a3'), pg_temp.ask('a1', '04', 'h') \g /dev/null
SELECT pg_temp.hand('04', 'a2') AS x \gset
SELECT is(ARRAY[pg_temp.shown('a2', '04'), pg_temp.shown('a1', '04'), pg_temp.news('a2', '04'), pg_temp.news('a3', '04'), pg_temp.is_archived('04')::text, pg_temp.answer('a3', pg_temp.req('04'), 'true')],
  ARRAY['cancelled Lina', 'room_unavailable', 'became_creator', 'none', 'false', 'archive_request_closed'], 'a handover cancels it');
SELECT is(ARRAY[pg_temp.cancel('a2', pg_temp.req('04')), pg_temp.ask('a1', '04', 'h'), pg_temp.ask('a2', '04', 'h'), pg_temp.shown('a3', '04')], ARRAY['room_unavailable', 'room_unavailable', 'waiting', 'waiting Noah'], 'who runs the room now asks again');
-- One leaves, somebody stays; the last one leaves.
SELECT pg_temp.open_room('05', 'a2 a3'), pg_temp.ask('a1', '05', 'l') \g /dev/null
SELECT pg_temp.leave('a2', '05') AS x \gset
SELECT is(ARRAY[pg_temp.shown('a3', '05'), pg_temp.answer('a2', pg_temp.req('05'), 'true'), pg_temp.news('a2', '05'), pg_temp.news('a3', '05')], ARRAY['waiting Lina', 'room_unavailable', 'none', 'archive_requested'], 'someone leaves, Phil can still answer');
SELECT pg_temp.leave('a3', '05') AS x \gset
SELECT is(ARRAY[pg_temp.shown('a1', '05'), pg_temp.is_archived('05')::text, pg_temp.news('a1', '05'), (SELECT count(*)::text FROM public.notifications WHERE room_name = 'Room 05'), pg_temp.cancel('a1', pg_temp.req('05')), pg_temp.ask('a1', '05', 'l2')],
  ARRAY['cancelled Lina me', 'false', 'none', '0', 'cancelled', 'no_member_to_answer'], 'the last one leaves: cancelled, the room stays open, and there is nobody to ask');
-- The last one is removed.
SELECT pg_temp.open_room('06', 'a2'), pg_temp.ask('a1', '06', 'm') \g /dev/null
SELECT pg_temp.remove('06', 'a2') AS x \gset
SELECT is(ARRAY[pg_temp.shown('a1', '06'), pg_temp.is_archived('06')::text, pg_temp.news('a2', '06')], ARRAY['cancelled Lina me', 'false', 'removed_from_room shut'], 'the last one is removed: cancelled too, and he is told of his removal only');
-- Someone comes in, and answers.
SELECT pg_temp.open_room('07', 'a2'), pg_temp.ask('a1', '07', 'n') \g /dev/null
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at)
VALUES (pg_temp.seat('07', 'a7')::uuid, pg_temp.room('07')::uuid, '00000000-0000-4000-8000-0000000000a7', 'member', 'Zoe', clock_timestamp());
SELECT is(ARRAY[pg_temp.shown('a7', '07'), pg_temp.news('a7', '07'), pg_temp.answer('a7', pg_temp.req('07'), 'true'), pg_temp.is_archived('07')::text, pg_temp.news('a2', '07')], ARRAY['waiting Lina', 'none', 'agreed', 'true', 'room_archived'], 'Zoe came in since: she reads it and can answer');
-- The person who asked is blocked, then nobody but someone blocked is left.
SELECT pg_temp.open_room('08', 'a2 a3'), pg_temp.ask('a1', '08', 'b') \g /dev/null
SELECT pg_temp.block('a1', 'infinity') AS x \gset
SELECT is(ARRAY[pg_temp.cancel('a1', pg_temp.req('08')), pg_temp.answer('a2', pg_temp.req('08'), 'true'), pg_temp.shown('a2', '08'), pg_temp.is_archived('08')::text, pg_temp.answer('a2', pg_temp.req('08'), 'false')],
  ARRAY['not_authenticated', 'member_unavailable', 'waiting Lina', 'false', 'refused'], 'Lina is blocked: nobody agrees in her absence, but anyone can refuse');
SELECT pg_temp.block('a1', NULL), pg_temp.ask('a1', '08', 'b2') \g /dev/null
SELECT pg_temp.block('a3', 'infinity'), pg_temp.leave('a2', '08') \g /dev/null
SELECT is(ARRAY[pg_temp.shown('a1', '08'), pg_temp.cancel('a1', pg_temp.req('08')), pg_temp.ask('a1', '08', 'b3'), pg_temp.alone('a1', '08')], ARRAY['waiting Lina me', 'cancelled', 'no_member_to_answer', 'members_remain'], 'only Phil is left, blocked: it waits for him, Lina can cancel, but neither ask again nor archive without him');
SELECT pg_temp.block('a3', NULL) AS x \gset
-- Refused, gone, let in again: the same answer is still his.
SELECT pg_temp.open_room('09', 'a2 a3'), pg_temp.ask('a1', '09', 'c') \g /dev/null
SELECT pg_temp.answer('a2', pg_temp.req('09'), 'false'), pg_temp.leave('a2', '09') \g /dev/null
SELECT pg_temp.answer('a2', pg_temp.req('09'), 'false') AS gone \gset
INSERT INTO public.memberships (room_id, member_id, role, display_name_snapshot, started_at) VALUES (pg_temp.room('09')::uuid, '00000000-0000-4000-8000-0000000000a2', 'member', 'Noah', clock_timestamp());
SELECT is(ARRAY[:'gone', pg_temp.answer('a2', pg_temp.req('09'), 'false')], ARRAY['room_unavailable', 'refused'], 'gone, he is refused; back, his answer is known');

-- ---------------------------------------------------------------------------
-- 6. Someone alone
-- ---------------------------------------------------------------------------

SELECT pg_temp.open_room('10', 'a2') AS x \gset
SELECT is(ARRAY[pg_temp.alone('a1', '10'), pg_temp.alone('a2', '10'), pg_temp.alone('a5', '10'), pg_temp.short(pg_temp.as_('a1', 'SELECT * FROM public.archive_room(%L, NULL)', pg_temp.room('10')))],
  ARRAY['members_remain', 'room_unavailable', 'room_unavailable', 'room_unavailable'], 'not with somebody there, and only by who runs the room');
SELECT pg_temp.evening('10', 'a1', 'e', 'a1'), pg_temp.leave('a2', '10') \g /dev/null
SELECT is(ARRAY[pg_temp.alone('a1', '10'), pg_temp.shown('a1', '10')], ARRAY['archived', 'none'], 'alone, she archives at once, without a request');
SELECT is(
  (SELECT jsonb_build_array(jsonb_build_object('room_id', id, 'archived_at', archived_at)) FROM public.rooms WHERE id = pg_temp.room('10')::uuid),
  pg_temp.as_('a1', 'SELECT * FROM public.archive_room(%L, %L)', pg_temp.room('10'), pg_temp.seat('10', 'a1')), 'sent again, the same date'
);
SELECT is(
  ARRAY[jsonb_array_length(pg_temp.as_('a1', 'SELECT * FROM public.list_room_sessions(%L, NULL)', pg_temp.room('10')))::text, pg_temp.as_('a2', 'SELECT * FROM public.list_room_sessions(%L, NULL)', pg_temp.room('10')) ->> 'message',
    pg_temp.evening('10', 'a1', 'e9', 'a2'), (SELECT count(*)::text FROM public.notifications WHERE room_name = 'Room 10')],
  ARRAY['1', 'room_unavailable', 'room_archived', '0'], 'she keeps reading it and adds nothing; nobody is told'
);

-- Names of that day, not of the day they came in. Noah and Phil each have an old
-- notification, Max had left, and another room of Lina's waits for an answer too.
SELECT pg_temp.open_room('13', 'a2 a3 a4'), pg_temp.open_room('14', 'a2') \g /dev/null
UPDATE public.memberships SET ended_at = now(), end_reason = 'left' WHERE id = pg_temp.seat('13', 'a4')::uuid;
INSERT INTO public.notifications (membership_id, kind, room_name, created_at) SELECT pg_temp.seat('13', who)::uuid, 'became_creator', 'Room 13', now() - interval '91 days' FROM unnest(ARRAY['a2', 'a3']) who;
SELECT pg_temp.as_('a1', 'SELECT * FROM public.set_my_display_name(%L)', 'L.'), pg_temp.as_('a2', 'SELECT * FROM public.set_my_display_name(%L)', 'N.') \g /dev/null
SELECT pg_temp.ask('a1', '14', 'p') AS x \gset
SELECT pg_temp.ask('a1', '13', 'o') AS x \gset
SELECT is(
  (SELECT string_agg(right(membership_id::text, 2) || ' ' || kind, ', ' ORDER BY membership_id) FROM public.notifications WHERE room_name = 'Room 13'),
  'a2 archive_requested, a3 archive_requested', 'the people in the room now are told, and that erases what is older than 90 days'
);
SELECT pg_temp.answer('a2', pg_temp.req('13'), 'true') AS x \gset
SELECT is(
  ARRAY[pg_temp.shown('a1', '13'), pg_temp.news('a2', '14')], ARRAY['agreed L. me / N.', 'archive_requested'],
  'the archive keeps the names they had when they asked and agreed; the request of the other room is still announced'
);

-- ---------------------------------------------------------------------------
-- 7. A failure midway, and what the table refuses
-- ---------------------------------------------------------------------------

SELECT pg_temp.open_room('11', 'a2 a3'), pg_temp.open_room('12', 'a2 a3') \g /dev/null
SELECT pg_temp.ask('a1', '12', 'f') AS x \gset
SELECT pg_temp.everything() AS rows \gset
CREATE FUNCTION pg_temp.fail() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'midway'; END $$;
GRANT EXECUTE ON FUNCTION pg_temp.fail() TO PUBLIC;
CREATE TRIGGER fail_trg AFTER INSERT OR DELETE ON public.notifications FOR EACH ROW EXECUTE FUNCTION pg_temp.fail();
SELECT is(ARRAY[pg_temp.ask('a1', '11', 'f'), pg_temp.answer('a2', pg_temp.req('12'), 'true'), pg_temp.answer('a2', pg_temp.req('12'), 'false'), pg_temp.cancel('a1', pg_temp.req('12')), pg_temp.hand('12', 'a2') ->> 'message', pg_temp.everything()],
  array_fill('midway'::text, ARRAY[5]) || :'rows'::text, 'each one fails at its last step, a handover included, and nothing has changed');
DROP TRIGGER fail_trg ON public.notifications;
CREATE FUNCTION pg_temp.write(p_values text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v_constraint text;
BEGIN
  EXECUTE format('INSERT INTO public.archive_requests (room_id, requested_by_membership_id, requested_by_name, request_key, closed_at, outcome, answered_by_membership_id, agreed_by_name) VALUES (%L, %L, %L, %s)',
    pg_temp.room('12'), pg_temp.seat('12', 'a1'), 'Lina', p_values);
  RETURN 'written';
EXCEPTION WHEN check_violation OR unique_violation OR foreign_key_violation THEN
  GET STACKED DIAGNOSTICS v_constraint = CONSTRAINT_NAME;
  RETURN v_constraint;
END;
$$;
SELECT is(
  ARRAY(SELECT replace(pg_temp.write(replace(replace(replace(v, 'NOAH', quote_literal(pg_temp.seat('12', 'a2'))), 'LINA', quote_literal(pg_temp.seat('12', 'a1'))), 'ELSEWHERE', quote_literal(pg_temp.seat('11', 'a2')))), 'archive_requests_', '')
    FROM unnest(ARRAY[$$'x', NULL, NULL, NULL, NULL$$, $$'f', now(), 'cancelled', NULL, NULL$$, $$'x', now(), NULL, NULL, NULL$$, $$'x', NULL, 'cancelled', NULL, NULL$$, $$'x', now(), 'agreed', NULL, NULL$$,
      $$'x', now(), 'refused', NOAH, 'Noah'$$, $$'x', now(), 'agreed', NOAH, NULL$$, $$'x', now(), 'cancelled', NOAH, NULL$$, $$'x', now(), 'refused', LINA, NULL$$, $$'x', now(), 'refused', ELSEWHERE, NULL$$]) WITH ORDINALITY l(v, i) ORDER BY i),
  ARRAY['one_open_uidx', 'requested_by_membership_id_request_key_key'] || array_fill('outcome_matches_chk'::text, ARRAY[7]) || 'answered_by_membership_id_room_id_fkey'::text,
  'one open request per room, one per key, an answer that fits its outcome, no name with a refusal, and nobody of another room'
);

SELECT * FROM finish();
ROLLBACK;
