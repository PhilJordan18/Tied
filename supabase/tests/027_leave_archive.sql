-- #61: leaving an archived room, and the proof that an archive refuses every write.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(23);

-- Lina runs every room below, with Noah and Phil in some. Max and Zoe were in room 1; Sami is in it, blocked. Omar
-- asks to come in.
INSERT INTO auth.users (id, email, raw_user_meta_data)
SELECT ('00000000-0000-4000-8000-0000000000' || who)::uuid, who || '-leave-archive@example.test', jsonb_build_object('display_name', name)
FROM (VALUES ('a1', 'Lina'), ('a2', 'Noah'), ('a3', 'Phil'), ('a4', 'Max'), ('a5', 'Omar'), ('a7', 'Zoe'), ('a8', 'Sami')) p(who, name);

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
CREATE FUNCTION pg_temp.as_(p_who text, p_sql text, VARIADIC p_args text[] DEFAULT '{}') RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.run_as(('00000000-0000-4000-8000-0000000000' || p_who)::uuid, format(p_sql, VARIADIC p_args))
$$;
CREATE FUNCTION pg_temp.room(p_room text) RETURNS text LANGUAGE sql AS $$ SELECT '40000000-0000-4000-8000-0000000000' || p_room $$;
CREATE FUNCTION pg_temp.seat(p_room text, p_who text) RETURNS text LANGUAGE sql AS $$ SELECT '50000000-0000-4000-8000-00000000' || p_room || p_who $$;
CREATE FUNCTION pg_temp.open_room(p_room text, p_others text) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.rooms (id, name, creator_id) VALUES (pg_temp.room(p_room)::uuid, 'Room ' || p_room, '00000000-0000-4000-8000-0000000000a1');
  INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at)
  SELECT pg_temp.seat(p_room, who)::uuid, pg_temp.room(p_room)::uuid, ('00000000-0000-4000-8000-0000000000' || who)::uuid,
    CASE who WHEN 'a1' THEN 'creator' ELSE 'member' END, (SELECT display_name FROM public.profiles WHERE id = ('00000000-0000-4000-8000-0000000000' || who)::uuid), '2026-01-01'
  FROM unnest(string_to_array(trim('a1 ' || p_others), ' ')) who;
$$;
CREATE FUNCTION pg_temp.short(p_answer jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(p_answer) = 'object' THEN split_part(p_answer ->> 'message', ':', 1) ELSE 'ok' END
$$;
-- leave_room, close_room and archive_room: a person, with their own admission.
CREATE FUNCTION pg_temp.go(p_operation text, p_who text, p_room text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, 'SELECT * FROM public.' || p_operation || '(%L, %L)', pg_temp.room(p_room), pg_temp.seat(p_room, p_who))
$$;
CREATE FUNCTION pg_temp.row_of(p_room text, p_who text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_agg(jsonb_build_object('membership_id', id, 'ended_at', ended_at)) FROM public.memberships WHERE id = pg_temp.seat(p_room, p_who)::uuid AND ended_at IS NOT NULL
$$;
-- What the page of an archive shows, but for its members. In the sessions, who can still be
-- chosen in a correction changes with every departure, and serves nothing in an archive.
CREATE FUNCTION pg_temp.page(p_who text, p_room text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_object_agg(q, pg_temp.as_(p_who, q, pg_temp.room(p_room))) FROM unnest(ARRAY[
    'SELECT id, name, archived_at FROM public.rooms WHERE id = %L', 'SELECT to_jsonb(s) - ''attendee_membership_ids'' - ''former_attendee_names'' AS s FROM public.list_room_sessions(%L, NULL) s', 'SELECT to_jsonb(s) - ''former_attendee_names'' AS s FROM public.list_deleted_sessions(%L) s',
    'SELECT * FROM public.list_playlist(%L)', 'SELECT * FROM public.get_current_title(%L)', 'SELECT * FROM public.get_archive_request(%L)',
    'SELECT session_id, display_name_snapshot FROM public.watch_session_attendees WHERE room_id = %L']) q
$$;
CREATE FUNCTION pg_temp.members(p_who text, p_room text) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(r ->> 'message', (SELECT string_agg(m ->> 'display_name', ' ' ORDER BY m ->> 'display_name') FROM jsonb_array_elements(CASE WHEN jsonb_typeof(r) = 'array' THEN r ELSE '[]' END) m))
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.list_room_members(%L)', pg_temp.room(p_room)) r
$$;
-- Every row of every table of the app.
CREATE FUNCTION pg_temp.everything() RETURNS text LANGUAGE plpgsql AS $$
DECLARE v_all text := ''; v_one text; v_table regclass;
BEGIN
  FOR v_table IN SELECT c.oid::regclass FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p') ORDER BY c.oid LOOP
    EXECUTE format('SELECT md5(COALESCE(string_agg(t::text, E''\n'' ORDER BY t::text), '''')) FROM %s t', v_table) INTO v_one;
    v_all := v_all || v_one;
  END LOOP;
  RETURN md5(v_all);
END;
$$;

INSERT INTO public.works (id, kind, title) SELECT ('10000000-0000-4000-8000-0000000000' || f)::uuid, 'film', f FROM unnest(ARRAY['f1', 'f2', 'f3', 'f4', 'f5']) f;
INSERT INTO public.episodes (id, work_id, kind, ordinal) SELECT ('20000000-0000-4000-8000-0000000000' || f)::uuid, ('10000000-0000-4000-8000-0000000000' || f)::uuid, 'film', 1 FROM unnest(ARRAY['f1', 'f2', 'f3', 'f4', 'f5']) f;

-- A room with a playlist, an evening of Lina and Noah, another one deleted, a link and Omar waiting.
CREATE FUNCTION pg_temp.furnish(p_room text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_token text; v_answer jsonb; v_call text;
BEGIN
  FOREACH v_call IN ARRAY ARRAY['a1 f1', 'a2 f2', 'a1 f3'] LOOP
    PERFORM pg_temp.as_(left(v_call, 2), 'SELECT * FROM public.propose_title(%L, %L)', pg_temp.room(p_room), '10000000-0000-4000-8000-0000000000' || right(v_call, 2));
  END LOOP;
  PERFORM pg_temp.as_('a1', 'SELECT * FROM public.start_title(%L, %L)', pg_temp.room(p_room),
    (SELECT id::text FROM public.playlist_entries WHERE room_id = pg_temp.room(p_room)::uuid AND work_id::text LIKE '%f1'));
  FOREACH v_call IN ARRAY ARRAY['f1', 'f5'] LOOP
    v_answer := pg_temp.as_('a1', 'SELECT * FROM public.confirm_watch_session(%L, %L, NULL, %L, ARRAY[%L]::uuid[], ARRAY[%L, %L]::uuid[], 1)', pg_temp.room(p_room),
      '10000000-0000-4000-8000-0000000000' || v_call, v_call, '20000000-0000-4000-8000-0000000000' || v_call, pg_temp.seat(p_room, 'a1'), pg_temp.seat(p_room, 'a2'));
  END LOOP;
  PERFORM pg_temp.as_('a1', 'SELECT * FROM public.delete_watch_session(%L, 1)', v_answer -> 0 ->> 'session_id');
  v_token := pg_temp.as_('a1', 'SELECT * FROM public.create_invitation(%L)', pg_temp.room(p_room)) -> 0 ->> 'token';
  PERFORM set_config('test.token_' || p_room, v_token, true);
  PERFORM pg_temp.as_('a5', 'SELECT * FROM public.request_to_join(%L)', v_token);
END;
$$;
CREATE FUNCTION pg_temp.archive(p_room text, p_by text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.short(pg_temp.as_(p_by, 'SELECT * FROM public.answer_archive_request(%L, true)',
    pg_temp.as_('a1', 'SELECT * FROM public.request_archive(%L, %L, %L)', pg_temp.room(p_room), pg_temp.seat(p_room, 'a1'), 'the end') -> 0 ->> 'request_id'))
$$;

-- ---------------------------------------------------------------------------
-- 1. Leaving
-- ---------------------------------------------------------------------------

-- Before the archive, Max left and Zoe was removed. Sami is blocked, and still in the room.
SELECT pg_temp.open_room('01', 'a2 a3 a4 a7 a8'), pg_temp.furnish('01'), pg_temp.go('leave_room', 'a4', '01') \g /dev/null
SELECT pg_temp.as_('a1', 'SELECT * FROM public.remove_member(%L, %L)', pg_temp.room('01'), pg_temp.seat('01', 'a7')) AS x \gset
UPDATE auth.users SET banned_until = 'infinity' WHERE id = '00000000-0000-4000-8000-0000000000a8';
SELECT is(pg_temp.archive('01', 'a2'), 'ok', 'the room is archived');
SELECT archived_at AS archived FROM public.rooms WHERE id = pg_temp.room('01')::uuid \gset
SELECT pg_temp.page('a2', '01') AS noah, pg_temp.page('a3', '01') AS phil, pg_temp.as_('a1', 'SELECT id, work_id FROM public.viewings') AS hers, (SELECT count(*) FROM public.notifications) AS told, pg_temp.everything() AS rows \gset
SELECT is(
  ARRAY[pg_temp.short(pg_temp.go('close_room', 'a1', '01')), pg_temp.short(pg_temp.as_('a1', 'SELECT * FROM public.hand_over_room(%L, %L, NULL)', pg_temp.room('01'), pg_temp.seat('01', 'a1'))),
    pg_temp.short(pg_temp.as_('a5', 'SELECT * FROM public.leave_room(%L, %L)', pg_temp.room('01'), pg_temp.seat('01', 'a1'))), pg_temp.short(pg_temp.as_('a2', 'SELECT * FROM public.leave_room(%L, %L)', pg_temp.room('01'), pg_temp.seat('01', 'a1'))),
    pg_temp.short(pg_temp.as_('a1', 'SELECT * FROM public.leave_room(%L, NULL)', pg_temp.room('01'))), pg_temp.everything()],
  ARRAY['room_archived', 'room_archived', 'room_unavailable', 'room_unavailable', 'room_unavailable', :'rows'], 'still in it, Lina neither closes it nor hands it over, and nobody leaves for her'
);

-- A failure at the last step.
CREATE FUNCTION pg_temp.fail() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'broken'; END; $$;
CREATE TRIGGER zz_fail AFTER UPDATE ON public.memberships FOR EACH ROW EXECUTE FUNCTION pg_temp.fail();
SELECT pg_temp.short(pg_temp.go('leave_room', 'a1', '01')) AS broken \gset
DROP TRIGGER zz_fail ON public.memberships;
SELECT is(ARRAY[:'broken', pg_temp.everything()], ARRAY['broken', :'rows'], 'a failure leaves her in it');

SELECT pg_temp.go('leave_room', 'a1', '01') AS lina \gset
SELECT is(:'lina'::jsonb, pg_temp.row_of('01', 'a1'), 'Lina, who ran it, leaves: her admission and its end');
SELECT is(
  (SELECT ARRAY[r.archived_at = :'archived', (SELECT end_reason = 'left' FROM public.memberships WHERE id = pg_temp.seat('01', 'a1')::uuid),
    NOT EXISTS (SELECT 1 FROM public.memberships m WHERE m.room_id = r.id AND m.role = 'creator' AND m.ended_at IS NULL), (SELECT count(*) FROM public.notifications) = :told]
   FROM public.rooms r WHERE r.id = pg_temp.room('01')::uuid),
  ARRAY[true, true, true, true], 'the archive keeps its date, nobody takes over and nobody is told'
);
SELECT is(ARRAY[pg_temp.page('a2', '01'), pg_temp.page('a3', '01')], ARRAY[:'noah', :'phil']::jsonb[], 'Noah and Phil read exactly the same, her name included');
SELECT is(ARRAY[pg_temp.members('a2', '01'), pg_temp.members('a3', '01'), pg_temp.members('a1', '01')], ARRAY['Noah Phil Sami', 'Noah Phil Sami', 'room_unavailable'], 'she is no longer among the members');
SELECT is(
  ARRAY[(SELECT count(*) FROM jsonb_each(pg_temp.page('a1', '01')) e WHERE e.value <> '[]' AND e.value ->> 'message' IS DISTINCT FROM 'room_unavailable'),
    (pg_temp.as_('a1', 'SELECT id, work_id FROM public.viewings') = :'hers' AND jsonb_array_length(:'hers') > 0)::int::bigint,
    (SELECT count(*) FROM jsonb_array_elements(pg_temp.as_('a1', 'SELECT * FROM public.list_notifications()')) n WHERE n ->> 'kind' = 'room_archived' AND n ->> 'room_id' IS NOT NULL)],
  ARRAY[0, 1, 0]::bigint[], 'she reads nothing of it any more, and keeps what she watched'
);
SELECT pg_temp.everything() AS rows \gset
SELECT is(
  ARRAY[pg_temp.go('leave_room', 'a1', '01') = :'lina', pg_temp.short(pg_temp.go('close_room', 'a1', '01')) = 'room_unavailable',
    pg_temp.short(pg_temp.as_('a1', 'SELECT * FROM public.hand_over_room(%L, %L, NULL)', pg_temp.room('01'), pg_temp.seat('01', 'a1'))) = 'room_unavailable',
    pg_temp.short(pg_temp.go('archive_room', 'a1', '01')) = 'room_unavailable', pg_temp.everything() = :'rows'],
  ARRAY[true, true, true, true, true], 'sent again: the same row. She did not close the room, and does nothing more in it'
);
-- Who still gets something from the page of a room.
CREATE FUNCTION pg_temp.readers(p_room text) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg(who, ' ' ORDER BY who), 'nobody') FROM unnest(ARRAY['a1', 'a2', 'a3', 'a4', 'a5', 'a7', 'a8']) who
  WHERE EXISTS (SELECT 1 FROM jsonb_each(pg_temp.page(who, p_room)) e WHERE e.value <> '[]' AND e.value ->> 'message' IS NULL)
$$;
SELECT pg_temp.go('leave_room', 'a3', '01'), pg_temp.go('leave_room', 'a2', '01') \g /dev/null
SELECT pg_temp.readers('01') AS blocked_, pg_temp.short(pg_temp.go('leave_room', 'a8', '01')) AS stuck \gset
UPDATE auth.users SET banned_until = NULL WHERE id = '00000000-0000-4000-8000-0000000000a8';
SELECT is(ARRAY[:'blocked_', :'stuck', pg_temp.readers('01')], ARRAY['nobody', 'not_authenticated', 'a8'], 'Sami, blocked, neither reads nor leaves; unblocked, he is still a member, and the only one');
SELECT pg_temp.go('leave_room', 'a8', '01') AS x \gset
SELECT is(
  ARRAY[pg_temp.readers('01'), EXISTS (SELECT 1 FROM public.watch_sessions WHERE room_id = pg_temp.room('01')::uuid AND deleted_at IS NULL)::text],
  ARRAY['nobody', 'true'], 'the last one leaves: nobody reads it, whatever they were in it, and nothing is erased'
);

-- Alone: archived, then left at once. And a room closed, for comparison.
SELECT pg_temp.open_room('02', ''), pg_temp.open_room('03', '') \g /dev/null
SELECT pg_temp.short(pg_temp.go('archive_room', 'a1', '02')) AS kept, pg_temp.go('leave_room', 'a1', '02') AS gone \gset
SELECT is(ARRAY[:'kept', pg_temp.short(pg_temp.go('close_room', 'a1', '02')), (pg_temp.go('leave_room', 'a1', '02') = :'gone')::text, (pg_temp.row_of('02', 'a1') = :'gone')::text],
  ARRAY['ok', 'room_unavailable', 'true', 'true'], 'an archive left just after it was made was not closed');
SELECT pg_temp.go('close_room', 'a1', '03') AS shut \gset
SELECT is(ARRAY[pg_temp.go('close_room', 'a1', '03'), pg_temp.go('leave_room', 'a1', '03'), pg_temp.row_of('03', 'a1')], array_fill(:'shut'::jsonb, ARRAY[3]), 'a room closed still says so, sent again');

-- ---------------------------------------------------------------------------
-- 2. An archive refuses every write
-- ---------------------------------------------------------------------------

-- Every function a signed-in person can call. `write`: it writes in a room. `read`: it writes
-- nothing. Both are called below, so a write listed as a read is seen. `person`: it writes only
-- what belongs to the person, or a new room.
CREATE TEMP TABLE operation (signature text PRIMARY KEY, kind text, call text, open_ text[], archived text[]);
GRANT SELECT ON operation TO authenticated;
INSERT INTO operation VALUES
  -- What Lina, who runs the room, then Noah get: while it is in use, then in the archive. `!`: something was written.
  ('create_invitation(uuid)', 'write', '({room})', '{ok!,room_unavailable}', '{room_archived,room_unavailable}'),
  ('revoke_invitation(uuid)', 'write', '({link})', '{ok!,room_unavailable}', '{room_archived,room_unavailable}'),
  ('request_to_join(text)', 'write', '({token})', '{ok,ok}', '{invitation_unavailable,invitation_unavailable}'),
  ('answer_join_request(uuid, boolean, text)', 'write', '({omar}, true, ''Omar'')', '{ok!,room_unavailable}', '{room_archived,room_unavailable}'),
  ('remove_member(uuid, uuid)', 'write', '({room}, {phil})', '{ok!,room_unavailable}', '{room_archived,room_unavailable}'),
  ('hand_over_room(uuid, uuid, uuid)', 'write', '({room}, {me}, NULL)', '{ok!,room_unavailable}', '{room_archived,room_unavailable}'),
  ('close_room(uuid, uuid)', 'write', '({room}, {me})', '{members_remain,room_unavailable}', '{room_archived,room_unavailable}'),
  ('request_archive(uuid, uuid, text)', 'write', '({room}, {me}, ''again'')', '{ok!,room_unavailable}', '{room_archived,room_unavailable}'),
  ('answer_archive_request(uuid, boolean)', 'write', '({request}, false)', NULL, '{room_unavailable,archive_request_closed}'),
  ('cancel_archive_request(uuid)', 'write', '({request})', NULL, '{archive_request_closed,room_unavailable}'),
  ('archive_room(uuid, uuid)', 'write', '({room}, {me})', '{members_remain,room_unavailable}', '{ok,room_unavailable}'),
  ('start_room_rewatch(uuid, uuid)', 'write', '({room}, {cycle})', '{ok!,room_unavailable}', '{room_archived,room_unavailable}'),
  ('confirm_watch_session(uuid, uuid, uuid, text, uuid[], uuid[], integer)', 'write', '({room}, {f2}, NULL, ''new'', ARRAY[{film2}]::uuid[], ARRAY[{me}]::uuid[], 1)', '{ok!,ok!}', '{room_archived,room_archived}'),
  ('correct_watch_session(uuid, uuid[], uuid[], integer, text)', 'write', '({session}, ARRAY[{film1}]::uuid[], ARRAY[{me}]::uuid[], 1, ''fix'')', '{ok!,ok!}', '{room_archived,room_archived}'),
  ('preview_session_correction(uuid, uuid[], uuid[], integer)', 'write', '({session}, ARRAY[{film1}]::uuid[], ARRAY[{me}]::uuid[], 1)', '{ok,ok}', '{room_archived,room_archived}'),
  ('delete_watch_session(uuid, integer)', 'write', '({session}, 1)', '{ok!,ok!}', '{room_archived,room_archived}'),
  ('preview_session_deletion(uuid, integer)', 'write', '({session}, 1)', '{ok,ok}', '{room_archived,room_archived}'),
  ('record_solo_viewing(uuid, uuid[], text, uuid, uuid)', 'write', '({f1}, ARRAY[{film1}]::uuid[], ''alone'', {cycle})', '{ok!,ok!}', '{room_archived,room_archived}'),
  ('rate_viewing(uuid, integer)', 'write', '({viewing}, 7)', '{ok!,ok!}', '{room_archived,room_archived}'),
  ('propose_title(uuid, uuid)', 'write', '({room}, {f4})', '{ok!,ok!}', '{room_archived,room_archived}'),
  ('withdraw_title(uuid, uuid)', 'write', '({room}, {entry2})', '{ok!,ok!}', '{room_archived,room_archived}'),
  ('move_title(uuid, uuid, uuid)', 'write', '({room}, {entry3}, NULL)', '{ok!,ok!}', '{room_archived,room_archived}'),
  ('reorder_playlist(uuid, uuid[], uuid[])', 'write', '({room}, ARRAY[{entry2}, {entry3}]::uuid[], ARRAY[{entry3}, {entry2}]::uuid[])', '{ok!,ok!}', '{room_archived,room_archived}'),
  ('freeze_playlist(uuid, uuid[])', 'write', '({room}, ARRAY[{entry2}, {entry3}]::uuid[])', '{ok!,ok!}', '{room_archived,room_archived}'),
  -- Nothing is frozen here: refused for that, once past the check of the archive.
  ('unfreeze_playlist(uuid, uuid)', 'write', '({room}, {entry2})', '{playlist_changed,playlist_changed}', '{room_archived,room_archived}'),
  ('start_title(uuid, uuid)', 'write', '({room}, {entry2})', '{ok!,ok!}', '{room_archived,room_archived}'),
  ('stop_title(uuid, uuid, boolean)', 'write', '({room}, {entry1}, true)', '{ok!,ok!}', '{room_archived,room_archived}'),
  -- The only write an archive accepts.
  ('leave_room(uuid, uuid)', 'write', '({room}, {me})', '{creator_cannot_leave,ok!}', '{ok!,ok!}');
INSERT INTO operation (signature, kind) SELECT unnest(ARRAY['create_room(text, text)', 'set_my_display_name(text)', 'set_library_status(uuid, text)', 'remove_from_library(uuid)', 'add_rewatch_reminder(uuid)', 'remove_rewatch_reminder(uuid)', 'mark_notifications_read(uuid[])', 'list_notifications()']), 'person';
INSERT INTO operation (signature, kind, call, archived)
SELECT signature, 'read', call, CASE answer WHEN 'creator' THEN '{ok,room_unavailable}' WHEN 'ended' THEN '{invitation_unavailable,invitation_unavailable}' ELSE '{ok,ok}' END::text[]
FROM (VALUES ('current_actor_id()', '()', ''), ('my_active_room_ids()', '()', ''), ('list_room_members(uuid)', '({room})', ''), ('get_cycle_progress(uuid)', '({cycle})', ''), ('get_cycle_resume(uuid)', '({cycle})', ''),
  ('list_invitations(uuid)', '({room})', 'creator'), ('preview_invitation(text)', '({token})', 'ended'), ('my_join_requests()', '()', ''), ('list_join_requests(uuid)', '({room})', 'creator'),
  ('get_archive_request(uuid)', '({room})', ''), ('get_confirmation(uuid, text)', '({room}, ''f1'')', ''), ('get_last_attendees(uuid)', '({room})', ''), ('list_room_sessions(uuid, uuid)', '({room}, NULL)', ''),
  ('list_session_corrections(uuid)', '({session})', ''), ('list_deleted_sessions(uuid)', '({room})', ''), ('list_library(uuid)', '(NULL)', ''), ('list_rewatch_reminders(uuid)', '(NULL)', ''), ('list_viewings(uuid)', '({f1})', ''), ('list_resumes()', '()', ''), ('list_catch_ups()', '()', ''),
  ('list_playlist(uuid)', '({room})', ''), ('list_playlist_groups(uuid)', '({room})', ''), ('get_current_title(uuid)', '({room})', ''), ('get_playlist_freeze(uuid)', '({room})', '')) r(signature, call, answer);

-- The functions really open, with their arguments, that the list does not have; and the reverse.
CREATE FUNCTION pg_temp.unlisted() RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg(COALESCE(f.signature, 'gone: ' || o.signature), ', ' ORDER BY COALESCE(f.signature, o.signature)), 'none')
  FROM (SELECT p.proname || '(' || oidvectortypes(p.proargtypes) || ')' AS signature FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace AND has_function_privilege('authenticated', p.oid, 'EXECUTE')) f
  FULL JOIN operation o ON o.signature = f.signature
  WHERE f.signature IS NULL OR o.signature IS NULL
$$;
SELECT is(pg_temp.unlisted(), 'none', 'the list has every function that is open, and no other. A new one goes in the list, with its call if it writes in a room');
CREATE FUNCTION pg_temp.with_another() RETURNS text LANGUAGE plpgsql AS $$
BEGIN
  CREATE FUNCTION public.leave_room(p_room_id uuid) RETURNS void LANGUAGE sql AS 'SELECT';
  GRANT EXECUTE ON FUNCTION public.leave_room(uuid) TO authenticated;
  RAISE EXCEPTION USING ERRCODE = 'P0999', MESSAGE = pg_temp.unlisted();
EXCEPTION WHEN SQLSTATE 'P0999' THEN RETURN SQLERRM;
END;
$$;
SELECT is(pg_temp.with_another(), 'leave_room(uuid)', 'a second version of a function is seen');

SELECT pg_temp.open_room('04', 'a2 a3'), pg_temp.furnish('04') \g /dev/null
-- The value of each {name}, for one person.
CREATE FUNCTION pg_temp.value_of(p_name text, p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE
    WHEN p_name = 'room' THEN pg_temp.room('04')
    WHEN p_name = 'me' THEN pg_temp.seat('04', p_who)
    WHEN p_name = 'phil' THEN pg_temp.seat('04', 'a3')
    WHEN p_name = 'token' THEN current_setting('test.token_04')
    WHEN p_name = 'link' THEN (SELECT id::text FROM public.invitations WHERE room_id = pg_temp.room('04')::uuid)
    WHEN p_name = 'omar' THEN (SELECT id::text FROM public.join_requests WHERE room_id = pg_temp.room('04')::uuid)
    WHEN p_name = 'request' THEN (SELECT id::text FROM public.archive_requests WHERE room_id = pg_temp.room('04')::uuid)
    WHEN p_name = 'session' THEN (SELECT id::text FROM public.watch_sessions WHERE room_id = pg_temp.room('04')::uuid AND deleted_at IS NULL)
    WHEN p_name = 'cycle' THEN (SELECT id::text FROM public.collective_cycles WHERE room_id = pg_temp.room('04')::uuid AND work_id::text LIKE '%f1')
    WHEN p_name = 'viewing' THEN (SELECT id::text FROM public.viewings WHERE membership_id = pg_temp.seat('04', p_who)::uuid AND work_id::text LIKE '%f1')
    WHEN p_name LIKE 'entry_' THEN (SELECT id::text FROM public.playlist_entries WHERE room_id = pg_temp.room('04')::uuid AND work_id::text LIKE '%f' || right(p_name, 1))
    WHEN p_name LIKE 'film_' THEN '20000000-0000-4000-8000-0000000000f' || right(p_name, 1)
    WHEN p_name LIKE 'f_' THEN '10000000-0000-4000-8000-0000000000' || p_name
  END
$$;
-- The answer of one call, with `!` when it wrote something. Always undone.
CREATE FUNCTION pg_temp.try(p_signature text, p_who text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v_call text; v_name text; v_before text := pg_temp.everything(); v_answer text;
BEGIN
  SELECT 'SELECT * FROM public.' || split_part(signature, '(', 1) || call INTO v_call FROM operation WHERE signature = p_signature;
  FOR v_name IN SELECT m[1] FROM regexp_matches(v_call, '\{(\w+)\}', 'g') m LOOP
    v_call := replace(v_call, '{' || v_name || '}', COALESCE(quote_literal(pg_temp.value_of(v_name, p_who)), 'MISSING_' || v_name));
  END LOOP;
  v_answer := pg_temp.short(pg_temp.run_as(('00000000-0000-4000-8000-0000000000' || p_who)::uuid, v_call));
  RAISE EXCEPTION USING ERRCODE = 'P0999', MESSAGE = v_answer || CASE WHEN pg_temp.everything() <> v_before THEN '!' ELSE '' END;
EXCEPTION WHEN SQLSTATE 'P0999' THEN RETURN SQLERRM;
END;
$$;
CREATE FUNCTION pg_temp.different(p_archived boolean) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg(signature || ' ' || who || ': ' || got || ', expected ' || want, E'\n' ORDER BY signature, who), 'none')
  FROM (SELECT o.signature, p.who, pg_temp.try(o.signature, p.who) AS got, (CASE WHEN p_archived THEN o.archived ELSE o.open_ END)[p.n] AS want
    FROM operation o, (VALUES ('a1', 1), ('a2', 2)) p(who, n) WHERE o.kind <> 'person' AND (p_archived OR o.open_ IS NOT NULL)) t
  WHERE got IS DISTINCT FROM want
$$;
SELECT is((SELECT count(*) FROM operation WHERE kind <> 'person' AND (call IS NULL OR archived IS NULL)), 0::bigint, 'every write and every read is called');
SELECT is(pg_temp.different(false), 'none', 'in a room in use, the same calls get past the check of the archive: most write, closing and archiving alone need nobody else');
SELECT pg_temp.try('request_to_join(text)', 'a7') AS zoe_asks \gset
SELECT pg_temp.archive('04', 'a2') AS archived_04 \gset
SELECT pg_temp.everything() AS rows \gset
SELECT is(:'archived_04'::text, 'ok', 'the same room is archived');
SELECT is(pg_temp.different(true), 'none', 'the same calls in the archive: every write is refused, but for leaving, and no read writes');
SELECT is(ARRAY[:'zoe_asks', pg_temp.try('request_to_join(text)', 'a7')], ARRAY['ok!', 'invitation_unavailable'], 'nor does anyone ask to come in');
SELECT is(pg_temp.everything(), :'rows', 'and the archive is as it was');

-- Without a function: every table, by both.
SELECT is(
  (SELECT string_agg(c.relname, ', ') FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p', 'v')
    AND (has_table_privilege('authenticated', c.oid, 'DELETE, TRUNCATE') OR has_any_column_privilege('authenticated', c.oid, 'INSERT, UPDATE'))),
  NULL::text, 'no table can be written directly'
);
SELECT is(
  (SELECT string_agg(DISTINCT c.relname || ' ' || who, ', ') FROM pg_class c, unnest(ARRAY['a1', 'a2']) who,
    LATERAL (SELECT attname FROM pg_attribute WHERE attrelid = c.oid AND attnum > 0 AND NOT attisdropped ORDER BY attnum LIMIT 1) a,
    unnest(ARRAY[format('INSERT INTO public.%I DEFAULT VALUES', c.relname), format('UPDATE public.%1$I SET %2$I = %2$I', c.relname, a.attname), format('DELETE FROM public.%I', c.relname)]) q
    WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p') AND pg_temp.as_(who, replace(q, '%', '%%')) ->> 'code' IS DISTINCT FROM '42501'),
  NULL::text, 'adding, changing and erasing are refused on each of them'
);

SELECT * FROM finish();
ROLLBACK;
