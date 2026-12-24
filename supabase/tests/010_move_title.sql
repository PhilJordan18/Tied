-- #39: any member moves a waiting title of the playlist.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(18);

-- Lina created room A; Noah and Phil are members. Omar created room B. Zoe is in no
-- room. Ann signed in anonymously, and is a member of room A on purpose.
INSERT INTO auth.users (id, email, raw_user_meta_data)
VALUES
  ('00000000-0000-4000-8000-0000000000a1', 'm-lina@example.test', '{"display_name":"Lina"}'),
  ('00000000-0000-4000-8000-0000000000a2', 'm-noah@example.test', '{"display_name":"Noah"}'),
  ('00000000-0000-4000-8000-0000000000a3', 'm-phil@example.test', '{"display_name":"Phil"}'),
  ('00000000-0000-4000-8000-0000000000a4', 'm-zoe@example.test', '{"display_name":"Zoe"}'),
  ('00000000-0000-4000-8000-0000000000a5', 'm-omar@example.test', '{"display_name":"Omar"}'),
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
CREATE FUNCTION pg_temp.episode(p_n integer, p_ordinal integer) RETURNS text LANGUAGE sql AS $$
  SELECT '20000000-0000-4000-8000-0000000009' || p_n || p_ordinal
$$;
CREATE FUNCTION pg_temp.entry(p_room text, p_n integer) RETURNS text LANGUAGE sql AS $$
  SELECT id::text FROM public.playlist_entries
  WHERE room_id = p_room::uuid AND work_id = pg_temp.work(p_n)::uuid AND ended_at IS NULL
$$;
CREATE FUNCTION pg_temp.propose(p_who text, p_room text, p_n integer) RETURNS jsonb LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN r -> 0 ELSE r END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.propose_title(%L, %L)', p_room, pg_temp.work(p_n)) r
$$;
CREATE FUNCTION pg_temp.withdraw(p_who text, p_room text, p_entry text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN r -> 0 -> 'done' ELSE r END
  FROM pg_temp.as_(p_who, 'SELECT public.withdraw_title(%L, %L) AS done', p_room, p_entry) r
$$;
CREATE FUNCTION pg_temp.start(p_who text, p_room text, p_entry text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN r -> 0 ELSE r END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.start_title(%L, %L)', p_room, p_entry) r
$$;
CREATE FUNCTION pg_temp.current(p_who text, p_room text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array'
    THEN COALESCE(concat_ws(' ', right(r -> 0 ->> 'work_id', 1), r -> 0 ->> 'state', r -> 0 ->> 'resume_ordinal'), '')
    ELSE r ->> 'message' END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.get_current_title(%L)', p_room) r
$$;
CREATE FUNCTION pg_temp.watch(p_room text, p_n integer, p_ordinal integer, p_resume integer) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(r ->> 'message', 'done') FROM pg_temp.as_((SELECT right(creator_id::text, 2) FROM public.rooms WHERE id = p_room::uuid),
    'SELECT 1 FROM public.confirm_watch_session(%L, %L, (SELECT c.id FROM public.collective_cycles c WHERE c.room_id = %L AND c.work_id = %L ORDER BY c.cycle_number DESC LIMIT 1), %L, ARRAY[%L]::uuid[], ARRAY(SELECT membership_id FROM public.list_room_members(%L) LIMIT 1), %L)',
    p_room, pg_temp.work(p_n), p_room, pg_temp.work(p_n), gen_random_uuid()::text, pg_temp.episode(p_n, p_ordinal), p_room, p_resume::text) r
$$;
-- move() answers "done", or the refusal. The title comes after p_after, or first.
CREATE FUNCTION pg_temp.move(p_who text, p_room text, p_entry text, p_after text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN '"done"' ELSE r END
  FROM pg_temp.as_(p_who, 'SELECT public.move_title(%L, %L, %L)', p_room, p_entry, p_after) r
$$;
-- The waiting titles, in the order one person sees.
CREATE FUNCTION pg_temp.list(p_who text, p_room text) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(right(e ->> 'work_id', 1), ' ' ORDER BY n)
  FROM jsonb_array_elements(pg_temp.as_(p_who, 'SELECT * FROM public.list_playlist(%L)', p_room)) WITH ORDINALITY t(e, n)
$$;
-- One move in room A by title numbers, then the order; 0 means first.
CREATE FUNCTION pg_temp.moved(p_who text, p_room text, p_n integer, p_after integer) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN r = '"done"' THEN pg_temp.list('a1', p_room) ELSE r ->> 'message' END
  FROM pg_temp.move(p_who, p_room, pg_temp.entry(p_room, p_n), pg_temp.entry(p_room, p_after)) r
$$;
-- Everything in the playlist of a room except the positions, as the creator sees it
-- and as it is stored.
CREATE FUNCTION pg_temp.content(p_room text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_array(
    (SELECT jsonb_agg(e ORDER BY e ->> 'entry_id') FROM jsonb_array_elements(pg_temp.as_('a1', 'SELECT * FROM public.list_playlist(%L)', p_room)) e),
    (SELECT jsonb_agg(to_jsonb(e) - 'position' ORDER BY e.id) FROM public.playlist_entries e WHERE e.room_id = p_room::uuid))
$$;

INSERT INTO public.works (id, kind, title) SELECT pg_temp.work(n)::uuid, 'film', 'Film ' || n FROM generate_series(1, 7) n;
INSERT INTO public.episodes (id, work_id, kind, ordinal)
SELECT pg_temp.episode(n, 1)::uuid, pg_temp.work(n)::uuid, 'film', 1 FROM generate_series(1, 7) n;
SELECT pg_temp.as_('a1', $q$ SELECT * FROM public.create_room('a', 'Room A') $q$) -> 0 ->> 'id' AS ra \gset
SELECT pg_temp.as_('a5', $q$ SELECT * FROM public.create_room('b', 'Room B') $q$) -> 0 ->> 'id' AS rb \gset
INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES
  (:'ra', '00000000-0000-4000-8000-0000000000a2', 'Noah'),
  (:'ra', '00000000-0000-4000-8000-0000000000a3', 'Phil'),
  (:'ra', '00000000-0000-4000-8000-0000000000a6', 'Ann');
SELECT count(pg_temp.propose(CASE WHEN n % 2 = 0 THEN 'a2' ELSE 'a3' END, :'ra', n)) AS proposed FROM generate_series(1, 5) n \gset
SELECT pg_temp.propose('a5', :'rb', 1) ->> 'entry_id' AS eb \gset
-- Title 2 was watched since it was proposed: it can be stopped, not taken out.
SELECT pg_temp.watch(:'ra', 2, 1, 1) AS w2 \gset
SELECT pg_temp.content(:'ra') AS before \gset

-- ---------------------------------------------------------------------------
-- 1. Moves
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.list('a1', :'ra'), pg_temp.moved('a2', :'ra', 3, 1), pg_temp.moved('a2', :'ra', 1, 3), pg_temp.moved('a3', :'ra', 5, 0), pg_temp.moved('a1', :'ra', 3, 4), pg_temp.moved('a2', :'ra', 3, 1), pg_temp.moved('a2', :'ra', 1, 0)],
  ARRAY['1 2 3 4 5', '1 3 2 4 5', '3 1 2 4 5', '5 3 1 2 4', '5 1 2 4 3', '5 1 3 2 4', '1 5 3 2 4'],
  'up, down, to the top, to the bottom, dropped in the middle, up to the first place: by any member, any title'
);
SELECT is(
  ARRAY[pg_temp.list('a2', :'ra'), pg_temp.list('a3', :'ra')],
  ARRAY['1 5 3 2 4', '1 5 3 2 4'],
  'everyone sees the same order'
);
SELECT is(
  ARRAY[pg_temp.moved('a2', :'ra', 1, 0), pg_temp.moved('a2', :'ra', 2, 3), pg_temp.moved('a2', :'ra', 4, 4)],
  array_fill('1 5 3 2 4'::text, ARRAY[3]),
  'the same move sent again, a title already there and a title after itself change nothing'
);
SELECT is(
  pg_temp.content(:'ra'),
  :'before'::jsonb,
  'a move changes the position only: author, name, date, state, can_withdraw and can_stop are the same'
);

-- ---------------------------------------------------------------------------
-- 2. Titles that are not waiting
-- ---------------------------------------------------------------------------

-- Title 5 is taken out, which leaves a gap; 1 is in progress; 2 is over.
SELECT pg_temp.entry(:'ra', 1) AS e1, pg_temp.entry(:'ra', 2) AS e2, pg_temp.entry(:'ra', 3) AS e3, pg_temp.entry(:'ra', 5) AS e5 \gset
SELECT pg_temp.withdraw('a3', :'ra', :'e5') AS out5 \gset
SELECT pg_temp.start('a1', :'ra', :'e1') AS s1 \gset
SELECT pg_temp.as_('a1', 'SELECT public.stop_title(%L, %L, false)', :'ra', :'e2') AS over2 \gset
SELECT is(
  ARRAY[pg_temp.list('a1', :'ra'), pg_temp.current('a1', :'ra')],
  ARRAY['3 4', '1 watching 1'],
  'two titles are left waiting, behind the one in progress'
);
SELECT is(
  (SELECT array_agg(DISTINCT pg_temp.move('a2', :'ra', x, a)) FROM unnest(ARRAY[:'e1', :'e2', :'e5', :'eb', gen_random_uuid()::text, NULL]) x, unnest(ARRAY[:'e3', :'e5', NULL]) a),
  ARRAY[pg_temp.err('22023', 'proposal_unavailable')],
  'in progress, over, taken out, of another room, unknown and none: one answer, also when the other title has left too'
);
SELECT is(
  (SELECT array_agg(DISTINCT pg_temp.move('a2', :'ra', :'e3', a)) FROM unnest(ARRAY[:'e1', :'e2', :'e5', :'eb', gen_random_uuid()::text]) a),
  ARRAY[pg_temp.err('23514', 'playlist_changed')],
  'after a title that is not waiting here, one of another room included: one answer'
);
SELECT is(
  pg_temp.as_('a2', 'SELECT public.move_title(%L, %L)', :'ra', :'e3') ->> 'code',
  '42883',
  'the place has to be sent: forgetting it does not move the title to the top'
);
SELECT is(
  ARRAY[pg_temp.list('a1', :'ra'), pg_temp.current('a1', :'ra'), pg_temp.list('a5', :'rb')],
  ARRAY['3 4', '1 watching 1', '1'],
  'after all this nothing moved, in either room'
);

CREATE FUNCTION pg_temp.fail() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'midway'; END $$;
GRANT EXECUTE ON FUNCTION pg_temp.fail() TO PUBLIC;
CREATE TRIGGER fail_trg AFTER UPDATE ON public.playlist_entries FOR EACH ROW WHEN (NEW.position = 2) EXECUTE FUNCTION pg_temp.fail();
SELECT is(
  ARRAY[pg_temp.moved('a2', :'ra', 4, 0), pg_temp.list('a1', :'ra')],
  ARRAY['midway', '3 4'],
  'a failure midway leaves the order as it was'
);
DROP TRIGGER fail_trg ON public.playlist_entries;

SELECT pg_temp.moved('a2', :'ra', 4, 0) AS closed \gset
SELECT is(
  ARRAY[:'closed', (SELECT string_agg(position::text, ' ' ORDER BY position) FROM public.playlist_entries WHERE room_id = :'ra'), pg_temp.current('a1', :'ra')],
  ARRAY['4 3', '1 2', '1 watching 1'],
  'a move closes the gaps, and the title in progress stays'
);
SELECT is(
  ARRAY[pg_temp.propose('a3', :'ra', 6) ->> 'position', pg_temp.propose('a3', :'ra', 7) ->> 'position', pg_temp.list('a1', :'ra'), pg_temp.moved('a2', :'ra', 6, 7)],
  ARRAY['3', '4', '4 3 6 7', '4 3 7 6'],
  'new titles still come at the end'
);
SELECT is(
  ARRAY[pg_temp.move('a5', :'rb', :'eb', NULL)::text, pg_temp.list('a5', :'rb')],
  ARRAY['"done"', '1'],
  'a list of one title'
);

-- ---------------------------------------------------------------------------
-- 3. People
-- ---------------------------------------------------------------------------

SELECT is(
  (SELECT array_agg(DISTINCT pg_temp.move(w, r, :'e3', NULL)) FROM unnest(ARRAY['a4', 'a5']) w, unnest(ARRAY[:'ra', gen_random_uuid()::text, NULL]) r),
  ARRAY[pg_temp.err('42501', 'room_unavailable')],
  'someone outside, the creator of another room and an unknown room get one answer'
);
SELECT is(
  ARRAY[pg_temp.move('a6', :'ra', :'e3', NULL) ->> 'message', pg_temp.run_as(NULL, 'SELECT public.move_title(NULL, NULL, NULL)') ->> 'code'],
  ARRAY['not_authenticated', '42501'],
  'an anonymous sign-in and nobody are refused'
);
UPDATE public.memberships SET ended_at = clock_timestamp(), end_reason = 'removed'
  WHERE room_id = :'ra' AND member_id = '00000000-0000-4000-8000-0000000000a2';
SELECT is(
  ARRAY[pg_temp.move('a2', :'ra', :'e3', NULL) ->> 'message', pg_temp.moved('a3', :'ra', 4, 6)],
  ARRAY['room_unavailable', '3 7 6 4'],
  'someone removed moves nothing; the title they proposed can still be moved'
);
UPDATE public.rooms SET archived_at = now() WHERE id = :'ra';
SELECT is(
  ARRAY[pg_temp.move('a1', :'ra', :'e3', NULL), pg_temp.move('a1', :'ra', NULL, NULL), to_jsonb(pg_temp.list('a1', :'ra'))],
  ARRAY[pg_temp.err('23514', 'room_archived'), pg_temp.err('23514', 'room_archived'), '"3 7 6 4"'],
  'nothing moves in an archived room'
);
SELECT lives_ok('SET CONSTRAINTS ALL IMMEDIATE', 'the positions are all different');

SELECT * FROM finish();
ROLLBACK;
