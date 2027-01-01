-- #44: the waiting titles frozen, so that the plan stops moving.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(28);

-- Lina created room A; Noah and Phil are members. Omar created room B. Zoe is in no room. Ann
-- signed in anonymously, and is a member of room A on purpose.
INSERT INTO auth.users (id, email, raw_user_meta_data)
VALUES
  ('00000000-0000-4000-8000-0000000000a1', 'z-lina@example.test', '{"display_name":"Lina"}'),
  ('00000000-0000-4000-8000-0000000000a2', 'z-noah@example.test', '{"display_name":"Noah"}'),
  ('00000000-0000-4000-8000-0000000000a3', 'z-phil@example.test', '{"display_name":"Phil"}'),
  ('00000000-0000-4000-8000-0000000000a4', 'z-zoe@example.test', '{"display_name":"Zoe"}'),
  ('00000000-0000-4000-8000-0000000000a5', 'z-omar@example.test', '{"display_name":"Omar"}'),
  ('00000000-0000-4000-8000-0000000000a6', NULL, '{"display_name":"Ann"}');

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
CREATE FUNCTION pg_temp.work(p_n integer) RETURNS text LANGUAGE sql AS $$
  SELECT '10000000-0000-4000-8000-0000000000a' || p_n
$$;
CREATE FUNCTION pg_temp.episode(p_n integer) RETURNS text LANGUAGE sql AS $$
  SELECT '20000000-0000-4000-8000-0000000000a' || p_n
$$;
CREATE FUNCTION pg_temp.room(p_creator text, p_name text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v_room text := pg_temp.as_(p_creator, 'SELECT * FROM public.create_room(%L, %L)', p_name, p_name) -> 0 ->> 'id';
BEGIN
  INSERT INTO public.memberships (room_id, member_id, display_name_snapshot)
  SELECT v_room::uuid, ('00000000-0000-4000-8000-0000000000' || w)::uuid, n FROM (VALUES ('a2', 'Noah'), ('a3', 'Phil'), ('a6', 'Ann')) v(w, n);
  RETURN v_room;
END;
$$;
-- The entry of a title that is not over; 0 is a null, x an unknown one.
CREATE FUNCTION pg_temp.entry(p_room text, p_n text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE p_n WHEN '0' THEN NULL WHEN 'x' THEN '99999999-0000-4000-8000-000000000000' ELSE (
    SELECT id::text FROM public.playlist_entries WHERE room_id = p_room::uuid AND right(work_id::text, 1) = p_n AND ended_at IS NULL) END
$$;
CREATE FUNCTION pg_temp.entries(p_room text, p_titles text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN p_titles IS NOT NULL THEN ARRAY(
    SELECT pg_temp.entry(p_room, c) FROM regexp_split_to_table(p_titles, '') WITH ORDINALITY s(c, n) WHERE c <> '' ORDER BY n)::text END
$$;
-- What is stored: the title in progress, then the waiting ones in order, a star on the frozen ones.
CREATE FUNCTION pg_temp.state(p_room text) RETURNS text LANGUAGE sql VOLATILE AS $$
  SELECT COALESCE(string_agg(CASE WHEN position IS NULL THEN '(' || right(work_id::text, 1) || ')' ELSE right(work_id::text, 1) || CASE WHEN frozen THEN '*' ELSE '' END END, ' ' ORDER BY position NULLS FIRST), 'empty')
  FROM public.playlist_entries WHERE room_id = p_room::uuid AND ended_at IS NULL
$$;
-- The refusal, or what is stored once the call is made.
CREATE FUNCTION pg_temp.then_(p_room text, p_answer jsonb) RETURNS text LANGUAGE sql VOLATILE AS $$
  SELECT CASE WHEN jsonb_typeof(p_answer) = 'object' THEN p_answer ->> 'message' ELSE pg_temp.state(p_room) END
$$;
CREATE FUNCTION pg_temp.propose(p_who text, p_room text, p_n integer) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.then_(p_room, pg_temp.as_(p_who, 'SELECT * FROM public.propose_title(%L, %L)', p_room, pg_temp.work(p_n)))
$$;
CREATE FUNCTION pg_temp.freeze(p_who text, p_room text, p_base text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.then_(p_room, pg_temp.as_(p_who, 'SELECT public.freeze_playlist(%L, %L)', p_room, pg_temp.entries(p_room, p_base)))
$$;
-- true or false, or the refusal.
CREATE FUNCTION pg_temp.unfreeze(p_who text, p_room text, p_freeze text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN r -> 0 ->> 'done' ELSE r ->> 'message' END
  FROM pg_temp.as_(p_who, 'SELECT public.unfreeze_playlist(%L, %L) AS done', p_room, p_freeze) r
$$;
CREATE FUNCTION pg_temp.move(p_who text, p_room text, p_n text, p_after text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.then_(p_room, pg_temp.as_(p_who, 'SELECT public.move_title(%L, %L, %L)', p_room, pg_temp.entry(p_room, p_n), pg_temp.entry(p_room, p_after)))
$$;
CREATE FUNCTION pg_temp.order_(p_who text, p_room text, p_base text, p_order text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.then_(p_room, pg_temp.as_(p_who, 'SELECT public.reorder_playlist(%L, %L, %L)', p_room, pg_temp.entries(p_room, p_base), pg_temp.entries(p_room, p_order)))
$$;
CREATE FUNCTION pg_temp.start(p_who text, p_room text, p_n text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.then_(p_room, pg_temp.as_(p_who, 'SELECT * FROM public.start_title(%L, %L)', p_room, pg_temp.entry(p_room, p_n)))
$$;
CREATE FUNCTION pg_temp.stop(p_who text, p_room text, p_n text, p_in_progress boolean) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.then_(p_room, pg_temp.as_(p_who, 'SELECT public.stop_title(%L, %L, %L)', p_room, pg_temp.entry(p_room, p_n), p_in_progress::text))
$$;
CREATE FUNCTION pg_temp.withdraw(p_who text, p_room text, p_n text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.then_(p_room, pg_temp.as_(p_who, 'SELECT public.withdraw_title(%L, %L)', p_room, pg_temp.entry(p_room, p_n)))
$$;
-- The raw answer of the read, then the same as one line.
CREATE FUNCTION pg_temp.raw(p_who text, p_room text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, 'SELECT * FROM public.get_playlist_freeze(%L)', p_room)
$$;
CREATE FUNCTION pg_temp.read(p_who text, p_room text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'object' THEN r ->> 'message' WHEN r = '[]' THEN 'nothing' ELSE concat_ws(' ',
    (SELECT string_agg(right(e.work_id::text, 1), '' ORDER BY n) FROM jsonb_array_elements_text(r -> 0 -> 'frozen_entry_ids') WITH ORDINALITY i(id, n) JOIN public.playlist_entries e ON e.id = i.id::uuid),
    'by ' || (r -> 0 ->> 'frozen_by_name'), 'ended by ' || (r -> 0 ->> 'unfrozen_by_name')) END
  FROM pg_temp.raw(p_who, p_room) r
$$;
CREATE FUNCTION pg_temp.freeze_id(p_room text) RETURNS text LANGUAGE sql VOLATILE AS $$
  SELECT id::text FROM public.playlist_freezes WHERE room_id = p_room::uuid
$$;

-- The room sees the only episode of a title.
CREATE FUNCTION pg_temp.watch(p_room text, p_n integer) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(r ->> 'message', 'seen') FROM pg_temp.as_('a1', 'SELECT 1 FROM public.confirm_watch_session(%L, %L, NULL, %L, ARRAY[%L]::uuid[], ARRAY(SELECT membership_id FROM public.list_room_members(%L) LIMIT 1), 1)',
    p_room, pg_temp.work(p_n), 's' || p_n, pg_temp.episode(p_n), p_room) r
$$;

-- 1 to 6 are films. 7 to 9 are series still airing, with one episode: once the room has seen it,
-- they are up to date as soon as they start.
INSERT INTO public.works (id, kind, title, airing)
SELECT pg_temp.work(n)::uuid, CASE WHEN n < 7 THEN 'film' ELSE 'series' END, 'Title ' || n, n >= 7 FROM generate_series(1, 9) n;
INSERT INTO public.episodes (id, work_id, kind, ordinal) SELECT pg_temp.episode(n)::uuid, pg_temp.work(n)::uuid, 'film', 1 FROM generate_series(1, 6) n;
INSERT INTO public.segments (work_id, season_number) SELECT pg_temp.work(n)::uuid, 1 FROM generate_series(7, 9) n;
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal) SELECT pg_temp.episode(n)::uuid, pg_temp.work(n)::uuid, 'regular', 1, 1, 1 FROM generate_series(7, 9) n;
SELECT pg_temp.room('a1', 'Room A') AS ra \gset
SELECT pg_temp.room('a5', 'Room B') AS rb \gset
DELETE FROM public.memberships WHERE room_id = :'rb' AND role <> 'creator';

-- ---------------------------------------------------------------------------
-- 1. Freezing
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.read('a2', :'ra'), pg_temp.freeze('a2', :'ra', ''), pg_temp.freeze('a2', :'ra', NULL)],
  ARRAY['nothing', 'invalid_playlist_order', 'invalid_playlist_order'], 'nothing waits, so there is nothing to freeze'
);
SELECT pg_temp.propose(CASE n WHEN 3 THEN 'a3' WHEN 4 THEN 'a1' ELSE 'a2' END, :'ra', n) AS proposed FROM generate_series(1, 5) n \g /dev/null
SELECT pg_temp.propose('a5', :'rb', 1) AS pb \gset
SELECT is(
  ARRAY[pg_temp.freeze('a2', :'ra', '21345'), pg_temp.freeze('a2', :'ra', '1234'), pg_temp.freeze('a2', :'ra', '1234x'), pg_temp.freeze('a2', :'ra', '12344'), pg_temp.freeze('a2', :'ra', '12300'), pg_temp.state(:'ra'), pg_temp.read('a2', :'ra')],
  ARRAY['playlist_changed', 'playlist_changed', 'playlist_changed', 'invalid_playlist_order', 'invalid_playlist_order', '1 2 3 4 5', 'nothing'],
  'another order, a title missing or unknown: the list changed. Twice the same one: not a list. Nothing is frozen'
);
SELECT jsonb_agg(to_jsonb(e) - 'frozen' ORDER BY e.id) AS before FROM public.playlist_entries e \gset
SELECT clock_timestamp() AS t0 \gset
SELECT pg_temp.freeze('a2', :'ra', '12345') AS frozen \gset
SELECT is(
  ARRAY[:'frozen', pg_temp.read('a1', :'ra'), pg_temp.read('a2', :'ra'), pg_temp.read('a3', :'ra'), pg_temp.state(:'rb')],
  ARRAY['1* 2* 3* 4* 5*', '12345 by Noah', '12345 by Noah', '12345 by Noah', '1'],
  'a member freezes all that waits, everyone reads who did, and the other room is not touched'
);
SELECT ok(
  (pg_temp.raw('a3', :'ra') -> 0 ->> 'frozen_at')::timestamptz BETWEEN :'t0' AND clock_timestamp()
  AND (SELECT jsonb_agg(to_jsonb(e) - 'frozen' ORDER BY e.id) = :'before'::jsonb FROM public.playlist_entries e),
  'when is there too, and nothing else changed in the titles'
);
SELECT is(
  (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(pg_temp.raw('a3', :'ra') -> 0) k),
  ARRAY['freeze_id', 'frozen_at', 'frozen_by_name', 'frozen_entry_ids', 'unfrozen_at', 'unfrozen_by_name'], 'names and dates, never an identifier of a person'
);
SELECT pg_temp.raw('a3', :'ra') AS first_ \gset
SELECT is(
  ARRAY[pg_temp.freeze('a3', :'ra', '12345'), pg_temp.freeze('a3', :'ra', '54321'), pg_temp.freeze('a1', :'ra', NULL), (pg_temp.raw('a3', :'ra') = :'first_'::jsonb)::text],
  ARRAY['1* 2* 3* 4* 5*', '1* 2* 3* 4* 5*', '1* 2* 3* 4* 5*', 'true'],
  'frozen already: accepted, whatever the list sent, and the first name and date stay'
);

-- ---------------------------------------------------------------------------
-- 2. What a sequence stops, and what it does not
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.propose('a3', :'ra', 6), pg_temp.propose('a2', :'ra', 7), pg_temp.freeze('a3', :'ra', '1234567'), pg_temp.read('a3', :'ra')],
  ARRAY['1* 2* 3* 4* 5* 6', '1* 2* 3* 4* 5* 6 7', '1* 2* 3* 4* 5* 6 7', '12345 by Noah'],
  'proposals land after it, and a second freeze does not take them in'
);
SELECT is(
  (SELECT array_agg(DISTINCT pg_temp.move(w, :'ra', n, a)) FROM unnest(ARRAY['a1', 'a2', 'a3']) w,
    (VALUES ('1', '0'), ('1', '1'), ('1', '2'), ('3', '7'), ('5', '6'), ('5', '4'), ('6', '0'), ('6', '1'), ('7', '4')) v(n, a)),
  ARRAY['playlist_frozen'], 'a frozen title does not move, and nothing goes before the last one: for anyone, the creator too'
);
SELECT is(
  ARRAY[pg_temp.move('a1', :'ra', 'x', '0'), pg_temp.move('a1', :'ra', '1', 'x'), pg_temp.state(:'ra'), pg_temp.move('a1', :'ra', '7', '5'), pg_temp.move('a1', :'ra', '7', '6')],
  ARRAY['proposal_unavailable', 'playlist_changed', '1* 2* 3* 4* 5* 6 7', '1* 2* 3* 4* 5* 7 6', '1* 2* 3* 4* 5* 6 7'],
  'a title that left is said first; right after the sequence and further down stay open'
);
SELECT is(
  ARRAY[pg_temp.order_('a2', :'ra', '1234567', '2134567'), pg_temp.order_('a1', :'ra', '1234567', '1234657'), pg_temp.order_('a1', :'ra', '1234567', '6123457'), pg_temp.order_('a1', :'ra', '1234576', '2134576'),
    pg_temp.then_(:'ra', pg_temp.as_('a1', 'SELECT public.reorder_playlist(%L, %L, %L)', :'ra', pg_temp.entries(:'ra', '1234567'), '[0:6]=' || pg_temp.entries(:'ra', '6123457'))),
    pg_temp.order_('a1', :'ra', '1234567', '1234577'), pg_temp.order_('a3', :'ra', '1234567', '1234576'), pg_temp.order_('a3', :'ra', '1234567', '1234576'), pg_temp.order_('a3', :'ra', '1234576', '1234567')],
  ARRAY['playlist_frozen', 'playlist_frozen', 'playlist_frozen', 'playlist_changed', 'playlist_frozen',
    'invalid_playlist_order', '1* 2* 3* 4* 5* 7 6', '1* 2* 3* 4* 5* 7 6', '1* 2* 3* 4* 5* 6 7'],
  'a whole order keeps the sequence first, as it is, and arranges the rest; the other refusals come before'
);

-- ---------------------------------------------------------------------------
-- 3. Unfreezing
-- ---------------------------------------------------------------------------

SELECT pg_temp.freeze_id(:'ra') AS f1 \gset
SELECT pg_temp.freeze('a5', :'rb', '1') AS fb \gset
SELECT is(
  ARRAY[pg_temp.unfreeze('a1', :'ra', NULL), pg_temp.unfreeze('a1', :'ra', gen_random_uuid()::text), pg_temp.unfreeze('a1', :'ra', pg_temp.freeze_id(:'rb')), pg_temp.read('a1', :'ra'), pg_temp.state(:'rb')],
  ARRAY['playlist_changed', 'playlist_changed', 'playlist_changed', '12345 by Noah', '1*'],
  'no freeze named, an unknown one and the one of another room: one answer, and nothing changes'
);
SELECT pg_temp.unfreeze('a3', :'ra', :'f1') AS done \gset
SELECT pg_temp.raw('a1', :'ra') AS ended \gset
SELECT is(
  ARRAY[:'done', pg_temp.state(:'ra'), pg_temp.read('a1', :'ra'), pg_temp.unfreeze('a3', :'ra', :'f1'), pg_temp.unfreeze('a1', :'ra', :'f1'), (pg_temp.raw('a1', :'ra') = :'ended'::jsonb)::text],
  ARRAY['true', '1 2 3 4 5 6 7', 'by Noah ended by Phil', 'false', 'false', 'true'],
  'any member unfreezes, the others read who did; sent again, or by someone else after, the first name and date stay'
);
SELECT is(
  ARRAY[pg_temp.move('a1', :'ra', '7', '0'), pg_temp.order_('a1', :'ra', '7123456', '1234567'), pg_temp.freeze('a1', :'ra', '1234567'), pg_temp.unfreeze('a3', :'ra', :'f1'), pg_temp.read('a2', :'ra')],
  ARRAY['7 1 2 3 4 5 6', '1 2 3 4 5 6 7', '1* 2* 3* 4* 5* 6* 7*', 'playlist_changed', '1234567 by Lina'],
  'everything moves again; an unfreeze sent late does not undo a newer freeze, and the former name is gone'
);

-- ---------------------------------------------------------------------------
-- 4. Who takes a title out of it (#65)
-- ---------------------------------------------------------------------------

-- The room watches the series 7, proposed by Noah, without starting it: a waiting title that has begun.
SELECT pg_temp.watch(:'ra', 7) AS s7 \gset
-- "can_withdraw can_stop, what each call answers", without keeping the effect.
CREATE FUNCTION pg_temp.out_(p_who text, p_room text, p_n text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v_text text; v_answer text;
BEGIN
  SELECT concat_ws(' ', e ->> 'can_withdraw', e ->> 'can_stop') INTO v_text
  FROM jsonb_array_elements(pg_temp.as_(p_who, 'SELECT * FROM public.list_playlist(%L)', p_room)) e WHERE e ->> 'entry_id' = pg_temp.entry(p_room, p_n);
  BEGIN
    v_answer := pg_temp.withdraw(p_who, p_room, p_n);
    RAISE EXCEPTION USING ERRCODE = 'P0999';
  EXCEPTION WHEN SQLSTATE 'P0999' THEN NULL;
  END;
  v_text := v_text || ', ' || CASE WHEN v_answer ~ '^[a-z]' THEN v_answer ELSE 'out' END;
  BEGIN
    v_answer := pg_temp.stop(p_who, p_room, p_n, false);
    RAISE EXCEPTION USING ERRCODE = 'P0999';
  EXCEPTION WHEN SQLSTATE 'P0999' THEN NULL;
  END;
  RETURN v_text || ', ' || CASE WHEN v_answer ~ '^[a-z]' THEN v_answer ELSE 'out' END;
END;
$$;
SELECT is(
  ARRAY[pg_temp.out_('a1', :'ra', '2'), pg_temp.out_('a2', :'ra', '2'), pg_temp.out_('a3', :'ra', '2')],
  ARRAY['true false, out, title_not_started', 'true false, out, title_not_started', 'false false, proposal_not_yours, title_not_started'],
  'a frozen title that waits: its proposer and the creator take it out, nobody else'
);
SELECT is(
  ARRAY[pg_temp.out_('a1', :'ra', '7'), pg_temp.out_('a2', :'ra', '7'), pg_temp.out_('a3', :'ra', '7')],
  ARRAY['false true, title_already_started, out', 'false true, title_already_started, out', 'false false, proposal_not_yours, proposal_not_yours'],
  'one the room has begun: the same two people stop it, and can_stop says so'
);
SELECT pg_temp.unfreeze('a2', :'ra', pg_temp.freeze_id(:'ra')) AS done \gset
SELECT is(pg_temp.out_('a3', :'ra', '7'), 'false true, proposal_not_yours, out', 'not frozen, any member stops it, as before');
SELECT pg_temp.freeze('a1', :'ra', '1234567') AS frozen \gset
SELECT is(
  ARRAY[pg_temp.withdraw('a2', :'ra', '2'), pg_temp.stop('a1', :'ra', '7', false), pg_temp.start('a3', :'ra', '4'), pg_temp.read('a2', :'ra')],
  ARRAY['1* 3* 4* 5* 6* 7*', '1* 3* 4* 5* 6*', '(4) 1* 3* 5* 6*', '1356 by Lina'],
  'taken out, stopped, or started in the middle by anyone: the others keep their order'
);

-- ---------------------------------------------------------------------------
-- 5. What the server itself puts first, and the end of a sequence
-- ---------------------------------------------------------------------------

-- Title 8 is in progress, and up to date. It was frozen before it started, or not. Then it goes
-- back to the front, because title 1 starts or because it is stopped, while a sequence is there or
-- once it has ended. What is stored, and what is read.
CREATE FUNCTION pg_temp.back(p_was_frozen boolean, p_by text, p_ended boolean) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  v_room text := pg_temp.room('a1', concat('back ', p_was_frozen, p_by, p_ended));
BEGIN
  PERFORM pg_temp.watch(v_room, 8);
  PERFORM pg_temp.propose('a2', v_room, 8);
  IF NOT p_was_frozen THEN PERFORM pg_temp.start('a2', v_room, '8'); END IF;
  PERFORM pg_temp.propose('a2', v_room, 1);
  PERFORM pg_temp.propose('a2', v_room, 2);
  PERFORM pg_temp.freeze('a2', v_room, CASE WHEN p_was_frozen THEN '812' ELSE '12' END);
  IF p_was_frozen THEN PERFORM pg_temp.start('a2', v_room, '8'); END IF;
  PERFORM pg_temp.propose('a2', v_room, 3);
  IF pg_temp.state(v_room) <> '(8) 1* 2* 3' THEN RETURN 'setup: ' || pg_temp.state(v_room); END IF;
  IF p_ended THEN PERFORM pg_temp.withdraw('a2', v_room, '2'); END IF;
  IF p_ended AND p_by = 'stop' THEN PERFORM pg_temp.withdraw('a2', v_room, '1'); END IF;
  RETURN CASE p_by WHEN 'start' THEN pg_temp.start('a3', v_room, '1') ELSE pg_temp.stop('a3', v_room, '8', true) END || ', ' || pg_temp.read('a1', v_room);
END;
$$;
SELECT is(
  ARRAY(SELECT pg_temp.back(f, b, false) FROM unnest(ARRAY[true, false]) WITH ORDINALITY x(f, i), unnest(ARRAY['start', 'stop']) WITH ORDINALITY y(b, j) ORDER BY i, j),
  ARRAY['(1) 8* 2* 3, 82 by Noah', '8* 1* 2* 3, 812 by Noah', '(1) 8* 2* 3, 82 by Noah', '8* 1* 2* 3, 812 by Noah'],
  'a title sent back to the front joins the sequence, whether it was frozen before or not'
);
SELECT is(
  ARRAY(SELECT pg_temp.back(f, b, true) FROM unnest(ARRAY[true, false]) WITH ORDINALITY x(f, i), unnest(ARRAY['start', 'stop']) WITH ORDINALITY y(b, j) ORDER BY i, j),
  ARRAY['(1) 8 3, nothing', '8 3, nothing', '(1) 8 3, nothing', '8 3, nothing'],
  'once the sequence has ended, or when this start ends it, the title comes back free, and brings no name back'
);
SELECT pg_temp.room('a1', 'Room C') AS rc \gset
SELECT pg_temp.propose('a2', :'rc', n) AS p FROM generate_series(1, 2) n \g /dev/null
SELECT pg_temp.freeze('a3', :'rc', '12') AS f \gset
SELECT pg_temp.freeze_id(:'rc') AS fc \gset
SELECT is(
  ARRAY[pg_temp.withdraw('a2', :'rc', '2'), pg_temp.start('a2', :'rc', '1'), pg_temp.read('a2', :'rc'), pg_temp.unfreeze('a1', :'rc', :'fc'), pg_temp.read('a2', :'rc'), pg_temp.propose('a2', :'rc', 3), pg_temp.freeze('a1', :'rc', '3'), pg_temp.read('a2', :'rc')],
  ARRAY['1*', '(1)', 'nothing', 'false', 'nothing', '(1) 3', '(1) 3*', '3 by Lina'],
  'it ends with its last title: an unfreeze after that is accepted and nobody is named; a new one starts when somebody asks'
);

-- ---------------------------------------------------------------------------
-- 6. Always the top of the list, whatever happens
-- ---------------------------------------------------------------------------

-- Random calls by random members. After each one: the frozen titles are the first ones; those
-- that stay keep their order; one at most leaves; and only a title sent to the front joins.
CREATE FUNCTION pg_temp.walk(p_steps integer) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_room text := pg_temp.room('a1', 'walk');
  v_who text; v_op text; v_was text; v_now text; v_answer text; v_list text; v_rest text; v_old text; v_new text;
  v_done jsonb := '{}'; v_bad text[] := '{}';
BEGIN
  PERFORM setseed(0.44);
  PERFORM pg_temp.watch(v_room, 7), pg_temp.watch(v_room, 8), pg_temp.watch(v_room, 9);
  FOR i IN 1..p_steps LOOP
    v_was := pg_temp.state(v_room);
    v_who := (ARRAY['a1', 'a2', 'a3'])[1 + floor(random() * 3)];
    v_op := (ARRAY['move', 'order', 'propose', 'propose', 'withdraw', 'start', 'start', 'stop', 'freeze', 'unfreeze'])[1 + floor(random() * 10)];
    v_list := replace(replace(regexp_replace(v_was, '^(\(\d\)|empty) ?', ''), '*', ''), ' ', '');
    v_old := (SELECT COALESCE(string_agg(left(m[1], 1), '' ORDER BY n), '') FROM regexp_matches(v_was, '\d\*', 'g') WITH ORDINALITY r(m, n));
    v_rest := substr(v_list, length(v_old) + 1);
    v_answer := CASE v_op
      WHEN 'move' THEN pg_temp.move(v_who, v_room, substr(v_list, 1 + floor(random() * length(v_list))::integer, 1), substr('0' || v_list, 1 + floor(random() * (length(v_list) + 1))::integer, 1))
      WHEN 'order' THEN pg_temp.order_(v_who, v_room, v_list, CASE WHEN random() < 0.5
        THEN v_old || (SELECT COALESCE(string_agg(c, '' ORDER BY random()), '') FROM regexp_split_to_table(v_rest, '') c)
        ELSE (SELECT COALESCE(string_agg(c, '' ORDER BY random()), '') FROM regexp_split_to_table(v_list, '') c) END)
      WHEN 'propose' THEN pg_temp.propose(v_who, v_room, 1 + floor(random() * 9)::integer)
      WHEN 'withdraw' THEN pg_temp.withdraw(v_who, v_room, substr(v_list, 1 + floor(random() * length(v_list))::integer, 1))
      WHEN 'start' THEN pg_temp.start(v_who, v_room, substr(v_list, 1 + floor(random() * length(v_list))::integer, 1))
      WHEN 'stop' THEN pg_temp.stop(v_who, v_room, substring(v_was FROM '^\((\d)\)'), true)
      WHEN 'freeze' THEN pg_temp.freeze(v_who, v_room, v_list)
      ELSE pg_temp.unfreeze(v_who, v_room, pg_temp.freeze_id(v_room)) END;
    v_now := pg_temp.state(v_room);
    v_new := (SELECT COALESCE(string_agg(left(m[1], 1), '' ORDER BY n), '') FROM regexp_matches(v_now, '\d\*', 'g') WITH ORDINALITY r(m, n));
    IF v_now <> v_was THEN
      v_done := v_done || jsonb_build_object(v_op, COALESCE((v_done ->> v_op)::integer, 0) + 1);
    END IF;
    IF v_answer = 'playlist_frozen' THEN
      v_done := v_done || jsonb_build_object('refused', COALESCE((v_done ->> 'refused')::integer, 0) + 1);
    END IF;
    IF v_old <> '' AND v_op IN ('start', 'stop') AND translate(v_new, v_old, '') <> '' THEN
      v_done := v_done || jsonb_build_object('joined', COALESCE((v_done ->> 'joined')::integer, 0) + 1);
    END IF;
    IF v_now ~ '(^| )\d .*\*'
       OR v_op NOT IN ('freeze', 'unfreeze') AND (
         translate(v_old, translate(v_old, v_new, ''), '') <> translate(v_new, translate(v_new, v_old, ''), '')
         OR length(translate(v_old, v_new, '')) > 1
         OR translate(v_new, v_old, '') NOT IN ('', CASE WHEN v_old <> '' AND v_op IN ('start', 'stop') THEN left(v_new, 1) ELSE '' END))
       OR (pg_temp.raw('a1', v_room) -> 0 -> 'frozen_entry_ids') IS DISTINCT FROM (CASE
         WHEN v_new <> '' THEN to_jsonb(pg_temp.entries(v_room, v_new)::uuid[])
         WHEN pg_temp.raw('a1', v_room) <> '[]' THEN '[]' END) THEN
      v_bad := v_bad || format('%s: %s > %s', v_op, v_was, v_now);
    END IF;
  END LOOP;
  RETURN jsonb_build_object('bad', v_bad[1:5], 'done', v_done);
END;
$$;
SELECT pg_temp.walk(1500) AS walk \gset
SELECT is(:'walk'::jsonb -> 'bad', '[]'::jsonb, 'after each of 1,500 random calls, the sequence is the top of the list, in the same order');
SELECT is(
  (SELECT array_agg(k ORDER BY k) FROM jsonb_each_text(:'walk'::jsonb -> 'done') d(k, n) WHERE n::integer >= 5),
  ARRAY['freeze', 'joined', 'move', 'order', 'propose', 'refused', 'start', 'stop', 'unfreeze', 'withdraw'], 'each kind of call changed the list, and each rule was met, several times'
);

-- ---------------------------------------------------------------------------
-- 7. People, archive and rights
-- ---------------------------------------------------------------------------

-- Noah freezes and Phil unfreezes; then both change their name, and Noah is removed.
SELECT pg_temp.unfreeze('a1', :'ra', pg_temp.freeze_id(:'ra')) AS u \gset
SELECT pg_temp.freeze('a2', :'ra', '1356') AS f \gset
SELECT pg_temp.unfreeze('a3', :'ra', pg_temp.freeze_id(:'ra')) AS u \gset
SELECT pg_temp.as_(w, 'SELECT * FROM public.set_my_display_name(%L)', 'Other') AS n FROM unnest(ARRAY['a2', 'a3']) w \g /dev/null
SELECT pg_temp.as_('a1', 'SELECT * FROM public.remove_member(%L, %L)', :'ra', (SELECT id::text FROM public.memberships WHERE room_id = :'ra' AND member_id = '00000000-0000-4000-8000-0000000000a2')) AS removed \gset
SELECT is(
  ARRAY[pg_temp.read('a1', :'ra'), (SELECT string_agg(right(m.member_id::text, 2), ' ' ORDER BY m.member_id) FROM public.playlist_freezes f JOIN public.memberships m ON m.id IN (f.frozen_by_membership_id, f.unfrozen_by_membership_id) WHERE f.room_id = :'ra')],
  ARRAY['by Noah ended by Phil', 'a2 a3'], 'the names of that day stay, each with the admission it belongs to'
);
SELECT pg_temp.freeze('a3', :'ra', '1356') AS f \gset
SELECT pg_temp.freeze_id(:'ra') AS fa \gset
SELECT is(
  (SELECT array_agg(DISTINCT a) FROM unnest(ARRAY['a2', 'a4', 'a5']) w, unnest(ARRAY[:'ra', gen_random_uuid()::text, NULL]) r,
    unnest(ARRAY[pg_temp.raw(w, r), pg_temp.as_(w, 'SELECT public.freeze_playlist(%L, %L)', r, pg_temp.entries(:'ra', '1356')), pg_temp.as_(w, 'SELECT public.freeze_playlist(%L, NULL)', r), pg_temp.as_(w, 'SELECT public.unfreeze_playlist(%L, %L)', r, :'fa')]) a),
  ARRAY[pg_temp.err('42501', 'room_unavailable')],
  'someone removed, someone outside, the creator of another room and an unknown room: one answer, for the three'
);
SELECT is(
  ARRAY[pg_temp.read('a6', :'ra'), pg_temp.freeze('a6', :'ra', '1356'), pg_temp.unfreeze('a6', :'ra', :'fa')]
    || ARRAY(SELECT pg_temp.run_as(NULL, q) ->> 'code' FROM unnest(ARRAY['SELECT public.freeze_playlist(NULL, NULL)', 'SELECT public.unfreeze_playlist(NULL, NULL)', 'SELECT * FROM public.get_playlist_freeze(NULL)']) q),
  ARRAY['not_authenticated', 'not_authenticated', 'not_authenticated', '42501', '42501', '42501'], 'an anonymous sign-in and nobody are refused'
);
SELECT is(
  ARRAY(SELECT DISTINCT pg_temp.run_as(p, q) ->> 'message' FROM unnest(ARRAY[NULL, '00000000-0000-4000-8000-0000000000a1', '00000000-0000-4000-8000-0000000000a3']::uuid[]) p,
    unnest(ARRAY['SELECT id FROM public.playlist_freezes', 'DELETE FROM public.playlist_freezes', 'UPDATE public.playlist_freezes SET frozen_by_name = frozen_by_name', 'INSERT INTO public.playlist_freezes DEFAULT VALUES', 'SELECT frozen FROM public.playlist_entries', 'UPDATE public.playlist_entries SET frozen = false']) q ORDER BY 1),
  ARRAY['permission denied for table playlist_entries', 'permission denied for table playlist_freezes'], 'the table is closed, and the mark is read through the operation only'
);
SELECT pg_temp.raw('a3', :'ra') AS live \gset
UPDATE public.rooms SET archived_at = now() WHERE id = :'ra';
SELECT is(
  ARRAY[(pg_temp.raw('a3', :'ra') = :'live'::jsonb)::text, pg_temp.freeze('a1', :'ra', '1356'), pg_temp.freeze('a1', :'ra', NULL), pg_temp.unfreeze('a3', :'ra', :'fa'), pg_temp.unfreeze('a3', :'ra', NULL), pg_temp.read('a4', :'ra')],
  ARRAY['true', 'room_archived', 'room_archived', 'room_archived', 'room_archived', 'room_unavailable'],
  'an archived room reads the same, and freezes and unfreezes nothing'
);
SELECT throws_ok(format('UPDATE public.playlist_entries SET frozen = true WHERE id = %L', pg_temp.entry(:'rc', '1')), '23514', NULL, 'a title that does not wait cannot be frozen');

SELECT * FROM finish();
ROLLBACK;
