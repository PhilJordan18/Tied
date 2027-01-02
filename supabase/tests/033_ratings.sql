-- #55: a person's rating of their own viewings, as the app calls it.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(25);

-- Lina created room A; Noah, Phil and Max are members. Zoe is in no room.
INSERT INTO auth.users (id, email, raw_user_meta_data)
SELECT ('00000000-0000-4000-8000-0000000000' || who)::uuid, who || '-rating@example.test', jsonb_build_object('display_name', name)
FROM (VALUES ('e1', 'Lina'), ('e2', 'Noah'), ('e3', 'Phil'), ('e4', 'Zoe'), ('e5', 'Max')) p(who, name);

CREATE FUNCTION pg_temp.run_as(p_person uuid, p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_rows jsonb;
  v_code text; v_message text; v_detail text; v_hint text;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN p_person IS NULL THEN '' ELSE
    jsonb_build_object('sub', p_person, 'role', 'authenticated', 'is_anonymous', p_person = '00000000-0000-4000-8000-000000000000')::text END, true);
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



INSERT INTO public.rooms (id, name, creator_id) VALUES ('40000000-0000-4000-8000-0000000000a0', 'Room A', '00000000-0000-4000-8000-0000000000e1');
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at)
SELECT ('50000000-0000-4000-8000-00000000a0' || who)::uuid, '40000000-0000-4000-8000-0000000000a0', ('00000000-0000-4000-8000-0000000000' || who)::uuid, role, name, '2026-01-01T18:00:00Z'
FROM (VALUES ('e1', 'creator', 'Lina'), ('e2', 'member', 'Noah'), ('e3', 'member', 'Phil'), ('e5', 'member', 'Max')) m(who, role, name);
-- f1: a series of three episodes. f2: a film.
INSERT INTO public.works (id, kind, title, airing) VALUES ('10000000-0000-4000-8000-0000000000f1', 'series', 'f1', false), ('10000000-0000-4000-8000-0000000000f2', 'film', 'f2', NULL);
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
SELECT ('20000000-0000-4000-8000-00000000f10' || n)::uuid, '10000000-0000-4000-8000-0000000000f1', 'regular', 1, n, n FROM generate_series(1, 3) n;
INSERT INTO public.episodes (id, work_id, kind, ordinal) VALUES ('20000000-0000-4000-8000-00000000f201', '10000000-0000-4000-8000-0000000000f2', 'film', 1);

CREATE FUNCTION pg_temp.eps(p_work text, p_episodes text) RETURNS text LANGUAGE sql AS $$
  SELECT ARRAY(SELECT '20000000-0000-4000-8000-00000000' || p_work || lpad(e, 2, '0') FROM unnest(string_to_array(p_episodes, ' ')) e)::text
$$;
CREATE FUNCTION pg_temp.nums(p_ids jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg(ltrim(right(e, 2), '0'), ' ' ORDER BY n), '-') FROM jsonb_array_elements_text(p_ids) WITH ORDINALITY x(e, n)
$$;
CREATE FUNCTION pg_temp.latest(p_who text, p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT id::text FROM public.viewings WHERE kind = 'solo' AND catch_up_target_viewing_id IS NULL AND right(member_id::text, 2) = p_who AND right(work_id::text, 2) = p_work ORDER BY created_at DESC LIMIT 1
$$;
CREATE FUNCTION pg_temp.cycle(p_room text, p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT id::text FROM public.collective_cycles WHERE right(room_id::text, 2) = p_room AND right(work_id::text, 2) = p_work AND closed_at IS NULL
$$;
CREATE FUNCTION pg_temp.evening(p_room text, p_work text, p_episodes text, p_people text, p_by text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(r ->> 'message', r -> 0 ->> 'session_id')
  FROM pg_temp.as_(COALESCE(p_by, left(p_people, 2)), 'SELECT * FROM public.confirm_watch_session(%L, %L, %L, %L, %L, %L, %L)', '40000000-0000-4000-8000-0000000000' || p_room, '10000000-0000-4000-8000-0000000000' || p_work,
    pg_temp.cycle(p_room, p_work), gen_random_uuid()::text, pg_temp.eps(p_work, p_episodes),
    ARRAY(SELECT id FROM public.memberships WHERE right(room_id::text, 2) = p_room AND ended_at IS NULL AND right(member_id::text, 2) = ANY (string_to_array(p_people, ' ')))::text,
    COALESCE(public.get_cycle_resume_ordinal(pg_temp.cycle(p_room, p_work)::uuid), CASE WHEN pg_temp.cycle(p_room, p_work) IS NULL THEN 1 ELSE 0 END)::text) r
$$;
CREATE FUNCTION pg_temp.written() RETURNS text LANGUAGE plpgsql AS $$
DECLARE v_table text; v_rows text; v_all text := '';
BEGIN
  FOR v_table IN SELECT c.relname FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'r' ORDER BY 1 LOOP
    EXECUTE format('SELECT md5(string_agg(t::text, chr(10) ORDER BY t::text)) FROM public.%I t', v_table) INTO v_rows;
    v_all := v_all || v_table || ' ' || COALESCE(v_rows, 'empty') || E'\n';
  END LOOP;
  RETURN v_all;
END;
$$;
CREATE FUNCTION pg_temp.open_tables() RETURNS SETOF text LANGUAGE sql AS $$
  SELECT format('SELECT * FROM (SELECT %s FROM public.%I) t ORDER BY t::text', string_agg(quote_ident(a.attname), ', ' ORDER BY a.attnum), c.relname)
  FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
  WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'r' AND has_column_privilege('authenticated', c.oid, a.attnum, 'SELECT')
  GROUP BY c.relname
$$;
CREATE FUNCTION pg_temp.reads() RETURNS SETOF text LANGUAGE sql AS $$
  SELECT format('SELECT * FROM public.%I(%s)', p.proname, COALESCE((
    SELECT string_agg(COALESCE(CASE a.name
      WHEN 'p_room_id' THEN quote_literal('40000000-0000-4000-8000-0000000000a0')
      WHEN 'p_cycle_id' THEN quote_literal(pg_temp.cycle('a0', 'f1'))
      WHEN 'p_session_id' THEN quote_literal((SELECT id FROM public.watch_sessions WHERE cycle_id = pg_temp.cycle('a0', 'f1')::uuid AND deleted_at IS NULL ORDER BY confirmed_at LIMIT 1))
      WHEN 'p_work_id' THEN quote_literal('10000000-0000-4000-8000-0000000000f1')
      WHEN 'p_before_session_id' THEN 'NULL' WHEN 'p_token' THEN quote_literal(current_setting('test.token'))
      WHEN 'p_key' THEN quote_literal((SELECT confirmation_key FROM public.watch_sessions WHERE cycle_id = pg_temp.cycle('a0', 'f1')::uuid ORDER BY confirmed_at LIMIT 1))
      WHEN 'p_expected_revision' THEN '1' WHEN 'p_episode_ids' THEN quote_literal(pg_temp.eps('f1', '1'))
      WHEN 'p_attendee_membership_ids' THEN quote_literal('{50000000-0000-4000-8000-00000000a0e1}')
    END, 'UNKNOWN_' || a.name), ', ' ORDER BY a.n)
    FROM unnest(p.proargnames[1:p.pronargs]) WITH ORDINALITY a(name, n)), ''))
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND has_function_privilege('authenticated', p.oid, 'EXECUTE')
    AND p.proname <> ALL ('{set_my_display_name,create_room,create_invitation,revoke_invitation,request_to_join,answer_join_request,remove_member,leave_room,hand_over_room,close_room,request_archive,answer_archive_request,cancel_archive_request,archive_room,mark_notifications_read,start_room_rewatch,confirm_watch_session,correct_watch_session,delete_watch_session,record_solo_viewing,rate_viewing,set_library_status,remove_from_library,add_rewatch_reminder,remove_rewatch_reminder,propose_title,withdraw_title,start_title,stop_title,move_title,reorder_playlist,freeze_playlist,unfreeze_playlist}')
  UNION ALL SELECT pg_temp.open_tables()
$$;
CREATE FUNCTION pg_temp.seen(p_who text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_object_agg(q, pg_temp.as_(p_who, replace(q, '%', '%%'))) FROM pg_temp.reads() q
$$;
-- Rates a viewing: `ok`, or the refusal.
CREATE FUNCTION pg_temp.rate(p_who text, p_viewing text, p_rating text) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(r ->> 'message', 'ok') FROM pg_temp.as_(p_who, 'SELECT public.rate_viewing(%L, %L)', p_viewing, p_rating) r
$$;
-- A person's viewings of a title, oldest first: alone or the room, episodes, rating, `shut` when it can no longer be rated.
CREATE FUNCTION pg_temp.rated(p_who text, p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg(concat_ws(' ', CASE v ->> 'kind' WHEN 'solo' THEN 'alone' ELSE COALESCE('#' || (v ->> 'cycle_number'), '') END, '[' || pg_temp.nums(v -> 'episode_ids') || ']', COALESCE(v ->> 'rating', '-'),
    CASE WHEN NOT (v ->> 'can_rate')::boolean THEN 'shut' END), ' | ' ORDER BY (v ->> 'viewing_number')::int), 'none')
  FROM jsonb_array_elements(pg_temp.as_(p_who, 'SELECT * FROM public.list_viewings(%L)', '10000000-0000-4000-8000-0000000000' || p_work)) v
$$;
-- The viewing of an admission, or of a person in the room, in one of its cycles.
CREATE FUNCTION pg_temp.place(p_who text, p_cycle int) RETURNS text LANGUAGE sql AS $$
  SELECT v.id::text FROM public.viewings v JOIN public.collective_cycles c ON c.id = v.cycle_id JOIN public.memberships m ON m.id = v.membership_id
  WHERE right(v.member_id::text, 2) = p_who AND c.cycle_number = p_cycle ORDER BY m.started_at DESC LIMIT 1
$$;
CREATE FUNCTION pg_temp.alone(p_who text, p_work text, p_episodes text, p_after text DEFAULT NULL, p_cycle text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(r ->> 'message', r -> 0 ->> 'viewing_id') FROM pg_temp.as_(p_who, 'SELECT * FROM public.record_solo_viewing(%L, %L, %L, %L, %L)',
    '10000000-0000-4000-8000-0000000000' || p_work, pg_temp.eps(p_work, p_episodes), gen_random_uuid()::text, p_cycle, p_after) r
$$;

-- ---------------------------------------------------------------------------
-- 1. Alone: the scale, a change, a removal, another context
-- ---------------------------------------------------------------------------

SELECT pg_temp.alone('e3', 'f1', '1') AS first \gset
SELECT is(pg_temp.rated('e3', 'f1'), 'alone [1] -', 'not rated, from the first episode it can be');
SELECT is(
  ARRAY[pg_temp.rate('e3', :'first', '0'), pg_temp.rate('e3', :'first', '11'), pg_temp.rate('e3', :'first', '-1'), pg_temp.rated('e3', 'f1')],
  ARRAY['rating_invalid', 'rating_invalid', 'rating_invalid', 'alone [1] -'], 'the scale goes from 1 to 10'
);
SELECT is(
  ARRAY[pg_temp.rate('e3', :'first', '1'), pg_temp.rated('e3', 'f1'), pg_temp.rate('e3', :'first', '10'), pg_temp.rate('e3', :'first', '10'), pg_temp.rated('e3', 'f1')],
  ARRAY['ok', 'alone [1] 1', 'ok', 'ok', 'alone [1] 10'], 'given, changed, sent twice'
);
SELECT is(
  ARRAY[pg_temp.rate('e3', :'first', NULL), pg_temp.rated('e3', 'f1'), pg_temp.rate('e3', :'first', NULL), pg_temp.rate('e3', :'first', '9')],
  ARRAY['ok', 'alone [1] -', 'ok', 'ok'], 'taken off, twice, and given again'
);
SELECT pg_temp.alone('e3', 'f1', '1', :'first') AS second \gset
SELECT is(
  ARRAY[pg_temp.rated('e3', 'f1'), pg_temp.rate('e3', :'second', '4'), pg_temp.rated('e3', 'f1'), pg_temp.rate('e3', :'first', '8'), pg_temp.rated('e3', 'f1')],
  ARRAY['alone [1] 9 | alone [1] -', 'ok', 'alone [1] 9 | alone [1] 4', 'ok', 'alone [1] 8 | alone [1] 4'],
  'watched again: a rating of its own, and each one changes without the other'
);

-- ---------------------------------------------------------------------------
-- 2. In a room
-- ---------------------------------------------------------------------------

SELECT pg_temp.evening('a0', 'f1', '1', 'e1 e2 e3') AS s1, pg_temp.evening('a0', 'f1', '2', 'e1 e3') AS s2 \gset
SELECT is(
  ARRAY[pg_temp.rate('e3', pg_temp.place('e3', 1), '7'), pg_temp.rated('e3', 'f1'), pg_temp.rate('e2', pg_temp.place('e2', 1), '3'), pg_temp.rated('e2', 'f1'), pg_temp.rated('e1', 'f1'), pg_temp.rated('e5', 'f1')],
  ARRAY['ok', 'alone [1] 8 | alone [1] 4 | #1 [1 2] 7', 'ok', '#1 [1] 3', '#1 [1 2] -', 'none'], 'unfinished, or with a gap, it can be rated; Max was never there'
);
SELECT pg_temp.alone('e2', 'f1', '2', NULL, pg_temp.cycle('a0', 'f1')) AS caught \gset
SELECT is(
  ARRAY[pg_temp.rate('e2', :'caught', '5'), pg_temp.rated('e2', 'f1')], ARRAY['viewing_unavailable', '#1 [1 2] 3'], 'a catch-up has no rating: it is part of the viewing of the room'
);
SELECT pg_temp.alone('e5', 'f1', '1', NULL, pg_temp.cycle('a0', 'f1')) AS only_caught \gset
SELECT is(ARRAY[pg_temp.rate('e5', pg_temp.place('e5', 1), '6'), pg_temp.rated('e5', 'f1')], ARRAY['ok', '#1 [1] 6'], 'Max was never there and only caught up: his viewing of the room can be rated');
SELECT throws_ok(format('UPDATE public.viewings SET rating = 5 WHERE id = %L', :'caught'), '23514', NULL, 'nor could the table hold one');

-- ---------------------------------------------------------------------------
-- 3. Nobody else
-- ---------------------------------------------------------------------------

SELECT pg_temp.written() AS before \gset
SELECT is(
  ARRAY(SELECT pg_temp.as_(who, 'SELECT public.rate_viewing(%L, 2)', viewing) FROM (VALUES
    (1, 'e1', pg_temp.place('e3', 1)), (2, 'e2', pg_temp.place('e3', 1)), (3, 'e4', pg_temp.place('e3', 1)), (4, 'e1', :'first'), (5, 'e1', gen_random_uuid()::text), (6, 'e1', NULL), (7, 'e2', :'caught')) t(n, who, viewing) ORDER BY n),
  array_fill('{"code": "22023", "message": "viewing_unavailable", "detail": "", "hint": ""}'::jsonb, ARRAY[7]),
  'the person who runs the room, a member, someone outside, an unknown viewing, none, a catch-up: one answer, word for word'
);
SELECT is(
  ARRAY[pg_temp.as_('e3', 'UPDATE public.viewings SET rating = 2') ->> 'code', pg_temp.as_('e3', 'SELECT rating FROM public.viewings') ->> 'code', pg_temp.as_('e1', 'SELECT rating FROM public.viewings') ->> 'code',
    pg_temp.run_as(NULL, 'SELECT public.rate_viewing(NULL, 2)') ->> 'message', pg_temp.run_as(NULL, 'SELECT * FROM public.list_viewings(NULL)') ->> 'message'],
  ARRAY['42501', '42501', '42501', 'permission denied for function rate_viewing', 'permission denied for function list_viewings'], 'the column is neither read nor written directly, by its owner either'
);
SELECT is(pg_temp.written(), :'before', 'nothing was written');

-- Everything the app can read, by each person, before and after Phil changes his rating in the room.
SELECT pg_temp.as_('e1', 'SELECT * FROM public.create_invitation(%L)', '40000000-0000-4000-8000-0000000000a0') AS link, pg_temp.as_('e5', 'SELECT * FROM public.leave_room(%L, %L)', '40000000-0000-4000-8000-0000000000a0', '50000000-0000-4000-8000-00000000a0e5') AS gone,
  pg_temp.as_('e3', 'SELECT public.set_library_status(%L, %L)', '10000000-0000-4000-8000-0000000000f1', 'watching') AS listed,
  pg_temp.as_('e1', 'SELECT * FROM public.propose_title(%L, %L)', '40000000-0000-4000-8000-0000000000a0', '10000000-0000-4000-8000-0000000000f1') -> 0 ->> 'entry_id' AS entry \gset
SELECT set_config('test.token', :'link'::jsonb -> 0 ->> 'token', true) AS token, pg_temp.as_('e1', 'SELECT * FROM public.start_title(%L, %L)', '40000000-0000-4000-8000-0000000000a0', :'entry') AS started \gset
SELECT pg_temp.seen('e1') AS lina, pg_temp.seen('e2') AS noah, pg_temp.seen('e3') AS phil, pg_temp.seen('e4') AS zoe, pg_temp.seen('e5') AS max, pg_temp.written() AS before \gset
SELECT is(
  ARRAY[(SELECT string_agg(r.key || r.value::text, '; ') FROM jsonb_each(:'lina'::jsonb) r WHERE r.key ~ 'UNKNOWN_' OR r.value ? 'code'),
    (SELECT string_agg(f, ', ') FROM unnest('{get_cycle_progress,get_current_title,list_room_sessions,list_room_members,list_viewings,list_resumes,preview_session_correction,preview_session_deletion}'::text[]) f
      WHERE NOT EXISTS (SELECT 1 FROM jsonb_each(:'lina'::jsonb) r WHERE r.key LIKE '%public.' || f || '(%' AND r.value <> '[]'))],
  ARRAY[NULL, NULL]::text[], 'every read was called and accepted, and those of the room had something to give'
);
SELECT is(pg_temp.rate('e3', pg_temp.place('e3', 1), '2'), 'ok', 'Phil changes his rating');
CREATE FUNCTION pg_temp.changed(p_who text, p_before jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg(COALESCE(substring(o.key from 'public\.(\w+)'), n.key), ', '), 'none') FROM jsonb_each(p_before) o FULL JOIN jsonb_each(pg_temp.seen(p_who)) n ON n.key = o.key WHERE o.value IS DISTINCT FROM n.value
$$;
SELECT is(
  ARRAY[pg_temp.changed('e1', :'lina'), pg_temp.changed('e2', :'noah'), pg_temp.changed('e4', :'zoe'), pg_temp.changed('e5', :'max')],
  array_fill('none'::text, ARRAY[4]), 'the person who runs the room, a member, someone outside and someone who left read the same, word for word'
);
SELECT is(pg_temp.changed('e3', :'phil'), 'list_viewings', 'for himself, only his viewings say so: Home, his list, his progress and what he has to catch up are the same');
SELECT is(
  (SELECT string_agg(split_part(a, ' ', 1), ', ') FROM unnest(string_to_array(pg_temp.written(), E'\n')) a WHERE a <> ALL (string_to_array(:'before', E'\n'))),
  'viewings', 'and only his viewing was written: no notification'
);

-- ---------------------------------------------------------------------------
-- 4. Emptied, then filled again
-- ---------------------------------------------------------------------------

-- The second evening is deleted, and the first one corrected: Phil was not there.
SELECT pg_temp.as_('e1', 'SELECT * FROM public.delete_watch_session(%L, 1)', :'s2') AS x \gset
SELECT pg_temp.as_('e1', 'SELECT * FROM public.correct_watch_session(%L, %L, %L, 1, %L)', :'s1', pg_temp.eps('f1', '1'), '{50000000-0000-4000-8000-00000000a0e1,50000000-0000-4000-8000-00000000a0e2}', 'out') AS y \gset
SELECT is(
  ARRAY[pg_temp.rated('e3', 'f1'), pg_temp.rate('e3', pg_temp.place('e3', 1), '6'), pg_temp.rate('e3', pg_temp.place('e3', 1), NULL)],
  ARRAY['alone [1] 8 | alone [1] 4', 'viewing_unavailable', 'viewing_unavailable'], 'emptied: neither listed nor rated'
);
SELECT pg_temp.as_('e1', 'SELECT * FROM public.correct_watch_session(%L, %L, %L, 2, %L)', :'s1', pg_temp.eps('f1', '1'), '{50000000-0000-4000-8000-00000000a0e1,50000000-0000-4000-8000-00000000a0e2,50000000-0000-4000-8000-00000000a0e3}', 'in') AS x \gset
SELECT is(pg_temp.rated('e3', 'f1'), 'alone [1] 8 | alone [1] 4 | #1 [1] 2', 'put back by a correction: its rating is there');
SELECT pg_temp.as_('e1', 'SELECT * FROM public.delete_watch_session(%L, 3)', :'s1') AS x \gset
SELECT pg_temp.rated('e3', 'f1') AS emptied, pg_temp.evening('a0', 'f1', '1 2 3', 'e1 e2 e3') AS s3 \gset
SELECT is(ARRAY[:'emptied', pg_temp.rated('e3', 'f1')], ARRAY['alone [1] 8 | alone [1] 4', 'alone [1] 8 | alone [1] 4 | #1 [1 2 3] 2'], 'emptied by a deletion, and filled by another evening: the same');

-- ---------------------------------------------------------------------------
-- 5. A rewatch of the room, a departure, a return, an archive
-- ---------------------------------------------------------------------------

SELECT pg_temp.as_('e1', 'SELECT * FROM public.start_room_rewatch(%L, %L)', '40000000-0000-4000-8000-0000000000a0', pg_temp.cycle('a0', 'f1')) AS x \gset
SELECT pg_temp.evening('a0', 'f1', '1', 'e1 e2 e3') AS s4 \gset
SELECT is(
  ARRAY[pg_temp.rate('e3', pg_temp.place('e3', 2), '10'), pg_temp.rated('e3', 'f1'), pg_temp.rate('e3', pg_temp.place('e3', 1), '5'), pg_temp.rated('e3', 'f1')],
  ARRAY['ok', 'alone [1] 8 | alone [1] 4 | #1 [1 2 3] 2 | #2 [1] 10', 'ok', 'alone [1] 8 | alone [1] 4 | #1 [1 2 3] 5 | #2 [1] 10'], 'the room watches again: two ratings, and the earlier one can still change'
);
-- Noah leaves, Phil is removed and let in again.
SELECT pg_temp.rate('e2', pg_temp.place('e2', 2), '6') AS n, pg_temp.place('e3', 2) AS old, pg_temp.as_('e2', 'SELECT * FROM public.leave_room(%L, %L)', '40000000-0000-4000-8000-0000000000a0', '50000000-0000-4000-8000-00000000a0e2') AS x,
  pg_temp.as_('e1', 'SELECT * FROM public.remove_member(%L, %L)', '40000000-0000-4000-8000-0000000000a0', '50000000-0000-4000-8000-00000000a0e3') AS y \gset
SELECT is(
  ARRAY[pg_temp.rated('e2', 'f1'), pg_temp.rate('e2', pg_temp.place('e2', 2), '1'), pg_temp.rate('e2', pg_temp.place('e2', 2), NULL), pg_temp.rate('e3', :'old', '1'), pg_temp.rate('e3', :'first', '7'), pg_temp.rated('e3', 'f1')],
  ARRAY['#1 [1 2 3] 3 shut | #2 [1] 6 shut', 'room_unavailable', 'room_unavailable', 'room_unavailable', 'ok', 'alone [1] 7 | alone [1] 4 | #1 [1 2 3] 5 shut | #2 [1] 10 shut'],
  'gone by leaving or removed: they still read what they gave there, and change only what they watched alone'
);
INSERT INTO public.memberships (id, room_id, member_id, display_name_snapshot) VALUES ('50000000-0000-4000-8000-00000000a3e3', '40000000-0000-4000-8000-0000000000a0', '00000000-0000-4000-8000-0000000000e3', 'Phil');
SELECT pg_temp.evening('a0', 'f1', '2', 'e1 e3') AS s5 \gset
SELECT is(
  ARRAY[pg_temp.rate('e3', :'old', '1'), pg_temp.rate('e3', pg_temp.place('e3', 2), '3'), pg_temp.rated('e3', 'f1')],
  ARRAY['room_unavailable', 'ok', 'alone [1] 7 | alone [1] 4 | #1 [1 2 3] 5 shut | #2 [1] 10 shut | #2 [2] 3'], 'let in again: another viewing, another rating, and the earlier ones stay as they were'
);
SELECT pg_temp.as_('e3', 'SELECT * FROM public.leave_room(%L, %L)', '40000000-0000-4000-8000-0000000000a0', '50000000-0000-4000-8000-00000000a3e3') AS x, pg_temp.rate('e1', pg_temp.place('e1', 2), '8') AS y \gset
SELECT pg_temp.as_('e1', 'SELECT * FROM public.archive_room(%L, %L)', '40000000-0000-4000-8000-0000000000a0', '50000000-0000-4000-8000-00000000a0e1') AS x \gset
SELECT is(
  ARRAY[pg_temp.rate('e1', pg_temp.place('e1', 2), '1'), pg_temp.rate('e1', pg_temp.place('e1', 1), '1'), pg_temp.rated('e1', 'f1')],
  ARRAY['room_archived', 'room_archived', '#1 [1 2 3] - shut | #2 [1 2] 8 shut'], 'archived: read, and no longer changed'
);
UPDATE auth.users SET banned_until = 'infinity' WHERE id = '00000000-0000-4000-8000-0000000000e3';
SELECT is(pg_temp.rate('e3', :'first', '1'), 'not_authenticated', 'someone blocked rates nothing');

SELECT * FROM finish();
ROLLBACK;
