-- #17: ask to join with a link, and the creator's answer.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(56);

-- Lina created room A, with Noah as a member and Phil removed. Omar created room
-- B. Zoe, Max and Ida are in no room. Ann signed in anonymously. The last person
-- has no name.
INSERT INTO auth.users (id, email, raw_user_meta_data)
VALUES
  ('00000000-0000-4000-8000-000000000051', 'j-lina@example.test', '{"display_name":"Lina"}'),
  ('00000000-0000-4000-8000-000000000052', 'j-noah@example.test', '{"display_name":"Noah"}'),
  ('00000000-0000-4000-8000-000000000053', 'j-phil@example.test', '{"display_name":"Phil"}'),
  ('00000000-0000-4000-8000-000000000054', 'j-zoe@example.test', '{"display_name":"Zoe"}'),
  ('00000000-0000-4000-8000-000000000055', 'j-omar@example.test', '{"display_name":"Omar"}'),
  ('00000000-0000-4000-8000-000000000056', NULL, '{"display_name":"Ann"}'),
  ('00000000-0000-4000-8000-000000000057', 'j-noname@example.test', '{}'),
  ('00000000-0000-4000-8000-000000000058', 'j-max@example.test', '{"display_name":"Max"}'),
  ('00000000-0000-4000-8000-000000000059', 'j-ida@example.test', '{"display_name":"Ida"}');

-- Runs one statement as a person, or without a session when the ID is NULL.
-- Returns the rows, or the whole error as the API would give it.
CREATE FUNCTION pg_temp.run_as(p_person uuid, p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_rows jsonb;
  v_code text; v_message text; v_detail text; v_hint text;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN p_person IS NULL THEN '' ELSE
    jsonb_build_object('sub', p_person, 'role', 'authenticated', 'is_anonymous', p_person = '00000000-0000-4000-8000-000000000056')::text END, true);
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

SELECT pg_temp.as_('51', $q$ SELECT * FROM public.create_room('a', 'Room A') $q$) -> 0 ->> 'id' AS ra \gset
SELECT pg_temp.as_('55', $q$ SELECT * FROM public.create_room('b', 'Room B') $q$) -> 0 ->> 'id' AS rb \gset
INSERT INTO public.memberships (room_id, member_id, display_name_snapshot, started_at, ended_at, end_reason) VALUES
  (:'ra', '00000000-0000-4000-8000-000000000052', 'Noah', now() - interval '9 days', NULL, NULL),
  (:'ra', '00000000-0000-4000-8000-000000000053', 'Phil', now() - interval '9 days', now() - interval '1 day', 'removed');
INSERT INTO public.works (id, kind, title) VALUES ('10000000-0000-4000-8000-000000000051', 'film', 'Film');
INSERT INTO public.episodes (id, work_id, kind, ordinal) VALUES ('20000000-0000-4000-8000-000000000051', '10000000-0000-4000-8000-000000000051', 'film', 1);
INSERT INTO public.playlist_entries (room_id, work_id, proposer_id, proposer_display_name_snapshot, position)
  VALUES (:'ra', '10000000-0000-4000-8000-000000000051', '00000000-0000-4000-8000-000000000051', 'Lina', 1);
SELECT public.start_next_cycle(:'ra', '10000000-0000-4000-8000-000000000051', '00000000-0000-4000-8000-000000000051') AS cycle \gset
SELECT pg_temp.as_('51', 'SELECT public.confirm_watch_session(%L, %L, %L, %L, ARRAY[%L]::uuid[], ARRAY(SELECT membership_id FROM public.list_room_members(%L)), 1) AS id',
  :'ra', '10000000-0000-4000-8000-000000000051', :'cycle', 's1', '20000000-0000-4000-8000-000000000051', :'ra') AS session \gset
SELECT pg_temp.new_link('51', :'ra') AS la \gset
SELECT pg_temp.new_link('55', :'rb') AS lb \gset

-- ---------------------------------------------------------------------------
-- 1. Preview
-- ---------------------------------------------------------------------------

SELECT is(
  pg_temp.look('54', :'la') -> 0 #- '{expires_at}',
  '{"room_name": "Room A", "inviter_name": "Lina", "state": "none", "room_id": null}'::jsonb,
  'someone with the link sees the room name and the inviter, and not the ID of the room'
);
SELECT is(
  (pg_temp.look('54', :'la') -> 0 ->> 'expires_at')::timestamptz,
  (SELECT expires_at FROM public.invitations WHERE room_id = :'ra'),
  'and when the link expires'
);
SELECT is(
  ARRAY[pg_temp.look('52', :'la') -> 0 ->> 'state', pg_temp.look('52', :'la') -> 0 ->> 'room_id'],
  ARRAY['member', :'ra'],
  'a member gets the ID of the room, to go straight there'
);
SELECT is(
  pg_temp.look('57', :'la') -> 0 ->> 'state',
  'none',
  'someone without a name can look'
);
SELECT is(
  ARRAY[pg_temp.look('54', 'unknown'), pg_temp.look('54', NULL), pg_temp.ask('54', 'unknown'), pg_temp.ask('54', NULL)],
  array_fill(pg_temp.err('42501', 'invitation_unavailable'), ARRAY[4]),
  'an unknown token and no token get the same answer, to look and to ask'
);
SELECT is(
  pg_temp.look('54', (SELECT token_hash FROM public.invitations WHERE room_id = :'ra')),
  pg_temp.err('42501', 'invitation_unavailable'),
  'the stored digest is not a token'
);
SELECT is(
  ARRAY[pg_temp.look('56', :'la'), pg_temp.ask('56', :'la'), pg_temp.as_('56', 'SELECT * FROM public.my_join_requests()'), pg_temp.waiting('56', :'ra'), pg_temp.answer('56', gen_random_uuid()::text, 'true', 'x')],
  array_fill(pg_temp.err('42501', 'not_authenticated'), ARRAY[5]),
  'an anonymous sign-in is refused everywhere'
);
SELECT is(
  (SELECT array_agg(pg_temp.run_as(NULL, q) ->> 'code') FROM unnest(ARRAY['SELECT * FROM public.preview_invitation(NULL)', 'SELECT * FROM public.request_to_join(NULL)', 'SELECT * FROM public.my_join_requests()', 'SELECT * FROM public.list_join_requests(NULL)', 'SELECT * FROM public.answer_join_request(NULL, true, NULL)']) q),
  array_fill('42501'::text, ARRAY[5]),
  'nobody calls anything without a session'
);

-- ---------------------------------------------------------------------------
-- 2. Asking, and what someone who waits can read
-- ---------------------------------------------------------------------------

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
      ('confirm()', format('SELECT public.confirm_watch_session(%L, %L, %L, %L, ARRAY[%L]::uuid[], %L, 0)', p_room, '10000000-0000-4000-8000-000000000051', p_cycle, 'w', '20000000-0000-4000-8000-000000000051', '{}')),
      ('catch-up()', format('SELECT public.record_solo_viewing(%L, ARRAY[%L]::uuid[], %L, %L)', '10000000-0000-4000-8000-000000000051', '20000000-0000-4000-8000-000000000051', 'w', p_cycle))
  ) s(name, sql), LATERAL pg_temp.as_(p_who, replace(s.sql, '%', '%%')) r
$$;

SELECT pg_temp.ask('54', :'la') -> 0 AS zoe \gset
SELECT :'zoe'::jsonb ->> 'request_id' AS qz \gset
SELECT is(
  :'zoe'::jsonb #- '{requested_at}',
  jsonb_build_object('state', 'waiting', 'room_id', NULL, 'request_id', :'qz'),
  'asking creates a request, and does not give the ID of the room'
);
SELECT is(
  pg_temp.seen('54', :'ra', :'cycle'),
  '{"rooms": 0, "memberships": 0, "playlist_entries": 0, "collective_cycles": 0, "watch_sessions": 0, "watch_session_episodes": 0, "watch_session_attendees": 0, "viewings": 0, "library_entries": "permission denied for table library_entries", "rewatch_reminders": "permission denied for table rewatch_reminders", "solo_recordings": "permission denied for table solo_recordings", "viewing_episode_coverage": 0, "profiles": 1, "invitations": "permission denied for table invitations", "join_requests": "permission denied for table join_requests", "notifications": "permission denied for table notifications", "archive_requests": "permission denied for table archive_requests", "playlist_freezes": "permission denied for table playlist_freezes", "watch_session_corrections": "permission denied for table watch_session_corrections", "external_mappings": "permission denied for table external_mappings", "catalog_refresh_issues": "permission denied for table catalog_refresh_issues", "members()": "room_unavailable", "progress()": "room_unavailable", "resume()": "room_unavailable", "last()": "room_unavailable", "playlist()": "room_unavailable", "propose()": "room_unavailable", "withdraw()": "room_unavailable", "history()": "room_unavailable", "current()": "room_unavailable", "start()": "room_unavailable", "stop()": "room_unavailable", "move()": "room_unavailable", "links()": "room_unavailable", "new link()": "room_unavailable", "requests()": "room_unavailable", "cycle()": "room_unavailable", "confirm()": "room_unavailable", "catch-up()": "room_unavailable"}'::jsonb,
  'someone who waits reads nothing of the room, table by table and function by function'
);
SELECT is(
  (SELECT count(*) FROM jsonb_each(pg_temp.seen('52', :'ra', :'cycle')) e WHERE jsonb_typeof(e.value) = 'number' AND e.value > '0')::integer,
  19,
  'while a member gets something from 19 of them: the check above does see'
);
SELECT is(
  pg_temp.ask('54', :'la') -> 0,
  :'zoe'::jsonb,
  'asking again returns the same request'
);
SELECT is(
  ARRAY[pg_temp.look('54', :'la') -> 0 ->> 'state', pg_temp.look('54', :'la') -> 0 ->> 'room_id'],
  ARRAY['waiting', NULL],
  'the link says that they wait'
);
SELECT is(
  pg_temp.as_('54', 'SELECT * FROM public.my_join_requests()'),
  jsonb_build_array(jsonb_build_object('id', :'qz', 'room_name', 'Room A', 'requested_at', :'zoe'::jsonb -> 'requested_at')),
  'their own list has the name of the room and the date'
);
SELECT is(
  pg_temp.as_('58', 'SELECT * FROM public.my_join_requests()'),
  '[]'::jsonb,
  'nobody else has it in theirs'
);
SELECT is(
  pg_temp.ask('52', :'la'),
  jsonb_build_array(jsonb_build_object('state', 'member', 'room_id', :'ra', 'request_id', NULL, 'requested_at', NULL)),
  'a member who asks is told so'
);
SELECT is(
  pg_temp.ask('57', :'la'),
  pg_temp.err('22023', 'display_name_required'),
  'someone without a name has to give one first'
);
SELECT is(
  pg_temp.ask('57', 'unknown'),
  pg_temp.err('42501', 'invitation_unavailable'),
  'but a bad link is said first'
);
SELECT is(
  (SELECT count(*) FROM public.join_requests)::integer,
  1,
  'one request exists after all this'
);
SELECT is(
  ARRAY[pg_temp.look('53', :'la') -> 0 ->> 'state', pg_temp.ask('53', :'la') -> 0 ->> 'state'],
  ARRAY['none', 'waiting'],
  'someone removed can ask with a link created since'
);

-- ---------------------------------------------------------------------------
-- 3. The creator's list and answer
-- ---------------------------------------------------------------------------

SELECT is(
  pg_temp.waiting('51', :'ra'),
  '["Zoe", "Phil"]'::jsonb,
  'the creator sees the names, oldest first'
);
SELECT is(
  (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(pg_temp.as_('51', 'SELECT * FROM public.list_join_requests(%L)', :'ra') -> 0) k),
  ARRAY['display_name', 'id', 'requested_at'],
  'and nothing else about them'
);
SELECT is(
  ARRAY[pg_temp.waiting('52', :'ra'), pg_temp.waiting('53', :'ra'), pg_temp.waiting('54', :'ra'), pg_temp.waiting('55', :'ra'), pg_temp.waiting('51', :'rb'), pg_temp.waiting('51', gen_random_uuid()::text)],
  array_fill(pg_temp.err('42501', 'room_unavailable'), ARRAY[6]),
  'member, someone who waits, creator of another room and unknown room get one answer'
);
SELECT is(
  ARRAY[pg_temp.answer('52', :'qz', 'true', 'Zoe'), pg_temp.answer('54', :'qz', 'true', 'Zoe'), pg_temp.answer('55', :'qz', 'true', 'Zoe'), pg_temp.answer('55', :'qz', NULL, 'Zoe'), pg_temp.answer('51', gen_random_uuid()::text, 'true', 'Zoe'), pg_temp.answer('51', NULL, 'true', 'Zoe')],
  array_fill(pg_temp.err('42501', 'room_unavailable'), ARRAY[6]),
  'the same for an answer: only the creator, and not the person themself'
);
SELECT is(
  pg_temp.answer('51', :'qz', NULL, 'Zoe'),
  pg_temp.err('22023', 'answer_required'),
  'no answer is not a refusal'
);
SELECT pg_temp.as_('54', $q$ SELECT * FROM public.set_my_display_name('Zoe B.') $q$) AS renamed \gset
SELECT is(
  ARRAY[pg_temp.answer('51', :'qz', 'true', 'Zoe'), pg_temp.answer('51', :'qz', 'true', NULL)],
  array_fill(pg_temp.err('23514', 'display_name_changed'), ARRAY[2]),
  'a name that changed since the list is not accepted'
);
SELECT is(
  pg_temp.waiting('51', :'ra'),
  '["Zoe B.", "Phil"]'::jsonb,
  'the request still waits, under the new name'
);
SELECT clock_timestamp() AS before_answer \gset
SELECT is(
  pg_temp.answer('51', :'qz', 'true', 'Zoe B.'),
  jsonb_build_array(jsonb_build_object('id', :'qz', 'outcome', 'accepted')),
  'the creator accepts the name seen'
);
SELECT is(
  (SELECT jsonb_agg(jsonb_build_array(m.role, m.display_name_snapshot, m.ended_at, m.started_at > :'before_answer', m.started_at = q.closed_at, m.invitation_id = q.invitation_id)) FROM public.memberships m JOIN public.join_requests q ON q.id = :'qz' WHERE m.room_id = :'ra' AND m.member_id = '00000000-0000-4000-8000-000000000054'),
  '[["member", "Zoe B.", null, true, true, true]]'::jsonb,
  'one membership, with that name and the link, which starts at the approval'
);
SELECT is(
  pg_temp.answer('51', :'qz', 'true', 'Zoe'),
  jsonb_build_array(jsonb_build_object('id', :'qz', 'outcome', 'accepted')),
  'accepting again returns the same row, whatever the name'
);
SELECT is(
  pg_temp.answer('51', :'qz', 'false', NULL),
  pg_temp.err('23514', 'join_request_closed'),
  'an accepted request can no longer be refused'
);
SELECT is(
  (SELECT count(*) FROM public.memberships WHERE member_id = '00000000-0000-4000-8000-000000000054')::integer,
  1,
  'and there is still one membership'
);
SELECT is(
  ARRAY[pg_temp.as_('54', 'SELECT id FROM public.rooms') -> 0 ->> 'id', pg_temp.look('54', :'la') -> 0 ->> 'state', pg_temp.as_('54', 'SELECT * FROM public.my_join_requests()')::text],
  ARRAY[:'ra', 'member', '[]'],
  'the person reads the room, and no longer waits'
);
SELECT is(
  (SELECT r -> 'outstanding_episode_ids' FROM jsonb_array_elements(pg_temp.as_('54', 'SELECT * FROM public.get_cycle_progress(%L)', :'cycle')) r WHERE r ->> 'display_name' = 'Zoe B.'),
  '[]'::jsonb,
  'earlier sessions give them nothing to catch up'
);
SELECT id AS qp FROM public.join_requests WHERE member_id = '00000000-0000-4000-8000-000000000053' \gset
SELECT is(
  ARRAY[pg_temp.answer('51', :'qp', 'false', NULL), pg_temp.answer('51', :'qp', 'false', 'Phil')],
  array_fill(jsonb_build_array(jsonb_build_object('id', :'qp', 'outcome', 'refused')), ARRAY[2]),
  'the creator refuses, twice'
);
SELECT is(
  pg_temp.answer('51', :'qp', 'true', 'Phil'),
  pg_temp.err('23514', 'join_request_closed'),
  'a refused request can no longer be accepted'
);
SELECT is(
  ARRAY[pg_temp.look('53', :'la'), pg_temp.ask('53', :'la')],
  array_fill(pg_temp.err('42501', 'invitation_unavailable'), ARRAY[2]),
  'someone refused gets the answer of a bad link'
);
SELECT is(
  pg_temp.as_('53', 'SELECT * FROM public.my_join_requests()'),
  '[]'::jsonb,
  'and their request leaves their list'
);

-- ---------------------------------------------------------------------------
-- 4. What closes a request without an answer
-- ---------------------------------------------------------------------------

SELECT pg_temp.ask('58', :'la') -> 0 ->> 'request_id' AS qm \gset
SELECT pg_temp.ask('58', :'lb') -> 0 ->> 'request_id' AS qmb \gset
SELECT pg_temp.new_link('51', :'ra') AS la2 \gset
SELECT is(
  ARRAY[pg_temp.waiting('51', :'ra'), pg_temp.answer('51', :'qm', 'true', 'Max'), pg_temp.answer('51', :'qm', 'false', NULL)],
  ARRAY['[]'::jsonb, pg_temp.err('23514', 'join_request_closed'), pg_temp.err('23514', 'join_request_closed')],
  'replacing the link closes the requests made with it'
);
SELECT is(
  pg_temp.waiting('55', :'rb'),
  '["Max"]'::jsonb,
  'and none of another room'
);
SELECT is(
  ARRAY[pg_temp.look('58', :'la'), pg_temp.ask('58', :'la'), pg_temp.look('52', :'la')],
  array_fill(pg_temp.err('42501', 'invitation_unavailable'), ARRAY[3]),
  'the replaced link is dead for everyone'
);
SELECT is(
  ARRAY[pg_temp.look('58', :'la2') -> 0 ->> 'state', pg_temp.ask('58', :'la2') -> 0 ->> 'state', pg_temp.ask('53', :'la2') -> 0 ->> 'state'],
  ARRAY['none', 'waiting', 'waiting'],
  'with the new link, both that person and someone refused before can ask'
);
SELECT id AS la2id FROM public.invitations WHERE room_id = :'ra' AND revoked_at IS NULL \gset
SELECT pg_temp.as_('51', 'SELECT * FROM public.revoke_invitation(%L)', :'la2id') AS revoked \gset
SELECT is(
  ARRAY[:'revoked'::jsonb -> 0 -> 'state', pg_temp.waiting('51', :'ra'), pg_temp.as_('53', 'SELECT * FROM public.my_join_requests()')],
  ARRAY['"revoked"', '[]', '[]']::jsonb[],
  'ending the link closes its requests, and answers as before'
);
SELECT is(
  (SELECT array_agg(DISTINCT outcome) FROM public.join_requests WHERE invitation_id = :'la2id'),
  ARRAY['closed'],
  'a request closed that way is not a refusal'
);
SELECT is(
  ARRAY[pg_temp.look('58', :'la2'), pg_temp.ask('58', :'la2')],
  array_fill(pg_temp.err('42501', 'invitation_unavailable'), ARRAY[2]),
  'a link the creator ended opens nothing, to look and to ask'
);
SELECT pg_temp.new_link('51', :'ra') AS la3 \gset
SELECT pg_temp.ask('58', :'la3') -> 0 ->> 'request_id' AS qm3 \gset
UPDATE public.invitations SET created_at = created_at - interval '8 days', expires_at = expires_at - interval '8 days' WHERE room_id = :'ra' AND revoked_at IS NULL;
SELECT is(
  ARRAY[pg_temp.look('58', :'la3'), pg_temp.ask('58', :'la3'), pg_temp.ask('59', :'la3')],
  array_fill(pg_temp.err('42501', 'invitation_unavailable'), ARRAY[3]),
  'an expired link takes no new request'
);
SELECT is(
  ARRAY[pg_temp.waiting('51', :'ra')::text, pg_temp.as_('58', 'SELECT * FROM public.my_join_requests()') -> 0 ->> 'id'],
  ARRAY['["Max"]', :'qm3'],
  'but the expiry alone leaves the open one'
);
UPDATE public.join_requests SET requested_at = clock_timestamp() - interval '7 days' WHERE id = :'qm3';
SELECT is(
  ARRAY[pg_temp.waiting('51', :'ra'), jsonb_path_query_array(pg_temp.as_('58', 'SELECT * FROM public.my_join_requests()'), '$[*].room_name'), pg_temp.answer('51', :'qm3', 'true', 'Max'), pg_temp.answer('51', :'qm3', 'false', NULL)],
  ARRAY['[]', '["Room B"]', pg_temp.err('23514', 'join_request_closed'), pg_temp.err('23514', 'join_request_closed')]::jsonb[],
  'after 7 days it is closed, on both sides'
);
UPDATE public.invitations SET expires_at = now() + interval '1 day' WHERE room_id = :'ra' AND revoked_at IS NULL;
SELECT is(
  ARRAY[pg_temp.look('58', :'la3') -> 0 ->> 'state', (pg_temp.ask('58', :'la3') -> 0 ->> 'request_id' <> :'qm3')::text, pg_temp.waiting('51', :'ra')::text],
  ARRAY['none', 'true', '["Max"]'],
  'and with a live link they can ask again'
);
UPDATE public.memberships SET ended_at = clock_timestamp(), end_reason = 'removed' WHERE member_id = '00000000-0000-4000-8000-000000000054';
SELECT is(
  ARRAY[pg_temp.look('54', :'la3'), pg_temp.ask('54', :'la3')],
  array_fill(pg_temp.err('42501', 'invitation_unavailable'), ARRAY[2]),
  'someone removed gets the answer of a bad link when it is older than the removal'
);
SELECT is(
  ARRAY[pg_temp.look('54', :'lb') -> 0 ->> 'state', pg_temp.look('53', :'lb') -> 0 ->> 'state'],
  ARRAY['none', 'none'],
  'removed from or refused by one room, they can still use the link of another'
);
UPDATE public.rooms SET archived_at = now() WHERE id = :'rb';
SELECT is(
  ARRAY[pg_temp.look('54', :'lb'), pg_temp.ask('54', :'lb'), pg_temp.look('55', :'lb')],
  array_fill(pg_temp.err('42501', 'invitation_unavailable'), ARRAY[3]),
  'the link of an archived room is dead'
);
SELECT is(
  ARRAY[pg_temp.waiting('55', :'rb'), pg_temp.answer('55', :'qmb', 'true', 'Max'), pg_temp.answer('55', :'qmb', 'false', NULL)],
  ARRAY['[]'::jsonb, pg_temp.err('23514', 'room_archived'), pg_temp.err('23514', 'room_archived')],
  'archiving closes the requests, and no answer is taken'
);
SELECT is(
  (SELECT outcome FROM public.join_requests WHERE id = :'qmb'),
  'closed',
  'for good, not only while the room is archived'
);

-- ---------------------------------------------------------------------------
-- 5. The table
-- ---------------------------------------------------------------------------

SELECT throws_ok(
  format($$ INSERT INTO public.join_requests (room_id, member_id, invitation_id) VALUES (%L, '00000000-0000-4000-8000-000000000059', %L) $$, :'rb', :'la2id'),
  '23503',
  NULL,
  'a request cannot carry the link of another room'
);
SELECT throws_ok(
  format($$ INSERT INTO public.join_requests (room_id, member_id, invitation_id) VALUES (%1$L, '00000000-0000-4000-8000-000000000059', %2$L), (%1$L, '00000000-0000-4000-8000-000000000059', %2$L) $$, :'ra', :'la2id'),
  '23505',
  NULL,
  'one unanswered request per person and room'
);

SELECT * FROM finish();
ROLLBACK;
