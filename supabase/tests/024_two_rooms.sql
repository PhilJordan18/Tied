-- #19: one person in two rooms that watch the same title. Each room answers for itself.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(6);

-- Room A: Lina, who created it, Noah and Phil. Room B: Zoe, who created it, Sami and Phil.
INSERT INTO auth.users (id, email, raw_user_meta_data)
SELECT ('00000000-0000-4000-8000-0000000000' || who)::uuid, who || '-rooms@example.test', jsonb_build_object('display_name', name)
FROM (VALUES ('e1', 'Lina'), ('e2', 'Noah'), ('e3', 'Phil'), ('e4', 'Zoe'), ('e5', 'Sami')) p(who, name);

-- Runs one statement as a person, or without a session when the ID is NULL.
-- Returns the rows, or the whole error as the API would give it.
CREATE FUNCTION pg_temp.run_as(p_person uuid, p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_rows jsonb;
  v_code text; v_message text; v_detail text; v_hint text;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN p_person IS NULL THEN '' ELSE
    jsonb_build_object('sub', p_person, 'role', 'authenticated', 'is_anonymous', false)::text END, true);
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


INSERT INTO public.rooms (id, name, creator_id) VALUES
  ('40000000-0000-4000-8000-0000000000a0', 'A', '00000000-0000-4000-8000-0000000000e1'),
  ('40000000-0000-4000-8000-0000000000b0', 'B', '00000000-0000-4000-8000-0000000000e4');
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at)
SELECT ('50000000-0000-4000-8000-00000000' || m.room || m.who)::uuid, ('40000000-0000-4000-8000-0000000000' || m.room)::uuid,
  ('00000000-0000-4000-8000-0000000000' || m.who)::uuid, m.role, m.name, m.since::timestamptz
FROM (VALUES ('a0', 'e1', 'creator', 'Lina', '2026-01-01'), ('a0', 'e2', 'member', 'Noah', '2026-01-01'), ('a0', 'e3', 'member', 'Phil', '2026-01-01'),
  ('b0', 'e4', 'creator', 'Zoe', '2026-02-01'), ('b0', 'e5', 'member', 'Sami', '2026-02-01'), ('b0', 'e3', 'member', 'Phil', '2026-02-01')) m(room, who, role, name, since);

-- a1: 12 episodes, over. a2: a film. a3: 3 episodes, still airing. a4: nothing known.
INSERT INTO public.works (id, kind, title, airing)
SELECT ('10000000-0000-4000-8000-0000000000' || w)::uuid, kind, w, airing
FROM (VALUES ('a1', 'series', false), ('a2', 'film', NULL), ('a3', 'series', true), ('a4', 'series', NULL)) t(w, kind, airing);
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
SELECT ('20000000-0000-4000-8000-00000000' || w || lpad(n::text, 2, '0'))::uuid, ('10000000-0000-4000-8000-0000000000' || w)::uuid, kind,
  CASE kind WHEN 'regular' THEN 1 WHEN 'special' THEN 0 END, CASE WHEN kind <> 'film' THEN n END, CASE WHEN kind <> 'special' THEN n END
FROM (
  SELECT 'a1', 'regular', n FROM generate_series(1, 12) n
  UNION ALL SELECT 'a3', 'regular', n FROM generate_series(1, 3) n
  UNION ALL VALUES ('a1', 'special', 99), ('a2', 'film', 1)
) t(w, kind, n);

CREATE FUNCTION pg_temp.eps(p_work text, p_episodes text) RETURNS text LANGUAGE sql AS $$
  SELECT ARRAY(SELECT '20000000-0000-4000-8000-00000000' || p_work || lpad(e, 2, '0') FROM unnest(string_to_array(p_episodes, ' ')) e)::text
$$;
CREATE FUNCTION pg_temp.cycle(p_room text, p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT id::text FROM public.collective_cycles
  WHERE room_id = ('40000000-0000-4000-8000-0000000000' || p_room)::uuid AND work_id = ('10000000-0000-4000-8000-0000000000' || p_work)::uuid
  ORDER BY cycle_number DESC LIMIT 1
$$;
-- Shorter answers: the message of a refusal, or "ok".
CREATE FUNCTION pg_temp.ok(p_answer jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(p_answer) = 'array' THEN 'ok' ELSE p_answer ->> 'message' END
$$;
-- An evening of the room, confirmed by its creator.
CREATE FUNCTION pg_temp.evening(p_room text, p_work text, p_episodes text, p_there text, p_resume integer) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.ok(pg_temp.as_((SELECT right(creator_id::text, 2) FROM public.rooms WHERE name = upper(left(p_room, 1))),
    'SELECT * FROM public.confirm_watch_session(%L, %L, %L, %L, %L, %L, %L)', '40000000-0000-4000-8000-0000000000' || p_room,
    '10000000-0000-4000-8000-0000000000' || p_work, pg_temp.cycle(p_room, p_work), gen_random_uuid()::text, pg_temp.eps(p_work, p_episodes),
    ARRAY(SELECT '50000000-0000-4000-8000-00000000' || p_room || w FROM unnest(string_to_array(p_there, ' ')) w)::text, p_resume::text))
$$;
CREATE FUNCTION pg_temp.propose(p_who text, p_room text, p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.ok(pg_temp.as_(p_who, 'SELECT * FROM public.propose_title(%L, %L)',
    '40000000-0000-4000-8000-0000000000' || p_room, '10000000-0000-4000-8000-0000000000' || p_work))
$$;
CREATE FUNCTION pg_temp.entry(p_room text, p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT id::text FROM public.playlist_entries WHERE ended_at IS NULL
    AND room_id = ('40000000-0000-4000-8000-0000000000' || p_room)::uuid AND work_id = ('10000000-0000-4000-8000-0000000000' || p_work)::uuid
$$;
CREATE FUNCTION pg_temp.start(p_who text, p_room text, p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.ok(pg_temp.as_(p_who, 'SELECT * FROM public.start_title(%L, %L)', '40000000-0000-4000-8000-0000000000' || p_room, pg_temp.entry(p_room, p_work)))
$$;

-- Everything the page of a room reads, as one person sees it.
CREATE FUNCTION pg_temp.page(p_who text, p_room text) RETURNS text LANGUAGE sql AS $$
  WITH a(o, what, r) AS (
    SELECT 1, 'members', pg_temp.as_(p_who, 'SELECT * FROM public.list_room_members(%L)', '40000000-0000-4000-8000-0000000000' || p_room)
    UNION ALL SELECT 2, 'playlist', pg_temp.as_(p_who, 'SELECT * FROM public.list_playlist(%L)', '40000000-0000-4000-8000-0000000000' || p_room)
    UNION ALL SELECT 3, 'title', pg_temp.as_(p_who, 'SELECT * FROM public.get_current_title(%L)', '40000000-0000-4000-8000-0000000000' || p_room)
    UNION ALL SELECT 4, 'progress', pg_temp.as_(p_who, 'SELECT * FROM public.get_cycle_progress(%L)', pg_temp.cycle(p_room, 'a1'))
    UNION ALL SELECT 5, 'resume', pg_temp.as_(p_who, 'SELECT public.get_cycle_resume(%L) AS resume', pg_temp.cycle(p_room, 'a1'))
    UNION ALL SELECT 6, 'sessions', pg_temp.as_(p_who, 'SELECT * FROM public.list_room_sessions(%L, NULL)', '40000000-0000-4000-8000-0000000000' || p_room)
  )
  SELECT string_agg(what || ': ' || CASE WHEN jsonb_typeof(r) = 'object' THEN r ->> 'message' ELSE COALESCE((
    SELECT string_agg(concat_ws(' ', x ->> 'display_name', right(x ->> 'work_id', 2), x ->> 'proposer_display_name', x ->> 'resume_ordinal', x ->> 'resume',
      CASE WHEN x ? 'covered_episode_ids' THEN jsonb_array_length(x -> 'covered_episode_ids') || '+' || jsonb_array_length(x -> 'outstanding_episode_ids') END,
      translate(x ->> 'episode_ordinals', '[] ', ''), translate(x ->> 'other_attendee_names', '[]" ', '')), ', ' ORDER BY n)
    FROM jsonb_array_elements(r) WITH ORDINALITY y(x, n)), '-') END, ' | ' ORDER BY o)
  FROM a
$$;

-- The same title in both, at different episodes, and one waiting title each.
SELECT pg_temp.propose('e1', 'a0', 'a1'), pg_temp.propose('e2', 'a0', 'a2'), pg_temp.start('e1', 'a0', 'a1') \gset
SELECT pg_temp.propose('e4', 'b0', 'a1'), pg_temp.propose('e5', 'b0', 'a3'), pg_temp.start('e4', 'b0', 'a1') \gset
SELECT pg_temp.evening('a0', 'a1', '1 2 3 4 5', 'e1 e3', 1), pg_temp.evening('b0', 'a1', '1 2', 'e4 e3', 1) \gset

SELECT is(
  pg_temp.page('e3', 'a0'),
  'members: Lina, Noah, Phil | playlist: a2 Noah | title: a1 Lina 6 | progress: Lina 5+0, Noah 0+5, Phil 5+0 | resume: 6 | sessions: a1 1,2,3,4,5 Lina',
  'room A: its people, titles, progress and sessions only'
);
SELECT pg_temp.page('e3', 'b0') AS b \gset
SELECT is(
  :'b'::text,
  'members: Phil, Zoe, Sami | playlist: a3 Sami | title: a1 Zoe 3 | progress: Phil 2+0, Zoe 2+0, Sami 0+2 | resume: 3 | sessions: a1 1,2 Zoe',
  'room B, by the same person: its own only'
);

SELECT pg_temp.evening('a0', 'a1', '6 7', 'e1 e3', 6) \gset
SELECT is(
  ARRAY[pg_temp.page('e3', 'a0'), pg_temp.page('e3', 'b0')],
  ARRAY['members: Lina, Noah, Phil | playlist: a2 Noah | title: a1 Lina 8 | progress: Lina 7+0, Noah 0+7, Phil 7+0 | resume: 8 | sessions: a1 6,7 Lina, a1 1,2,3,4,5 Lina', :'b'],
  'a session in A moves A, and nothing in B, not even for the one who is in both'
);

-- Phil may do all of this in each room, but not with the other room's entries.
SELECT is(
  ARRAY[
    pg_temp.as_('e3', 'SELECT public.move_title(%L, %L, NULL)', '40000000-0000-4000-8000-0000000000b0', pg_temp.entry('a0', 'a2')) ->> 'message',
    pg_temp.as_('e3', 'SELECT * FROM public.start_title(%L, %L)', '40000000-0000-4000-8000-0000000000b0', pg_temp.entry('a0', 'a2')) ->> 'message',
    pg_temp.as_('e3', 'SELECT public.withdraw_title(%L, %L) AS done', '40000000-0000-4000-8000-0000000000b0', pg_temp.entry('a0', 'a2')) #>> '{0,done}',
    pg_temp.page('e3', 'b0'), split_part(pg_temp.page('e3', 'a0'), ' | ', 2)
  ],
  ARRAY['proposal_unavailable', 'proposal_unavailable', 'false', :'b', 'playlist: a2 Noah'],
  'an entry of A given with room B: refused, and nothing moves in either'
);

-- The same refusal for every read of a room's page.
SELECT 'members: room_unavailable | playlist: room_unavailable | title: room_unavailable | progress: room_unavailable | resume: room_unavailable | sessions: room_unavailable' AS refused \gset
SELECT is(
  ARRAY[pg_temp.page('e5', 'b0'), pg_temp.page('e5', 'a0')], ARRAY[replace(:'b', 'a1 1,2 Zoe', 'a1 1,2 Phil,Zoe'), :'refused'],
  'someone of B only reads nothing of A, though they share B with Phil'
);

SELECT pg_temp.as_('e1', 'SELECT * FROM public.remove_member(%L, %L)', '40000000-0000-4000-8000-0000000000a0', '50000000-0000-4000-8000-00000000a0e3') AS removed \gset
SELECT is(ARRAY[pg_temp.page('e3', 'a0'), pg_temp.page('e3', 'b0')], ARRAY[:'refused', :'b'], 'removed from A: all of A is refused, and B answers as before');

SELECT * FROM finish();

ROLLBACK;
