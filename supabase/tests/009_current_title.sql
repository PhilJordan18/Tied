-- #40: the title in progress of a room: start it, stop it, read it.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(41);

-- Lina created room A; Noah and Phil are members. Omar created room B. Zoe is in no
-- room. Ann signed in anonymously, and is a member of room A on purpose.
INSERT INTO auth.users (id, email, raw_user_meta_data)
VALUES
  ('00000000-0000-4000-8000-000000000091', 't-lina@example.test', '{"display_name":"Lina"}'),
  ('00000000-0000-4000-8000-000000000092', 't-noah@example.test', '{"display_name":"Noah"}'),
  ('00000000-0000-4000-8000-000000000093', 't-phil@example.test', '{"display_name":"Phil"}'),
  ('00000000-0000-4000-8000-000000000094', 't-zoe@example.test', '{"display_name":"Zoe"}'),
  ('00000000-0000-4000-8000-000000000095', 't-omar@example.test', '{"display_name":"Omar"}'),
  ('00000000-0000-4000-8000-000000000096', NULL, '{"display_name":"Ann"}');

-- Runs one statement as a person, or without a session when the ID is NULL.
-- Returns the rows, or the whole error as the API would give it.
CREATE FUNCTION pg_temp.run_as(p_person uuid, p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_rows jsonb;
  v_code text; v_message text; v_detail text; v_hint text;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN p_person IS NULL THEN '' ELSE
    jsonb_build_object('sub', p_person, 'role', 'authenticated', 'is_anonymous', p_person = '00000000-0000-4000-8000-000000000096')::text END, true);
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
  SELECT '10000000-0000-4000-8000-00000000009' || p_n
$$;
CREATE FUNCTION pg_temp.episode(p_n integer, p_ordinal integer) RETURNS text LANGUAGE sql AS $$
  SELECT '20000000-0000-4000-8000-0000000009' || p_n || p_ordinal
$$;
-- The constraint that refuses one statement.
CREATE FUNCTION pg_temp.refused_by(p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v_name text;
BEGIN
  EXECUTE p_sql;
  RAISE EXCEPTION 'nothing';
EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_name = CONSTRAINT_NAME;
  RETURN COALESCE(NULLIF(v_name, ''), SQLERRM);
END;
$$;
-- The entry of a title that is not over.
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
CREATE FUNCTION pg_temp.stop(p_who text, p_room text, p_entry text, p_in_progress text DEFAULT 'true') RETURNS jsonb LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN r -> 0 -> 'done' ELSE r END
  FROM pg_temp.as_(p_who, 'SELECT public.stop_title(%L, %L, %L) AS done', p_room, p_entry, p_in_progress) r
$$;
-- Whether a waiting title can be ended, without keeping the effect.
CREATE FUNCTION pg_temp.would_stop(p_who text, p_room text, p_entry text) RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION USING ERRCODE = 'P0999', MESSAGE = (pg_temp.stop(p_who, p_room, p_entry, 'false') = 'true')::text;
EXCEPTION WHEN SQLSTATE 'P0999' THEN
  RETURN SQLERRM::boolean;
END;
$$;
-- "title state resume" of the title in progress, or an empty text.
CREATE FUNCTION pg_temp.current(p_who text, p_room text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array'
    THEN COALESCE(concat_ws(' ', right(r -> 0 ->> 'work_id', 1), r -> 0 ->> 'state', r -> 0 ->> 'resume_ordinal'), '')
    ELSE r ->> 'message' END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.get_current_title(%L)', p_room) r
$$;
-- The waiting titles as one person sees them: "title state can_withdraw can_stop".
CREATE FUNCTION pg_temp.list(p_who text, p_room text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN (
    SELECT COALESCE(string_agg(concat_ws(' ', right(e ->> 'work_id', 1), e ->> 'state',
      CASE WHEN (e ->> 'can_withdraw')::boolean THEN 'out' END,
      CASE WHEN (e ->> 'can_stop')::boolean THEN 'stop' END), ', ' ORDER BY n), '')
    FROM jsonb_array_elements(r) WITH ORDINALITY t(e, n)
  ) ELSE r ->> 'message' END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.list_playlist(%L)', p_room) r
$$;
-- One session of one episode, in the latest viewing of the title, by the creator.
CREATE FUNCTION pg_temp.watch(p_room text, p_n integer, p_ordinal integer, p_resume integer) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(r ->> 'message', 'done') FROM pg_temp.as_((SELECT right(creator_id::text, 2) FROM public.rooms WHERE id = p_room::uuid),
    'SELECT 1 FROM public.confirm_watch_session(%L, %L, (SELECT c.id FROM public.collective_cycles c WHERE c.room_id = %L AND c.work_id = %L ORDER BY c.cycle_number DESC LIMIT 1), %L, ARRAY[%L]::uuid[], ARRAY(SELECT membership_id FROM public.list_room_members(%L) LIMIT 1), %L)',
    p_room, pg_temp.work(p_n), p_room, pg_temp.work(p_n), gen_random_uuid()::text, pg_temp.episode(p_n, p_ordinal), p_room, p_resume::text) r
$$;
-- How the entries of a title that are over ended, oldest first.
CREATE FUNCTION pg_temp.over(p_room text, p_n integer) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(outcome, ' ' ORDER BY ended_at) FROM public.playlist_entries
  WHERE room_id = p_room::uuid AND work_id = pg_temp.work(p_n)::uuid AND ended_at IS NOT NULL
$$;

-- 1, 3 and 6 are films. 2 is a series still airing, 4 one without a known episode,
-- 5 one still airing that the catalog will forget.
INSERT INTO public.works (id, kind, title, airing)
SELECT pg_temp.work(n)::uuid, CASE WHEN n IN (1, 3, 6) THEN 'film' ELSE 'series' END, 'Title ' || n, n IN (2, 4, 5)
FROM generate_series(1, 6) n;
INSERT INTO public.episodes (id, work_id, kind, ordinal)
SELECT pg_temp.episode(n, 1)::uuid, pg_temp.work(n)::uuid, 'film', 1 FROM unnest(ARRAY[1, 3, 6]) n;
INSERT INTO public.segments (work_id, season_number) VALUES (pg_temp.work(2)::uuid, 1), (pg_temp.work(5)::uuid, 1);
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
SELECT pg_temp.episode(n, o)::uuid, pg_temp.work(n)::uuid, 'regular', 1, o, o
FROM (VALUES (2, 1), (2, 2), (2, 3), (5, 1)) v(n, o);
SELECT pg_temp.as_('91', $q$ SELECT * FROM public.create_room('a', 'Room A') $q$) -> 0 ->> 'id' AS ra \gset
SELECT pg_temp.as_('95', $q$ SELECT * FROM public.create_room('b', 'Room B') $q$) -> 0 ->> 'id' AS rb \gset
INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES
  (:'ra', '00000000-0000-4000-8000-000000000092', 'Noah'),
  (:'ra', '00000000-0000-4000-8000-000000000093', 'Phil'),
  (:'ra', '00000000-0000-4000-8000-000000000096', 'Ann');
SELECT count(pg_temp.propose('92', :'ra', n)) AS proposed FROM generate_series(1, 6) n \gset
SELECT pg_temp.propose('95', :'rb', 1) ->> 'entry_id' AS eb \gset
-- Room B finishes title 1 now, and title 3 while room A has just started it: neither
-- counts for room A.
SELECT pg_temp.watch(:'rb', 1, 1, 1) AS b1 \gset

-- ---------------------------------------------------------------------------
-- 1. Starting, and a mistaken tap
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.current('93', :'ra'), pg_temp.list('92', :'ra')],
  ARRAY['', '1 ready out, 2 ready out, 3 ready out, 4 up_to_date out, 5 ready out, 6 ready out'],
  'nothing is in progress; a title without a known episode is not one to offer'
);
SELECT pg_temp.entry(:'ra', 3) AS e3 \gset
SELECT pg_temp.start('93', :'ra', :'e3') AS s3 \gset
SELECT is(
  :'s3'::jsonb,
  (SELECT jsonb_build_object('entry_id', id, 'started_at', started_at, 'already_started', false) FROM public.playlist_entries WHERE id = :'e3' AND position IS NULL),
  'a member starts the third title, proposed by someone else'
);
SELECT is(
  pg_temp.start('91', :'ra', :'e3'),
  :'s3'::jsonb || '{"already_started": true}',
  'starting it again changes nothing, and says so'
);
SELECT is(
  ARRAY[pg_temp.current('92', :'ra'), pg_temp.list('93', :'ra')],
  ARRAY['3 watching 1', '1 ready, 2 ready, 4 up_to_date, 5 ready, 6 ready'],
  'it is in progress, at its first episode, and no longer in the waiting list'
);
SELECT is(
  pg_temp.as_('93', 'SELECT * FROM public.get_current_title(%L)', :'ra') -> 0 #- '{started_at}',
  jsonb_build_object('entry_id', :'e3', 'work_id', pg_temp.work(3), 'proposer_display_name', 'Noah', 'cycle_id', NULL, 'resume_ordinal', 1, 'state', 'watching'),
  'with who proposed it, and no viewing before the first session'
);
SELECT is(
  ARRAY[pg_temp.start('92', :'ra', pg_temp.entry(:'ra', 1)), pg_temp.withdraw('92', :'ra', :'e3')],
  ARRAY[pg_temp.err('23514', 'title_in_progress'), pg_temp.err('23514', 'title_already_started')],
  'another title does not replace it, and it cannot be taken out as a proposal'
);
SELECT is(
  ARRAY[pg_temp.propose('92', :'ra', 3) - 'created_at', pg_temp.propose('93', :'ra', 3)],
  ARRAY[jsonb_build_object('entry_id', :'e3', 'position', NULL, 'already_proposed', true), pg_temp.err('23505', 'title_already_proposed')],
  'nor be proposed again'
);
SELECT pg_temp.watch(:'rb', 3, 1, 1) AS b3 \gset
SELECT is(
  ARRAY[pg_temp.stop('92', :'ra', :'e3')::text, pg_temp.current('91', :'ra'), pg_temp.list('92', :'ra')],
  ARRAY['true', '', '3 ready out, 1 ready out, 2 ready out, 4 up_to_date out, 5 ready out, 6 ready out'],
  'stopped before any session, it comes back first, with the others in order'
);
SELECT is(
  pg_temp.stop('92', :'ra', :'e3', 'false'),
  pg_temp.err('23514', 'title_not_started'),
  'a title that never started is not one to stop'
);

-- ---------------------------------------------------------------------------
-- 2. A series up to date, and a film meanwhile
-- ---------------------------------------------------------------------------

SELECT pg_temp.start('91', :'ra', pg_temp.entry(:'ra', 2)) AS s2 \gset
SELECT is(
  ARRAY[pg_temp.watch(:'ra', 2, 1, 1), pg_temp.current('92', :'ra')],
  ARRAY['done', '2 watching 2'],
  'a session moves the resume point, and does not end the title'
);
SELECT is(
  ARRAY[pg_temp.watch(:'ra', 2, 3, 2), pg_temp.current('92', :'ra')],
  ARRAY['done', '2 up_to_date'],
  'an episode skipped is not where the room resumes; without a next one, the airing series is up to date'
);

CREATE FUNCTION pg_temp.fail() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'midway'; END $$;
GRANT EXECUTE ON FUNCTION pg_temp.fail() TO PUBLIC;
CREATE TRIGGER fail_trg AFTER UPDATE ON public.playlist_entries FOR EACH ROW WHEN (NEW.started_at IS NOT NULL) EXECUTE FUNCTION pg_temp.fail();
SELECT is(
  ARRAY[pg_temp.start('92', :'ra', :'e3') ->> 'message', pg_temp.current('92', :'ra'), pg_temp.list('93', :'ra')],
  ARRAY['midway', '2 up_to_date', '3 ready, 1 ready, 4 up_to_date, 5 ready, 6 ready'],
  'a failure midway leaves the title in progress and the order as they were'
);
DROP TRIGGER fail_trg ON public.playlist_entries;

SELECT pg_temp.start('92', :'ra', :'e3') AS s3 \gset
SELECT is(
  ARRAY[pg_temp.current('92', :'ra'), pg_temp.list('92', :'ra')],
  ARRAY['3 watching 1', '2 up_to_date stop, 1 ready out, 4 up_to_date out, 5 ready out, 6 ready out'],
  'the film starts, and the series waits at the front'
);
SELECT is(
  ARRAY[pg_temp.withdraw('92', :'ra', pg_temp.entry(:'ra', 2)), pg_temp.withdraw('91', :'ra', pg_temp.entry(:'ra', 2))],
  array_fill(pg_temp.err('23514', 'title_already_started'), ARRAY[2]),
  'neither its proposer nor the creator takes it out as if it had never started'
);
SELECT is(
  (SELECT count(*) || ' ' || count(*) FILTER (WHERE (e ->> 'can_stop')::boolean = pg_temp.would_stop('93', :'ra', e ->> 'entry_id'))
    || ' ' || count(*) FILTER (WHERE (e ->> 'can_stop')::boolean)
   FROM jsonb_array_elements(pg_temp.as_('93', 'SELECT * FROM public.list_playlist(%L)', :'ra')) e),
  '5 5 1',
  'can_stop tells what really happens, for each waiting title'
);
SELECT is(
  ARRAY[pg_temp.watch(:'ra', 3, 1, 1), pg_temp.current('92', :'ra'),
    (SELECT right(e ->> 'work_id', 1) FROM jsonb_array_elements(pg_temp.as_('92', 'SELECT * FROM public.list_playlist(%L)', :'ra')) WITH ORDINALITY t(e, n) WHERE e ->> 'state' = 'ready' ORDER BY n LIMIT 1)],
  ARRAY['done', '3 finished', '1'],
  'the film is finished, and the title to offer is the one after the series'
);
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
VALUES (pg_temp.episode(2, 4)::uuid, pg_temp.work(2)::uuid, 'regular', 1, 4, 4), (pg_temp.episode(2, 5)::uuid, pg_temp.work(2)::uuid, 'regular', 1, 5, 5);
SELECT is(
  ARRAY[pg_temp.list('93', :'ra'), pg_temp.start('93', :'ra', pg_temp.entry(:'ra', 2)) ->> 'already_started', pg_temp.current('93', :'ra'), pg_temp.over(:'ra', 3)],
  ARRAY['2 ready stop, 1 ready, 4 up_to_date, 5 ready, 6 ready', 'false', '2 watching 4', 'finished'],
  'with a new episode the series starts again where it was, and the finished film leaves'
);
SELECT is(
  ARRAY[pg_temp.stop('92', :'ra', :'e3')::text, pg_temp.current('92', :'ra')],
  ARRAY['false', '2 watching 4'],
  'a late stop of the film, from a screen that had not moved, does not touch the series'
);

-- ---------------------------------------------------------------------------
-- 3. Stopping
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.stop('93', :'ra', pg_temp.entry(:'ra', 2))::text, pg_temp.stop('92', :'ra', pg_temp.entry(:'ra', 2))::text, pg_temp.stop('93', :'ra', pg_temp.entry(:'ra', 2), NULL)::text, pg_temp.list('93', :'ra')],
  ARRAY['true', 'false', 'false', '2 ready stop, 1 ready, 4 up_to_date, 5 ready, 6 ready'],
  'started again by mistake, the series goes back to the front, and the same stop sent twice leaves it there'
);
SELECT pg_temp.start('92', :'ra', pg_temp.entry(:'ra', 2)) AS s2 \gset
SELECT is(
  ARRAY[pg_temp.watch(:'ra', 2, 4, 4), pg_temp.start('92', :'ra', pg_temp.entry(:'ra', 1)) ->> 'message', pg_temp.stop('92', :'ra', :'s2'::jsonb ->> 'entry_id')::text, pg_temp.current('92', :'ra'), pg_temp.over(:'ra', 2)],
  ARRAY['done', 'title_in_progress', 'true', '', 'stopped'],
  'stopped before the end, it leaves the playlist'
);
SELECT is(
  ARRAY[pg_temp.stop('92', :'ra', :'s2'::jsonb ->> 'entry_id'), pg_temp.withdraw('92', :'ra', :'s2'::jsonb ->> 'entry_id'), pg_temp.start('92', :'ra', :'s2'::jsonb ->> 'entry_id')],
  ARRAY['false', 'false', pg_temp.err('22023', 'proposal_unavailable')],
  'once over, there is nothing left to stop, take out or start'
);
SELECT is(
  ARRAY[pg_temp.propose('93', :'ra', 2) ->> 'already_proposed', pg_temp.list('93', :'ra'), pg_temp.start('93', :'ra', pg_temp.entry(:'ra', 2)) ->> 'already_started', pg_temp.current('93', :'ra')],
  ARRAY['false', '1 ready, 4 up_to_date, 5 ready, 6 ready, 2 ready out', 'false', '2 watching 5'],
  'proposed again by anyone, it resumes where the room was'
);
SELECT is(
  ARRAY[pg_temp.watch(:'ra', 2, 5, 5), pg_temp.start('92', :'ra', pg_temp.entry(:'ra', 1)) ->> 'already_started', pg_temp.stop('92', :'ra', pg_temp.entry(:'ra', 2), 'false')::text, pg_temp.over(:'ra', 2), pg_temp.current('92', :'ra'), pg_temp.list('92', :'ra')],
  ARRAY['done', 'false', 'true', 'stopped stopped', '1 watching 1', '4 up_to_date out, 5 ready out, 6 ready out'],
  'a series waiting at the front is ended without touching the title in progress'
);

-- ---------------------------------------------------------------------------
-- 4. Finished titles
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.watch(:'ra', 1, 1, 1), pg_temp.stop('93', :'ra', pg_temp.entry(:'ra', 1))::text, pg_temp.over(:'ra', 1), pg_temp.current('93', :'ra')],
  ARRAY['done', 'true', 'finished', ''],
  'a film stopped once finished leaves as finished'
);
SELECT pg_temp.propose('93', :'ra', 1) ->> 'entry_id' AS e1 \gset
SELECT is(
  ARRAY[to_jsonb(pg_temp.list('93', :'ra')), pg_temp.start('93', :'ra', :'e1')],
  ARRAY['"4 up_to_date, 5 ready, 6 ready, 1 finished out"', pg_temp.err('23514', 'title_already_finished')],
  'proposed again, the list says that it is finished, and it does not start'
);
SELECT pg_temp.as_('91', 'SELECT * FROM public.start_room_rewatch(%L, %L)', :'ra', (SELECT id::text FROM public.collective_cycles WHERE room_id = :'ra' AND work_id = pg_temp.work(1)::uuid AND closed_at IS NULL)) AS cycle \gset
SELECT is(
  ARRAY[pg_temp.list('93', :'ra'), pg_temp.start('93', :'ra', :'e1') ->> 'already_started', pg_temp.current('93', :'ra')],
  ARRAY['4 up_to_date, 5 ready, 6 ready, 1 ready out', 'false', '1 watching 1'],
  'after the creator opens another viewing, it starts'
);
SELECT pg_temp.stop('93', :'ra', :'e1') AS stopped \gset
SELECT pg_temp.propose('93', :'ra', 2) AS again \gset
SELECT pg_temp.start('93', :'ra', pg_temp.entry(:'ra', 2)) AS s2 \gset
UPDATE public.works SET airing = false WHERE id = pg_temp.work(2)::uuid;
SELECT is(
  ARRAY[pg_temp.current('93', :'ra'), pg_temp.stop('93', :'ra', pg_temp.entry(:'ra', 2))::text, pg_temp.over(:'ra', 2), pg_temp.current('93', :'ra')],
  ARRAY['2 finished', 'true', 'stopped stopped finished', ''],
  'a series that ends while in progress leaves as finished, even with nothing watched since it started'
);
SELECT is(
  ARRAY[pg_temp.start('92', :'ra', pg_temp.entry(:'ra', 4)) ->> 'already_started', pg_temp.current('92', :'ra'), pg_temp.stop('92', :'ra', pg_temp.entry(:'ra', 4))::text, pg_temp.list('92', :'ra')],
  ARRAY['false', '4 watching', 'true', '4 up_to_date out, 1 ready, 5 ready out, 6 ready out'],
  'a title without a known episode can start, and never reads as finished'
);
-- The purge of the catalog, on a title fetched seven months ago.
INSERT INTO public.external_mappings (entity_type, work_id, provider, external_kind, external_id, source, fetched_at, refresh_due_at)
VALUES ('work', pg_temp.work(5)::uuid, 'tmdb', 'tv', 't-purged', 'synthetic', now() - interval '7 months', now() - interval '2 months');
SELECT pg_temp.start('92', :'ra', pg_temp.entry(:'ra', 5)) AS s5 \gset
SELECT is(
  ARRAY[pg_temp.watch(:'ra', 5, 1, 1), pg_temp.current('92', :'ra'), (public.catalog_purge_expired() IS NOT NULL)::text, pg_temp.current('92', :'ra')],
  ARRAY['done', '5 up_to_date', 'true', '5 finished'],
  'a series purged from the catalog is no longer known to be airing: up to date becomes finished'
);
SELECT is(
  ARRAY[(SELECT title FROM public.works WHERE id = pg_temp.work(5)::uuid), pg_temp.propose('95', :'rb', 5) ->> 'already_proposed', pg_temp.list('95', :'rb'), pg_temp.start('95', :'rb', pg_temp.entry(:'rb', 5)) ->> 'already_started', pg_temp.current('95', :'rb')],
  ARRAY['?', 'false', '1 finished stop, 5 ready out', 'false', '5 watching 1'],
  'a purged title keeps its episodes: another room can still propose and start it'
);

-- ---------------------------------------------------------------------------
-- 5. What the table refuses by itself
-- ---------------------------------------------------------------------------

SELECT is(
  (SELECT array_agg(pg_temp.refused_by(q)) FROM unnest(ARRAY[
    format('UPDATE public.playlist_entries SET position = NULL, started_at = now() WHERE id = %L', pg_temp.entry(:'ra', 6)),
    format('UPDATE public.playlist_entries SET started_at = now() WHERE id = %L', pg_temp.entry(:'ra', 6)),
    format('UPDATE public.playlist_entries SET position = NULL WHERE id = %L', pg_temp.entry(:'ra', 6)),
    format('UPDATE public.playlist_entries SET position = NULL, ended_at = now() WHERE id = %L', pg_temp.entry(:'ra', 6)),
    format('UPDATE public.playlist_entries SET outcome = ''stopped'' WHERE id = %L', pg_temp.entry(:'ra', 6)),
    format('UPDATE public.playlist_entries SET position = 0 WHERE id = %L', pg_temp.entry(:'ra', 6)),
    format('INSERT INTO public.playlist_entries (room_id, work_id, proposer_id, proposer_display_name_snapshot, position) SELECT room_id, work_id, proposer_id, ''X'', 99 FROM public.playlist_entries WHERE id = %L', pg_temp.entry(:'ra', 5))
  ]) q),
  ARRAY['playlist_entries_one_current_uidx', 'playlist_entries_waiting_chk', 'playlist_entries_waiting_chk', 'playlist_entries_outcome_chk', 'playlist_entries_outcome_chk', 'playlist_entries_position_check', 'playlist_entries_room_work_uidx'],
  'two titles in progress, a position on a started title, none on a waiting one, an end without its outcome and the reverse, position 0, a title in progress proposed again'
);

-- ---------------------------------------------------------------------------
-- 6. People
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.start('91', :'ra', :'eb'), pg_temp.start('91', :'ra', NULL), pg_temp.start('91', :'ra', gen_random_uuid()::text), pg_temp.stop('91', :'ra', :'eb'), pg_temp.stop('91', :'ra', :'eb', 'false'), pg_temp.stop('91', :'ra', NULL)],
  ARRAY[pg_temp.err('22023', 'proposal_unavailable'), pg_temp.err('22023', 'proposal_unavailable'), pg_temp.err('22023', 'proposal_unavailable'), 'false', 'false', 'false'],
  'an entry of another room, no entry and an unknown one'
);
SELECT is(
  (SELECT array_agg(DISTINCT a) FROM unnest(ARRAY['94', '95']) w, unnest(ARRAY[:'ra', gen_random_uuid()::text, NULL]) r,
    LATERAL (VALUES (pg_temp.start(w, r, pg_temp.entry(:'ra', 6))), (pg_temp.stop(w, r, pg_temp.entry(:'ra', 5))), (pg_temp.as_(w, 'SELECT * FROM public.get_current_title(%L)', r))) v(a)),
  ARRAY[pg_temp.err('42501', 'room_unavailable')],
  'someone outside, the creator of another room and an unknown room get one answer'
);
SELECT is(
  ARRAY[pg_temp.start('96', :'ra', pg_temp.entry(:'ra', 6)), pg_temp.stop('96', :'ra', pg_temp.entry(:'ra', 5)), pg_temp.as_('96', 'SELECT * FROM public.get_current_title(%L)', :'ra')],
  array_fill(pg_temp.err('42501', 'not_authenticated'), ARRAY[3]),
  'an anonymous sign-in is refused, although she is a member'
);
SELECT is(
  (SELECT array_agg(pg_temp.run_as(NULL, q) ->> 'code') FROM unnest(ARRAY['SELECT * FROM public.start_title(NULL, NULL)', 'SELECT public.stop_title(NULL, NULL, NULL)', 'SELECT * FROM public.get_current_title(NULL)']) q),
  array_fill('42501'::text, ARRAY[3]),
  'nobody calls anything without a session'
);
SELECT is(
  ARRAY[pg_temp.as_('91', 'SELECT count(*) AS n FROM public.playlist_entries WHERE room_id = %L', :'ra') -> 0 ->> 'n', (SELECT count(*)::text FROM public.playlist_entries WHERE room_id = :'ra')],
  ARRAY['4', '9'],
  'a direct read gives the titles waiting or in progress, not those that are over'
);
SELECT is(
  (SELECT array_agg(pg_temp.as_('91', format('SELECT %I FROM public.playlist_entries', c)) ->> 'message') FROM unnest(ARRAY['started_at', 'ended_at', 'outcome']) c),
  array_fill('permission denied for table playlist_entries'::text, ARRAY[3]),
  'the new columns are not read directly'
);
UPDATE public.memberships SET ended_at = clock_timestamp(), end_reason = 'removed'
  WHERE room_id = :'ra' AND member_id = '00000000-0000-4000-8000-000000000092';
SELECT is(
  ARRAY[pg_temp.as_('93', 'SELECT * FROM public.get_current_title(%L)', :'ra') -> 0 ->> 'proposer_display_name', pg_temp.current('92', :'ra'), pg_temp.start('92', :'ra', pg_temp.entry(:'ra', 6)) ->> 'message', pg_temp.stop('92', :'ra', pg_temp.entry(:'ra', 5)) ->> 'message'],
  ARRAY['Noah', 'room_unavailable', 'room_unavailable', 'room_unavailable'],
  'the title in progress of someone removed stays, under their stored name; they reach nothing'
);
UPDATE public.rooms SET archived_at = now() WHERE id = :'ra';
SELECT is(
  ARRAY[pg_temp.start('91', :'ra', pg_temp.entry(:'ra', 6)), pg_temp.start('91', :'ra', pg_temp.entry(:'ra', 5)), pg_temp.stop('91', :'ra', pg_temp.entry(:'ra', 5)), pg_temp.stop('91', :'ra', NULL)],
  array_fill(pg_temp.err('23514', 'room_archived'), ARRAY[4]),
  'nothing starts or stops in an archived room'
);
SELECT is(
  ARRAY[pg_temp.current('91', :'ra'), pg_temp.list('91', :'ra')],
  ARRAY['5 finished', '4 up_to_date, 1 ready, 6 ready'],
  'and both can still be read'
);
SELECT lives_ok('SET CONSTRAINTS ALL IMMEDIATE', 'the positions are all different');

SELECT * FROM finish();
ROLLBACK;
