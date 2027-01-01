-- #52: everything a person can still catch up, as the app calls it.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(36);

-- Lina created rooms A and C, Phil created room B. Mia never attends anything. Zoe is in
-- no room. Ann signed in anonymously, and is a member of room A on purpose.
INSERT INTO auth.users (id, email, raw_user_meta_data)
SELECT ('00000000-0000-4000-8000-0000000000' || who)::uuid, CASE WHEN who <> 'e6' THEN who || '-gap@example.test' END, jsonb_build_object('display_name', name)
FROM (VALUES ('e1', 'Lina'), ('e2', 'Noah'), ('e3', 'Phil'), ('e4', 'Zoe'), ('e5', 'Mia'), ('e6', 'Ann')) p(who, name);

-- Runs one statement as a person, or without a session when the ID is NULL.
-- Returns the rows, or the whole error as the API would give it.
CREATE FUNCTION pg_temp.run_as(p_person uuid, p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_rows jsonb;
  v_code text; v_message text; v_detail text; v_hint text;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN p_person IS NULL THEN '' ELSE
    jsonb_build_object('sub', p_person, 'role', 'authenticated', 'is_anonymous', p_person = '00000000-0000-4000-8000-0000000000e6')::text END, true);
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
  ('40000000-0000-4000-8000-0000000000b0', 'B', '00000000-0000-4000-8000-0000000000e3'),
  ('40000000-0000-4000-8000-0000000000c0', 'C', '00000000-0000-4000-8000-0000000000e1');
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at)
SELECT ('50000000-0000-4000-8000-00000000' || m.room || m.who)::uuid, ('40000000-0000-4000-8000-0000000000' || m.room)::uuid,
  ('00000000-0000-4000-8000-0000000000' || m.who)::uuid, m.role, m.name, '2026-01-01'
FROM (VALUES ('a0', 'e1', 'creator', 'Lina'), ('a0', 'e2', 'member', 'Noah'), ('a0', 'e3', 'member', 'Phil'), ('a0', 'e5', 'member', 'Mia'),
  ('a0', 'e6', 'member', 'Ann'), ('b0', 'e3', 'creator', 'Phil'), ('b0', 'e2', 'member', 'Noah'), ('c0', 'e1', 'creator', 'Lina')) m(room, who, role, name);

-- a1: 12 episodes and a special (99). a2: a film.
INSERT INTO public.works (id, kind, title, airing) VALUES
  ('10000000-0000-4000-8000-0000000000a1', 'series', 'a1', false), ('10000000-0000-4000-8000-0000000000a2', 'film', 'a2', NULL);
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
SELECT ('20000000-0000-4000-8000-00000000a1' || lpad(n::text, 2, '0'))::uuid, '10000000-0000-4000-8000-0000000000a1', 'regular', 1, n, n FROM generate_series(1, 12) n
UNION ALL VALUES ('20000000-0000-4000-8000-00000000a199'::uuid, '10000000-0000-4000-8000-0000000000a1'::uuid, 'special', 0, 1, NULL),
  ('20000000-0000-4000-8000-00000000a201', '10000000-0000-4000-8000-0000000000a2', 'film', NULL, NULL, 1);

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
CREATE FUNCTION pg_temp.alone(p_who text, p_work text, p_episodes text, p_cycle text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.ok(pg_temp.as_(p_who, 'SELECT * FROM public.record_solo_viewing(%L, %L, %L, %L)',
    '10000000-0000-4000-8000-0000000000' || p_work, pg_temp.eps(p_work, p_episodes), gen_random_uuid()::text, p_cycle))
$$;
-- An evening of a room, confirmed by its creator, from where the room is now.
CREATE FUNCTION pg_temp.evening(p_room text, p_work text, p_episodes text, p_there text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.ok(pg_temp.as_((SELECT right(creator_id::text, 2) FROM public.rooms WHERE right(id::text, 2) = p_room),
    'SELECT * FROM public.confirm_watch_session(%L, %L, %L, %L, %L, %L, %L)', '40000000-0000-4000-8000-0000000000' || p_room,
    '10000000-0000-4000-8000-0000000000' || p_work, pg_temp.cycle(p_room, p_work), gen_random_uuid()::text, pg_temp.eps(p_work, p_episodes),
    ARRAY(SELECT m.id FROM public.memberships m WHERE right(m.room_id::text, 2) = p_room AND m.ended_at IS NULL
      AND right(m.member_id::text, 2) = ANY (string_to_array(p_there, ' ')))::text,
    (SELECT CASE WHEN h.last = h.total THEN 0 ELSE h.last + 1 END FROM (
      SELECT (SELECT max(ordinal) FROM public.episodes WHERE right(work_id::text, 2) = p_work) AS total, COALESCE((
        SELECT max(e.ordinal) FROM public.watch_sessions s JOIN public.watch_session_episodes se ON se.session_id = s.id JOIN public.episodes e ON e.id = se.episode_id
        WHERE s.cycle_id = pg_temp.cycle(p_room, p_work)::uuid), 0) AS last) h)::text))
$$;
CREATE FUNCTION pg_temp.entry(p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT id::text FROM public.playlist_entries WHERE ended_at IS NULL AND right(work_id::text, 2) = p_work
$$;
-- What a person reads, in short: room, title, episodes.
CREATE FUNCTION pg_temp.gaps(p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN r ? 'code' THEN r ->> 'message' ELSE COALESCE((
    SELECT string_agg(concat_ws(' ', upper(substr(right(c ->> 'room_id', 2), 1, 1)), right(c ->> 'work_id', 2), translate(c ->> 'episode_ordinals', '[] ', '')), ' | ' ORDER BY n)
    FROM jsonb_array_elements(r) WITH ORDINALITY x(c, n)), '-') END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.list_catch_ups()') r
$$;
-- Sends every row back as it was read, and nothing else. Returns the answers.
CREATE FUNCTION pg_temp.catch_up_all(p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg(DISTINCT pg_temp.ok(pg_temp.as_(p_who, 'SELECT * FROM public.record_solo_viewing(%L, %L, %L, %L)',
    c ->> 'work_id', ARRAY(SELECT jsonb_array_elements_text(c -> 'episode_ids'))::text, gen_random_uuid()::text, c ->> 'cycle_id')), ', '), 'nothing sent')
  FROM jsonb_array_elements(pg_temp.as_(p_who, 'SELECT * FROM public.list_catch_ups()')) c
$$;
-- The room goes on to another viewing of a title, finished or not.
CREATE FUNCTION pg_temp.again(p_room text, p_work text, p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN public.start_next_cycle(('40000000-0000-4000-8000-0000000000' || p_room)::uuid, ('10000000-0000-4000-8000-0000000000' || p_work)::uuid,
    ('00000000-0000-4000-8000-0000000000' || p_who)::uuid) IS NOT NULL THEN 'ok' END
$$;
-- The room as Lina sees it: where it resumes, and its past sessions.
CREATE FUNCTION pg_temp.room_a() RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.as_('e1', 'SELECT public.get_cycle_resume(%L) AS resume', pg_temp.cycle('a0', 'a1'))::text
    || pg_temp.as_('e1', 'SELECT * FROM public.list_room_sessions(''40000000-0000-4000-8000-0000000000a0'', NULL)')::text
$$;

-- ---------------------------------------------------------------------------
-- 1. The steps of #1
-- ---------------------------------------------------------------------------

SELECT is(ARRAY[pg_temp.gaps('e3'), pg_temp.gaps('e4')], ARRAY['-', '-'], 'nothing watched, or in no room: nothing to catch up');
SELECT is(
  ARRAY[pg_temp.ok(pg_temp.as_('e1', 'SELECT * FROM public.propose_title(''40000000-0000-4000-8000-0000000000a0'', ''10000000-0000-4000-8000-0000000000a1'')')),
    pg_temp.ok(pg_temp.as_('e1', 'SELECT * FROM public.start_title(''40000000-0000-4000-8000-0000000000a0'', %L)', pg_temp.entry('a1'))),
    pg_temp.evening('a0', 'a1', '1 2 3 4 5', 'e1 e2 e3'), pg_temp.gaps('e3')],
  ARRAY['ok', 'ok', 'ok', '-'], 'S3: he was there'
);
SELECT is(ARRAY[pg_temp.evening('a0', 'a1', '6 7 8 9', 'e1 e2'), pg_temp.gaps('e3')], ARRAY['ok', 'A a1 6,7,8,9'], 'S4: the room watches 6-9 without him');
SELECT is(ARRAY[pg_temp.gaps('e1'), pg_temp.gaps('e2'), pg_temp.gaps('e5')], ARRAY['-', '-', 'A a1 1,2,3,4,5,6,7,8,9'], 'each person reads their own gap, and nobody else''s');
SELECT is(ARRAY[pg_temp.evening('a0', 'a1', '10', 'e1 e2 e3'), pg_temp.gaps('e3')], ARRAY['ok', 'A a1 6,7,8,9'], 'S5: being there for 10 closes nothing');
SELECT is(
  ARRAY[pg_temp.alone('e3', 'a1', '1 2 3 4 5 6 7 8 9 10 11 12'), pg_temp.evening('b0', 'a1', '6 7 8 9', 'e3'), pg_temp.gaps('e3')],
  ARRAY['ok', 'ok', 'A a1 6,7,8,9'], 'S7: seen for himself or in another room, it is still to catch up here'
);
SELECT pg_temp.room_a() AS before \gset
SELECT is(ARRAY[pg_temp.alone('e3', 'a1', '6 7', pg_temp.cycle('a0', 'a1')), pg_temp.gaps('e3')], ARRAY['ok', 'A a1 8,9'], 'S6: 6 and 7 caught up, 8 and 9 are left');
SELECT is(pg_temp.room_a(), :'before', 'a catch-up moves neither the resume point nor the past sessions');
SELECT is(
  (SELECT c -> 'missed_ordinals' FROM jsonb_array_elements(pg_temp.as_('e3', 'SELECT * FROM public.list_resumes()')) c WHERE right(c ->> 'room_id', 2) = 'a0'),
  pg_temp.as_('e3', 'SELECT * FROM public.list_catch_ups()') -> 0 -> 'episode_ordinals', 'Home says the same of the title in progress'
);

-- ---------------------------------------------------------------------------
-- 2. Gaps in several pieces
-- ---------------------------------------------------------------------------

-- One new viewing of room D per story, told in steps: - an evening without Phil, + with him,
-- ~ what he catches up. Returns what is left, then archives the room.
CREATE FUNCTION pg_temp.story(p_steps text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  v_step text; v_answer text; v_left text;
BEGIN
  INSERT INTO public.rooms (id, name, creator_id) VALUES ('40000000-0000-4000-8000-0000000000d0', 'D', '00000000-0000-4000-8000-0000000000e2')
  ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.memberships (room_id, member_id, role, display_name_snapshot)
  SELECT '40000000-0000-4000-8000-0000000000d0', ('00000000-0000-4000-8000-0000000000' || w)::uuid, r, w FROM (VALUES ('e2', 'creator'), ('e3', 'member')) m(w, r)
  WHERE NOT EXISTS (SELECT 1 FROM public.memberships WHERE room_id = '40000000-0000-4000-8000-0000000000d0');
  UPDATE public.rooms SET archived_at = NULL WHERE name = 'D';
  IF pg_temp.cycle('d0', 'a1') IS NOT NULL THEN
    PERFORM public.start_next_cycle('40000000-0000-4000-8000-0000000000d0', '10000000-0000-4000-8000-0000000000a1', '00000000-0000-4000-8000-0000000000e2');
  END IF;
  FOREACH v_step IN ARRAY string_to_array(p_steps, '|') LOOP
    v_answer := CASE left(v_step, 1)
      WHEN '~' THEN pg_temp.alone('e3', 'a1', substr(v_step, 2), pg_temp.cycle('d0', 'a1'))
      ELSE pg_temp.evening('d0', 'a1', substr(v_step, 2), CASE left(v_step, 1) WHEN '+' THEN 'e2 e3' ELSE 'e2' END) END;
    IF v_answer <> 'ok' THEN RETURN v_step || ': ' || v_answer; END IF;
  END LOOP;
  SELECT string_agg(x, '') INTO v_left FROM unnest(string_to_array(pg_temp.gaps('e3'), ' | ')) x WHERE x LIKE 'D %';
  UPDATE public.rooms SET archived_at = clock_timestamp() WHERE name = 'D';
  RETURN COALESCE(replace(v_left, 'D a1 ', ''), '-');
END;
$$;
SELECT is(pg_temp.story(steps), left_, what) FROM (VALUES
  (1, '-1 2 3|-5|-7 8|~1 3 7', '2,5,8', 'three evenings missed, one episode left of each'),
  (2, '-1|-3|-5|+2 4 6', '1,3,5', 'every other episode'),
  (3, '-6 7 8|+7', '6,8', 'the middle one watched again with him'),
  (4, '-1 2|-2 3|~2', '1,3', 'the same episode in two evenings is caught up once'),
  (5, '-12|-4|+1 2', '4,12', 'in the order of the episodes, not of the evenings'),
  (6, '-4|~4|-4', '-', 'caught up, then watched again without him: nothing comes back'),
  (7, '-5|~99', '5', 'a special closes nothing'),
  (8, '-1 2 3 4 5 6 7 8 9 10 11 12|~2 4 6 8 10 12', '1,3,5,7,9,11', 'six pieces')
) s(n, steps, left_, what) ORDER BY n;
SELECT is(pg_temp.gaps('e3'), 'A a1 8,9', 'an archived room is not in the list');

-- ---------------------------------------------------------------------------
-- 3. What is shown can be recorded
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.evening('a0', 'a2', '1', 'e1'), pg_temp.gaps('e3'), pg_temp.evening('a0', 'a1', '11 12', 'e1 e2'), pg_temp.gaps('e3')],
  ARRAY['ok', 'A a2 1 | A a1 8,9', 'ok', 'A a1 8,9,11,12 | A a2 1'], 'the latest evening first'
);
SELECT is(
  ARRAY[pg_temp.ok(pg_temp.as_('e1', 'SELECT public.stop_title(''40000000-0000-4000-8000-0000000000a0'', %L, true)', pg_temp.entry('a1'))),
    pg_temp.ok(pg_temp.as_('e2', 'SELECT * FROM public.propose_title(''40000000-0000-4000-8000-0000000000a0'', ''10000000-0000-4000-8000-0000000000a2'')')),
    pg_temp.ok(pg_temp.as_('e2', 'SELECT public.withdraw_title(''40000000-0000-4000-8000-0000000000a0'', %L)', pg_temp.entry('a2'))),
    COALESCE(pg_temp.entry('a1'), pg_temp.entry('a2'), 'none'), pg_temp.gaps('e3')],
  ARRAY['ok', 'ok', 'ok', 'none', 'A a1 8,9,11,12 | A a2 1'], 'a title finished and ended, and one taken out of the playlist, are still to catch up'
);
UPDATE public.works SET title = '?', airing = NULL WHERE right(id::text, 2) = 'a1';
SELECT is(pg_temp.gaps('e3'), 'A a1 8,9,11,12 | A a2 1', 'a title purged from the catalog keeps its gap and its numbers');
SELECT is(ARRAY[pg_temp.catch_up_all('e3'), pg_temp.gaps('e3'), pg_temp.catch_up_all('e3')], ARRAY['ok', '-', 'nothing sent'], 'every row sent back as it was read is accepted, and leaves the list');
SELECT is(
  ARRAY[pg_temp.gaps('e5'), pg_temp.catch_up_all('e5'), pg_temp.gaps('e5')], ARRAY['A a1 1,2,3,4,5,6,7,8,9,10,11,12 | A a2 1', 'ok', '-'], 'the same for someone who never attended'
);

-- ---------------------------------------------------------------------------
-- 4. Since when, and until when
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.evening('c0', 'a1', '1 2', 'e1'),
    pg_temp.gaps('e3')], ARRAY['ok', '-'], 'before he joins room C'
);
INSERT INTO public.memberships (id, room_id, member_id, display_name_snapshot)
VALUES ('50000000-0000-4000-8000-00000000c0e3', '40000000-0000-4000-8000-0000000000c0', '00000000-0000-4000-8000-0000000000e3', 'Phil');
SELECT is(ARRAY[pg_temp.gaps('e3'), pg_temp.evening('c0', 'a1', '3 4', 'e1'), pg_temp.gaps('e3')], ARRAY['-', 'ok', 'C a1 3,4'], 'nothing from before he joined, everything after');
SELECT is(
  ARRAY[pg_temp.ok(pg_temp.as_('e1', 'SELECT * FROM public.remove_member(''40000000-0000-4000-8000-0000000000c0'', ''50000000-0000-4000-8000-00000000c0e3'')')), pg_temp.gaps('e3')],
  ARRAY['ok', '-'], 'removed: nothing of that room'
);
INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('40000000-0000-4000-8000-0000000000c0', '00000000-0000-4000-8000-0000000000e3', 'Phil');
SELECT is(ARRAY[pg_temp.gaps('e3'), pg_temp.evening('c0', 'a1', '5', 'e1'), pg_temp.gaps('e3')], ARRAY['-', 'ok', 'C a1 5'], 'let in again: only what came since');
SELECT is(
  ARRAY[pg_temp.again('c0', 'a1', 'e1'), pg_temp.gaps('e3'),
    pg_temp.evening('c0', 'a1', '1', 'e1'), pg_temp.gaps('e3')],
  ARRAY['ok', '-', 'ok', 'C a1 1'], 'the room watches it again: the old gap leaves for good, the new one starts from nothing'
);

-- ---------------------------------------------------------------------------
-- 5. Who, and equal dates
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.gaps('e4'), pg_temp.gaps('e6'), pg_temp.run_as(NULL, 'SELECT * FROM public.list_catch_ups()') ->> 'message'],
  ARRAY['-', 'not_authenticated', 'permission denied for function list_catch_ups'], 'someone outside, an anonymous sign-in who is a member on purpose, and nobody signed in'
);
SELECT is(
  ARRAY[pg_temp.evening('c0', 'a2', '1', 'e1'), pg_temp.evening('a0', 'a2', '1', 'e1'), pg_temp.again('a0', 'a2', 'e1'),
    pg_temp.evening('a0', 'a2', '1', 'e1'), pg_temp.gaps('e3')],
  ARRAY['ok', 'ok', 'ok', 'ok', 'A a2 1 | C a2 1 | C a1 1'], 'three rows, by date'
);
UPDATE public.watch_sessions SET confirmed_at = '2100-01-01';
SELECT is(pg_temp.gaps('e3'), 'A a2 1 | C a1 1 | C a2 1', 'on the same date: by room, then by title');

-- ---------------------------------------------------------------------------
-- 6. Generated histories, against a calculation of its own
-- ---------------------------------------------------------------------------

UPDATE public.rooms SET archived_at = clock_timestamp();
-- 300 rooms of Noah, eight random steps each, through the operations of the app. The
-- seed is fixed: the histories are the same at every run.
CREATE FUNCTION pg_temp.histories(p_rooms integer) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  v_room uuid; v_mine uuid; v_dice double precision; v_episodes uuid[]; v_cycle uuid; v_last integer; v_answer jsonb; v_refused text := '';
  v_work constant uuid := '10000000-0000-4000-8000-0000000000a1';
BEGIN
  PERFORM setseed(0.52);
  FOR i IN 1..p_rooms LOOP
    v_room := ('41000000-0000-4000-8000-' || lpad(i::text, 12, '0'))::uuid;
    v_mine := NULL;
    INSERT INTO public.rooms (id, name, creator_id) VALUES (v_room, 'H', '00000000-0000-4000-8000-0000000000e2');
    INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot) VALUES (v_room, v_room, '00000000-0000-4000-8000-0000000000e2', 'creator', 'Noah');
    FOR step IN 1..8 LOOP
      -- Phil is there from the start in half of the rooms, from the third step in the others.
      IF v_mine IS NULL AND (i % 2 = 0 OR step >= 3) THEN
        INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES (v_room, '00000000-0000-4000-8000-0000000000e3', 'Phil') RETURNING id INTO v_mine;
      END IF;
      SELECT id INTO v_cycle FROM public.collective_cycles WHERE room_id = v_room AND closed_at IS NULL;
      v_dice := random();
      v_episodes := ARRAY(SELECT id FROM (SELECT id, ordinal, random() AS r FROM public.episodes WHERE work_id = v_work AND ordinal IS NOT NULL ORDER BY ordinal) e WHERE r < 0.3 OR ordinal = 1 + step);
      IF v_dice < 0.6 OR v_cycle IS NULL OR v_mine IS NULL THEN
        SELECT COALESCE(max(e.ordinal), 0) INTO v_last FROM public.watch_sessions s JOIN public.watch_session_episodes se ON se.session_id = s.id JOIN public.episodes e ON e.id = se.episode_id
        WHERE s.cycle_id = v_cycle;
        v_answer := pg_temp.as_('e2', 'SELECT * FROM public.confirm_watch_session(%L, %L, %L, %L, %L, %L, %L)', v_room::text, v_work::text, v_cycle::text, gen_random_uuid()::text,
          v_episodes::text, (CASE WHEN random() < 0.35 AND v_mine IS NOT NULL THEN ARRAY[v_room, v_mine] ELSE ARRAY[v_room] END)::text, (CASE WHEN v_last = 12 THEN 0 ELSE v_last + 1 END)::text);
      ELSIF v_dice < 0.85 THEN
        -- One in three is not attached to the room.
        v_answer := pg_temp.as_('e3', 'SELECT * FROM public.record_solo_viewing(%L, %L, %L, %L)', v_work::text, v_episodes::text, gen_random_uuid()::text,
          CASE WHEN random() < 0.67 THEN v_cycle::text END);
      ELSIF v_dice < 0.93 THEN
        v_answer := pg_temp.as_('e2', 'SELECT * FROM public.remove_member(%L, %L)', v_room::text, v_mine::text);
        v_mine := NULL;
      ELSE
        v_answer := to_jsonb(public.start_next_cycle(v_room, v_work, '00000000-0000-4000-8000-0000000000e2'));
      END IF;
      IF v_answer ? 'code' THEN v_refused := v_refused || (v_answer ->> 'message') || '; '; END IF;
    END LOOP;
  END LOOP;
  RETURN v_refused;
END;
$$;
SELECT is(pg_temp.histories(300), '', '300 histories, seed 0.52: every step was accepted');
-- The database may have counted these tables while they were empty: the calculation below
-- then takes minutes instead of milliseconds.
ANALYZE public.episodes, public.memberships, public.collective_cycles, public.watch_sessions, public.watch_session_episodes,
  public.watch_session_attendees, public.viewings, public.viewing_episode_coverage;
-- From the tables only: the numbers of the evenings since he joined, less those of the
-- evenings he attended, less those he recorded for that room.
CREATE TEMP TABLE expected AS
SELECT cc.room_id, ARRAY(
  (SELECT e.ordinal FROM public.watch_sessions s JOIN public.watch_session_episodes se ON se.session_id = s.id JOIN public.episodes e ON e.id = se.episode_id
    WHERE s.cycle_id = cc.id AND s.confirmed_at >= m.started_at)
  EXCEPT
  (SELECT e.ordinal FROM public.watch_session_attendees a JOIN public.watch_sessions s ON s.id = a.session_id JOIN public.watch_session_episodes se ON se.session_id = s.id
    JOIN public.episodes e ON e.id = se.episode_id WHERE a.membership_id = m.id AND s.cycle_id = cc.id)
  EXCEPT
  (SELECT e.ordinal FROM public.viewing_episode_coverage c JOIN public.viewings alone ON alone.id = c.viewing_id JOIN public.viewings target ON target.id = alone.catch_up_target_viewing_id
    JOIN public.episodes e ON e.id = c.episode_id WHERE target.membership_id = m.id AND target.cycle_id = cc.id)
  ORDER BY 1
) AS ordinals
FROM public.collective_cycles cc JOIN public.memberships m ON m.room_id = cc.room_id
WHERE cc.closed_at IS NULL AND m.ended_at IS NULL AND right(m.member_id::text, 2) = 'e3' AND cc.room_id::text LIKE '41%';
SELECT is(
  (SELECT jsonb_object_agg(c ->> 'room_id', c -> 'episode_ordinals') FROM jsonb_array_elements(pg_temp.as_('e3', 'SELECT * FROM public.list_catch_ups()')) c),
  (SELECT jsonb_object_agg(room_id, to_jsonb(ordinals)) FROM expected WHERE cardinality(ordinals) > 0), 'the read and the calculation agree in every room'
);
SELECT is_empty($$
  SELECT c FROM jsonb_array_elements(pg_temp.as_('e3', 'SELECT * FROM public.list_catch_ups()')) c
  WHERE c -> 'episode_ordinals' IS DISTINCT FROM (
    SELECT jsonb_agg(e.ordinal ORDER BY i.place) FROM jsonb_array_elements_text(c -> 'episode_ids') WITH ORDINALITY i(id, place) JOIN public.episodes e ON e.id = i.id::uuid)
$$, 'in every row, each number is the one of the episode at the same place');
SELECT cmp_ok(
  (SELECT count(*)::integer FROM expected x WHERE (SELECT count(*) FROM unnest(x.ordinals) o WHERE NOT (o - 1 = ANY (x.ordinals))) >= 3), '>=', 30, 'at least 30 of them have three pieces or more'
);
SELECT diag(format('Histories: seed 0.52, 300 rooms, %s with a gap, %s in three pieces or more.', count(*) FILTER (WHERE cardinality(ordinals) > 0),
  count(*) FILTER (WHERE (SELECT count(*) FROM unnest(ordinals) o WHERE NOT (o - 1 = ANY (ordinals))) >= 3))) FROM expected;
SELECT is(ARRAY[pg_temp.catch_up_all('e3'), pg_temp.gaps('e3')], ARRAY['ok', '-'], 'and every one of these rows can be recorded, then leaves the list');

SELECT * FROM finish();

ROLLBACK;
