-- #38: the playlist of a room: propose a title, read the list, take a title out.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(26);

-- Lina created room A; Noah and Phil are members. Omar created room B, where Lina
-- is a member. Zoe is in no room. Max has no name. Ann signed in anonymously. Both
-- are members of room A on purpose.
INSERT INTO auth.users (id, email, raw_user_meta_data)
VALUES
  ('00000000-0000-4000-8000-000000000081', 'l-lina@example.test', '{"display_name":"Lina"}'),
  ('00000000-0000-4000-8000-000000000082', 'l-noah@example.test', '{"display_name":"Noah"}'),
  ('00000000-0000-4000-8000-000000000083', 'l-phil@example.test', '{"display_name":"Phil"}'),
  ('00000000-0000-4000-8000-000000000084', 'l-zoe@example.test', '{"display_name":"Zoe"}'),
  ('00000000-0000-4000-8000-000000000085', 'l-omar@example.test', '{"display_name":"Omar"}'),
  ('00000000-0000-4000-8000-000000000086', NULL, '{"display_name":"Ann"}'),
  ('00000000-0000-4000-8000-000000000087', 'l-max@example.test', '{}');

-- Runs one statement as a person, or without a session when the ID is NULL.
-- Returns the rows, or the whole error as the API would give it.
CREATE FUNCTION pg_temp.run_as(p_person uuid, p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_rows jsonb;
  v_code text; v_message text; v_detail text; v_hint text;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN p_person IS NULL THEN '' ELSE
    jsonb_build_object('sub', p_person, 'role', 'authenticated', 'is_anonymous', p_person = '00000000-0000-4000-8000-000000000086')::text END, true);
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
  SELECT '10000000-0000-4000-8000-00000000008' || p_n
$$;
CREATE FUNCTION pg_temp.propose(p_who text, p_room text, p_work text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN r -> 0 ELSE r END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.propose_title(%L, %L)', p_room, p_work) r
$$;
CREATE FUNCTION pg_temp.withdraw(p_who text, p_room text, p_entry text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN r -> 0 -> 'done' ELSE r END
  FROM pg_temp.as_(p_who, 'SELECT public.withdraw_title(%L, %L) AS done', p_room, p_entry) r
$$;
-- What withdraw() answers, without keeping its effect.
CREATE FUNCTION pg_temp.would_withdraw(p_who text, p_room text, p_entry text) RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION USING ERRCODE = 'P0999', MESSAGE = (pg_temp.withdraw(p_who, p_room, p_entry) = 'true')::text;
EXCEPTION WHEN SQLSTATE 'P0999' THEN
  RETURN SQLERRM::boolean;
END;
$$;
-- The list as one person sees it: "title proposer mine can_withdraw", in order.
CREATE FUNCTION pg_temp.list(p_who text, p_room text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN (
    SELECT COALESCE(string_agg(concat_ws(' ', right(e ->> 'work_id', 1), e ->> 'proposer_display_name',
      CASE WHEN (e ->> 'proposed_by_me')::boolean THEN 'mine' END,
      CASE WHEN (e ->> 'can_withdraw')::boolean THEN 'out' END), ', ' ORDER BY n), '')
    FROM jsonb_array_elements(r) WITH ORDINALITY t(e, n)
  ) ELSE r ->> 'message' END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.list_playlist(%L)', p_room) r
$$;
CREATE FUNCTION pg_temp.watch(p_who text, p_room text, p_n integer, p_key text, p_resume integer) RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, 'SELECT session_id FROM public.confirm_watch_session(%L, %L, NULL, %L, ARRAY[%L]::uuid[], ARRAY(SELECT m.id FROM public.memberships m WHERE m.room_id = %L AND m.ended_at IS NULL), %L)',
    p_room, pg_temp.work(p_n), p_key, '20000000-0000-4000-8000-00000000008' || p_n, p_room, p_resume::text)
$$;

INSERT INTO public.works (id, kind, title) SELECT pg_temp.work(n)::uuid, 'film', 'Film ' || n FROM generate_series(1, 5) n;
INSERT INTO public.episodes (id, work_id, kind, ordinal)
SELECT ('20000000-0000-4000-8000-00000000008' || n)::uuid, pg_temp.work(n)::uuid, 'film', 1 FROM generate_series(1, 5) n;
SELECT pg_temp.as_('81', $q$ SELECT * FROM public.create_room('a', 'Room A') $q$) -> 0 ->> 'id' AS ra \gset
SELECT pg_temp.as_('85', $q$ SELECT * FROM public.create_room('b', 'Room B') $q$) -> 0 ->> 'id' AS rb \gset
INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES
  (:'ra', '00000000-0000-4000-8000-000000000082', 'Noah'),
  (:'ra', '00000000-0000-4000-8000-000000000083', 'Phil'),
  (:'ra', '00000000-0000-4000-8000-000000000086', 'Ann'),
  (:'ra', '00000000-0000-4000-8000-000000000087', 'Max'),
  (:'rb', '00000000-0000-4000-8000-000000000081', 'Lina');

-- ---------------------------------------------------------------------------
-- 1. Proposing
-- ---------------------------------------------------------------------------

SELECT pg_temp.propose('82', :'ra', pg_temp.work(1)) AS e1 \gset
SELECT is(
  :'e1'::jsonb,
  (SELECT jsonb_build_object('entry_id', id, 'position', 1, 'created_at', created_at, 'already_proposed', false)
   FROM public.playlist_entries WHERE room_id = :'ra' AND proposer_id = '00000000-0000-4000-8000-000000000082'),
  'a member proposes a title: the author is the person of the session'
);
SELECT is(
  pg_temp.propose('82', :'ra', pg_temp.work(1)),
  :'e1'::jsonb || '{"already_proposed": true}',
  'proposing it again returns the same entry, and says so'
);
SELECT is(
  ARRAY[pg_temp.propose('83', :'ra', pg_temp.work(1)), pg_temp.propose('81', :'ra', pg_temp.work(1))],
  array_fill(pg_temp.err('23505', 'title_already_proposed'), ARRAY[2]),
  'nobody else can propose it, the creator included'
);
SELECT throws_ok(
  format('INSERT INTO public.playlist_entries (room_id, work_id, proposer_id, proposer_display_name_snapshot, position) VALUES (%L, %L, %L, %L, 99)',
    :'ra', pg_temp.work(1), '00000000-0000-4000-8000-000000000083', 'Phil'),
  '23505',
  'duplicate key value violates unique constraint "playlist_entries_room_work_uidx"',
  'the table refuses it too'
);
SELECT is(
  ARRAY[pg_temp.propose('82', :'ra', NULL), pg_temp.propose('82', :'ra', gen_random_uuid()::text)],
  array_fill(pg_temp.err('22023', 'work_unavailable'), ARRAY[2]),
  'an unknown title and no title get one answer'
);
SELECT is(
  pg_temp.propose('87', :'ra', pg_temp.work(2)),
  pg_temp.err('22023', 'display_name_required'),
  'someone without a name is asked for one'
);
SELECT pg_temp.propose('83', :'ra', pg_temp.work(2)) ->> 'entry_id' AS e2 \gset
SELECT pg_temp.propose('81', :'ra', pg_temp.work(3)) ->> 'entry_id' AS e3 \gset
SELECT is(
  pg_temp.propose('85', :'rb', pg_temp.work(1)) - 'entry_id' - 'created_at',
  '{"position": 1, "already_proposed": false}'::jsonb,
  'the same title can be in the playlist of another room'
);
SELECT is(
  ARRAY[pg_temp.list('82', :'ra'), pg_temp.list('83', :'ra'), pg_temp.list('81', :'ra'), pg_temp.list('85', :'rb')],
  ARRAY['1 Noah mine out, 2 Phil, 3 Lina', '1 Noah, 2 Phil mine out, 3 Lina', '1 Noah out, 2 Phil out, 3 Lina mine out', '1 Omar mine out'],
  'the list, in order: a member can take out their own title, the creator any'
);

CREATE FUNCTION pg_temp.fail() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'midway'; END $$;
GRANT EXECUTE ON FUNCTION pg_temp.fail() TO PUBLIC;
CREATE TRIGGER fail_trg AFTER INSERT OR DELETE ON public.playlist_entries FOR EACH ROW EXECUTE FUNCTION pg_temp.fail();
SELECT is(
  ARRAY[pg_temp.propose('82', :'ra', pg_temp.work(4)) ->> 'message', pg_temp.withdraw('83', :'ra', :'e2') ->> 'message', pg_temp.list('82', :'ra')],
  ARRAY['midway', 'midway', '1 Noah mine out, 2 Phil, 3 Lina'],
  'a failure midway leaves the list as it was'
);
DROP TRIGGER fail_trg ON public.playlist_entries;

-- ---------------------------------------------------------------------------
-- 2. People outside
-- ---------------------------------------------------------------------------

SELECT is(
  (SELECT array_agg(DISTINCT a) FROM unnest(ARRAY['84', '85']) w, unnest(ARRAY[:'ra', gen_random_uuid()::text, NULL]) r,
    LATERAL (VALUES (pg_temp.propose(w, r, pg_temp.work(4))), (pg_temp.withdraw(w, r, :'e1'::jsonb ->> 'entry_id')), (pg_temp.as_(w, 'SELECT * FROM public.list_playlist(%L)', r))) v(a)),
  ARRAY[pg_temp.err('42501', 'room_unavailable')],
  'someone outside, the creator of another room and an unknown room get one answer'
);
SELECT is(
  ARRAY[pg_temp.propose('86', :'ra', pg_temp.work(4)), pg_temp.withdraw('86', :'ra', :'e1'::jsonb ->> 'entry_id'), pg_temp.as_('86', 'SELECT * FROM public.list_playlist(%L)', :'ra')],
  array_fill(pg_temp.err('42501', 'not_authenticated'), ARRAY[3]),
  'an anonymous sign-in is refused, although she is a member'
);
SELECT is(
  (SELECT array_agg(pg_temp.run_as(NULL, q) ->> 'code') FROM unnest(ARRAY['SELECT * FROM public.propose_title(NULL, NULL)', 'SELECT public.withdraw_title(NULL, NULL)', 'SELECT * FROM public.list_playlist(NULL)']) q),
  array_fill('42501'::text, ARRAY[3]),
  'nobody calls anything without a session'
);

-- ---------------------------------------------------------------------------
-- 3. Taking a title out
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.withdraw('83', :'ra', :'e1'::jsonb ->> 'entry_id'), pg_temp.withdraw('82', :'ra', :'e3')],
  array_fill(pg_temp.err('42501', 'proposal_not_yours'), ARRAY[2]),
  'a member cannot take out the title of someone else'
);
SELECT is(
  ARRAY[pg_temp.withdraw('81', :'rb', :'e3'), pg_temp.withdraw('81', :'ra', NULL), pg_temp.withdraw('81', :'ra', gen_random_uuid()::text), to_jsonb(pg_temp.list('81', :'ra'))],
  ARRAY['false', 'false', 'false', '"1 Noah out, 2 Phil out, 3 Lina mine out"']::jsonb[],
  'an entry of another room, no entry and an unknown one: nothing is taken out'
);
SELECT is(
  ARRAY[pg_temp.withdraw('82', :'ra', :'e1'::jsonb ->> 'entry_id'), pg_temp.withdraw('82', :'ra', :'e1'::jsonb ->> 'entry_id')],
  ARRAY['true', 'false']::jsonb[],
  'a member takes out their own title, and can repeat it'
);
SELECT is(
  ARRAY[pg_temp.withdraw('81', :'ra', :'e2'), to_jsonb(pg_temp.list('81', :'ra'))],
  ARRAY['true', '"3 Lina mine out"']::jsonb[],
  'the creator takes out the title of someone else'
);
SELECT is(
  pg_temp.propose('83', :'ra', pg_temp.work(1)) - 'entry_id' - 'created_at',
  '{"position": 4, "already_proposed": false}'::jsonb,
  'a title that left can come back, at the end, proposed by anyone'
);

-- ---------------------------------------------------------------------------
-- 4. Once the title has started
-- ---------------------------------------------------------------------------

-- Room A watches titles 1 and 2; room B watches title 3, which is no matter here.
SELECT pg_temp.watch('82', :'ra', 1, 'k1', 1) AS w1 \gset
SELECT pg_temp.watch('82', :'ra', 2, 'k2', 1) AS w2 \gset
SELECT pg_temp.watch('85', :'rb', 3, 'k3', 1) AS w3 \gset
SELECT is(
  ARRAY[jsonb_typeof(:'w1'::jsonb), jsonb_typeof(:'w2'::jsonb), jsonb_typeof(:'w3'::jsonb)],
  array_fill('array'::text, ARRAY[3]),
  'three evenings are confirmed'
);
SELECT pg_temp.propose('82', :'ra', pg_temp.work(2)) ->> 'entry_id' AS e2 \gset
SELECT id AS e1 FROM public.playlist_entries WHERE room_id = :'ra' AND work_id = pg_temp.work(1)::uuid \gset
SELECT is(
  ARRAY[pg_temp.withdraw('83', :'ra', :'e1'), pg_temp.withdraw('81', :'ra', :'e1'), pg_temp.withdraw('82', :'ra', :'e1')],
  ARRAY[pg_temp.err('23514', 'title_already_started'), pg_temp.err('23514', 'title_already_started'), pg_temp.err('42501', 'proposal_not_yours')],
  'nobody takes out a title the room has started; whose it is comes first'
);
SELECT is(
  pg_temp.list('81', :'ra'),
  '3 Lina mine out, 1 Phil, 2 Noah out',
  'a session older than the proposal and one of another room do not count'
);
SELECT is(
  (SELECT count(*) || ' ' || count(*) FILTER (WHERE (e ->> 'can_withdraw')::boolean = pg_temp.would_withdraw(w, :'ra', e ->> 'entry_id'))
    || ' ' || count(*) FILTER (WHERE (e ->> 'can_withdraw')::boolean)
   FROM unnest(ARRAY['81', '82', '83']) w, LATERAL jsonb_array_elements(pg_temp.as_(w, 'SELECT * FROM public.list_playlist(%L)', :'ra')) e),
  '9 9 3',
  'can_withdraw tells what really happens, for each person and title'
);

-- ---------------------------------------------------------------------------
-- 5. Names, removal, return
-- ---------------------------------------------------------------------------

SELECT pg_temp.as_('82', $q$ SELECT * FROM public.set_my_display_name('Noah B.') $q$) AS renamed \gset
UPDATE public.memberships SET ended_at = clock_timestamp(), end_reason = 'removed'
  WHERE room_id = :'ra' AND member_id = '00000000-0000-4000-8000-000000000082';
SELECT is(
  ARRAY[pg_temp.list('81', :'ra'), pg_temp.list('82', :'ra'), pg_temp.propose('82', :'ra', pg_temp.work(4)) ->> 'message', pg_temp.withdraw('82', :'ra', :'e2') ->> 'message'],
  ARRAY['3 Lina mine out, 1 Phil, 2 Noah out', 'room_unavailable', 'room_unavailable', 'room_unavailable'],
  'the title of someone removed stays, under the name of that day; they reach nothing'
);
INSERT INTO public.memberships (room_id, member_id, display_name_snapshot)
  VALUES (:'ra', '00000000-0000-4000-8000-000000000082', 'Old name');
SELECT is(
  ARRAY[pg_temp.list('82', :'ra'), pg_temp.propose('82', :'ra', pg_temp.work(4)) ->> 'position', pg_temp.list('82', :'ra'), pg_temp.would_withdraw('82', :'ra', :'e2')::text],
  ARRAY['3 Lina, 1 Phil, 2 Noah mine out', '6', '3 Lina, 1 Phil, 2 Noah mine out, 4 Noah B. mine out', 'true'],
  'back in the room, they find their title again and can take it out; a new one takes the name of the profile'
);

-- ---------------------------------------------------------------------------
-- 6. Archived room
-- ---------------------------------------------------------------------------

UPDATE public.rooms SET archived_at = now() WHERE id = :'ra';
SELECT is(
  ARRAY[pg_temp.propose('81', :'ra', pg_temp.work(5)), pg_temp.propose('81', :'ra', pg_temp.work(3)), pg_temp.withdraw('81', :'ra', :'e3'), pg_temp.withdraw('82', :'ra', :'e3'), pg_temp.withdraw('81', :'ra', NULL)],
  array_fill(pg_temp.err('23514', 'room_archived'), ARRAY[5]),
  'an archived room takes no title and gives none back'
);
SELECT is(
  pg_temp.list('81', :'ra'),
  '3 Lina mine, 1 Phil, 2 Noah, 4 Noah B.',
  'its list can be read, and nothing in it can be taken out'
);
SELECT lives_ok('SET CONSTRAINTS ALL IMMEDIATE', 'the positions are all different');

SELECT * FROM finish();
ROLLBACK;
