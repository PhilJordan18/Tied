-- #46: confirm a watch session, as the app calls it.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(40);

-- Lina created room A; Noah and Phil are members. Omar created room B. Zoe is in
-- no room. Ann signed in anonymously, and is a member of room B on purpose.
INSERT INTO auth.users (id, email, raw_user_meta_data)
VALUES
  ('00000000-0000-4000-8000-000000000071', 'c-lina@example.test', '{"display_name":"Lina"}'),
  ('00000000-0000-4000-8000-000000000072', 'c-noah@example.test', '{"display_name":"Noah"}'),
  ('00000000-0000-4000-8000-000000000073', 'c-phil@example.test', '{"display_name":"Phil"}'),
  ('00000000-0000-4000-8000-000000000074', 'c-zoe@example.test', '{"display_name":"Zoe"}'),
  ('00000000-0000-4000-8000-000000000075', 'c-omar@example.test', '{"display_name":"Omar"}'),
  ('00000000-0000-4000-8000-000000000076', NULL, '{"display_name":"Ann"}');

-- Runs one statement as a person, or without a session when the ID is NULL.
-- Returns the rows, or the whole error as the API would give it.
CREATE FUNCTION pg_temp.run_as(p_person uuid, p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_rows jsonb;
  v_code text; v_message text; v_detail text; v_hint text;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN p_person IS NULL THEN '' ELSE
    jsonb_build_object('sub', p_person, 'role', 'authenticated', 'is_anonymous', p_person = '00000000-0000-4000-8000-000000000076')::text END, true);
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

INSERT INTO public.rooms (id, name, creator_id) VALUES
  ('40000000-0000-4000-8000-000000000071', 'Room A', '00000000-0000-4000-8000-000000000071'),
  ('40000000-0000-4000-8000-000000000072', 'Room B', '00000000-0000-4000-8000-000000000075');
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at)
SELECT ('50000000-0000-4000-8000-0000000000' || m.who)::uuid, ('40000000-0000-4000-8000-0000000000' || m.room)::uuid,
  ('00000000-0000-4000-8000-0000000000' || m.who)::uuid, m.role, m.name, m.started_at::timestamptz
FROM (VALUES
  ('71', '71', 'creator', 'Lina', '2026-12-20T18:00:00Z'), ('72', '71', 'member', 'Noah', '2026-12-20T18:01:00Z'),
  ('73', '71', 'member', 'Phil', '2026-12-20T18:02:00Z'), ('75', '72', 'creator', 'Omar', '2026-12-20T18:00:00Z'),
  ('76', '72', 'member', 'Ann', '2026-12-20T18:01:00Z')
) m(who, room, role, name, started_at);

-- A series of 12 episodes with a special (99), a film (90) and another series (80).
INSERT INTO public.works (id, kind, title) VALUES
  ('10000000-0000-4000-8000-000000000071', 'series', 'Series'),
  ('10000000-0000-4000-8000-000000000072', 'film', 'Film'),
  ('10000000-0000-4000-8000-000000000073', 'series', 'Other');
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
SELECT ('20000000-0000-4000-8000-0000000007' || lpad(n::text, 2, '0'))::uuid, '10000000-0000-4000-8000-000000000071', 'regular', 1, n, n
FROM generate_series(1, 12) n
UNION ALL VALUES
  ('20000000-0000-4000-8000-000000000799'::uuid, '10000000-0000-4000-8000-000000000071'::uuid, 'special', 0, 1, NULL),
  ('20000000-0000-4000-8000-000000000790', '10000000-0000-4000-8000-000000000072', 'film', NULL, NULL, 1),
  ('20000000-0000-4000-8000-000000000780', '10000000-0000-4000-8000-000000000073', 'regular', 1, 1, 1);

-- One confirmation in room A. Episodes and people by the last digits of their IDs.
CREATE FUNCTION pg_temp.confirm(
  p_who text, p_work text, p_cycle text, p_key text, p_episodes text, p_people text, p_resume text, p_room text DEFAULT '71'
) RETURNS jsonb LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN r -> 0 ELSE r END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.confirm_watch_session(%L, %L, %L, %L, %L, %L, %L)',
    '40000000-0000-4000-8000-0000000000' || p_room,
    '10000000-0000-4000-8000-0000000000' || p_work, p_cycle, p_key,
    ARRAY(SELECT '20000000-0000-4000-8000-0000000007' || lpad(e, 2, '0') FROM unnest(string_to_array(p_episodes, ' ')) e)::text,
    ARRAY(SELECT '50000000-0000-4000-8000-0000000000' || m FROM unnest(string_to_array(p_people, ' ')) m)::text,
    p_resume) r
$$;
-- What it answered, in short: episodes | names | resume point | new or known.
CREATE FUNCTION pg_temp.short(r jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN r ? 'code' THEN r ->> 'message' ELSE concat_ws(' | ',
    (SELECT string_agg(right(e, 2)::integer::text, ' ' ORDER BY n) FROM jsonb_array_elements_text(r -> 'episode_ids') WITH ORDINALITY t(e, n)),
    (SELECT string_agg(a, ' ' ORDER BY n) FROM jsonb_array_elements_text(r -> 'attendee_names') WITH ORDINALITY t(a, n)),
    COALESCE(r ->> 'resume_ordinal', 'finished'),
    CASE WHEN (r ->> 'already_recorded')::boolean THEN 'known' ELSE 'new' END) END
$$;
-- Every row a confirmation can write.
CREATE FUNCTION pg_temp.written() RETURNS text LANGUAGE sql AS $$
  SELECT format('%s cycles, %s sessions, %s episodes, %s attendees, %s viewings, %s covered',
    (SELECT count(*) FROM public.collective_cycles), (SELECT count(*) FROM public.watch_sessions),
    (SELECT count(*) FROM public.watch_session_episodes), (SELECT count(*) FROM public.watch_session_attendees),
    (SELECT count(*) FROM public.viewings), (SELECT count(*) FROM public.viewing_episode_coverage))
$$;
CREATE FUNCTION pg_temp.numbers(p_ids jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg(right(e, 2)::integer::text, ' ' ORDER BY n), '-') FROM jsonb_array_elements_text(p_ids) WITH ORDINALITY t(e, n)
$$;
-- Everyone's progress in a cycle, as a member reads it: seen / to catch up.
CREATE FUNCTION pg_temp.progress(p_cycle text) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(format('%s: %s / %s', m ->> 'display_name', pg_temp.numbers(m -> 'covered_episode_ids'), pg_temp.numbers(m -> 'outstanding_episode_ids')), ', ' ORDER BY m ->> 'display_name')
  FROM jsonb_array_elements(pg_temp.as_('71', 'SELECT * FROM public.get_cycle_progress(%L)', p_cycle)) m
$$;
CREATE FUNCTION pg_temp.last(p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array'
    THEN COALESCE((SELECT string_agg(right(m ->> 'membership_id', 2), ' ') FROM jsonb_array_elements(r) m), 'nobody') ELSE r ->> 'message' END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.get_last_attendees(%L)', '40000000-0000-4000-8000-000000000071') r
$$;

-- ---------------------------------------------------------------------------
-- 1. The scenario of #1, S1 to S5
-- ---------------------------------------------------------------------------

SELECT is(pg_temp.last('72'), 'nobody', 'before any session, nobody is ticked by default');

-- Noah is not the creator, and nobody started the title.
SELECT pg_temp.confirm('72', '71', NULL, 's1', '1 2 3 4 5', '71 72 73', '1') AS s1 \gset
SELECT :'s1'::jsonb ->> 'cycle_id' AS cycle \gset
SELECT is(pg_temp.short(:'s1'), '1 2 3 4 5 | Lina Noah Phil | 6 | new', 'a member who is not the creator confirms the first evening of a title');
SELECT is(pg_temp.progress(:'cycle'), 'Lina: 1 2 3 4 5 / -, Noah: 1 2 3 4 5 / -, Phil: 1 2 3 4 5 / -', 'S1: Lina, Noah and Phil have 1-5');

SELECT pg_temp.confirm('71', '71', :'cycle', 's2', '9 6 8 7', '72 71', '6') AS s2 \gset
SELECT is(
  (SELECT format('%s session, %s episodes, %s attendees, ', count(DISTINCT s.id), count(DISTINCT e.episode_id), count(DISTINCT a.membership_id))
   FROM public.watch_sessions s
   JOIN public.watch_session_episodes e ON e.session_id = s.id
   JOIN public.watch_session_attendees a ON a.session_id = s.id
   WHERE s.confirmation_key = 's2')
  || (SELECT string_agg(right(v.member_id::text, 2) || ' covers ' || n, ', ' ORDER BY v.member_id) FROM (
    SELECT viewing_id, count(*) AS n FROM public.viewing_episode_coverage
    WHERE source_session_id = (:'s2'::jsonb ->> 'session_id')::uuid GROUP BY viewing_id) c
    JOIN public.viewings v ON v.id = c.viewing_id),
  '1 session, 4 episodes, 2 attendees, 71 covers 4, 72 covers 4',
  'S2: one session for 6-9, one viewing each for Lina and Noah'
);
SELECT is(
  (SELECT count(*) || ' viewing, ' || (SELECT count(*) FROM public.viewing_episode_coverage c WHERE c.viewing_id = min(v.id::text)::uuid) || ' episodes'
   FROM public.viewings v WHERE v.member_id = '00000000-0000-4000-8000-000000000073'),
  '1 viewing, 5 episodes',
  'S2: Phil gets no viewing row and keeps 1-5'
);
SELECT is(
  ARRAY[pg_temp.short(:'s2'), pg_temp.as_('73', 'SELECT public.get_cycle_resume(%L) AS n', :'cycle') -> 0 ->> 'n'],
  ARRAY['6 7 8 9 | Lina Noah | 10 | new', '10'],
  'S3: the room resumes at 10, in the answer and for the absent member'
);
SELECT is(
  pg_temp.progress(:'cycle'),
  'Lina: 1 2 3 4 5 6 7 8 9 / -, Noah: 1 2 3 4 5 6 7 8 9 / -, Phil: 1 2 3 4 5 / 6 7 8 9',
  'S4: Phil has 6-9 to catch up, Lina and Noah nothing'
);
SELECT is(pg_temp.last('73'), '71 72', 'the people of the latest session are ticked by default');

SELECT pg_temp.confirm('71', '71', :'cycle', 's5', '10', '71 72 73', '10') AS s5 \gset
SELECT is(pg_temp.short(:'s5'), '10 | Lina Noah Phil | 11 | new', 'S5: Phil attends 10, the room resumes at 11');
SELECT is(
  pg_temp.progress(:'cycle'),
  'Lina: 1 2 3 4 5 6 7 8 9 10 / -, Noah: 1 2 3 4 5 6 7 8 9 10 / -, Phil: 1 2 3 4 5 10 / 6 7 8 9',
  'S5: Phil still has 6-9 to catch up'
);

-- ---------------------------------------------------------------------------
-- 2. Sent again
-- ---------------------------------------------------------------------------

SELECT pg_temp.written() AS before \gset
SELECT is(
  pg_temp.confirm('71', '71', :'cycle', 's2', '6 7 8 9', '71 72', '6'),
  :'s2'::jsonb || '{"already_recorded": true, "resume_ordinal": 11}',
  'the same key and content return the first session, with the resume point of now'
);
SELECT is(
  pg_temp.confirm('72', '71', NULL, 's1', '1 2 3 4 5', '71 72 73', '1') - 'resume_ordinal',
  :'s1'::jsonb || '{"already_recorded": true}' #- '{resume_ordinal}',
  'a first evening is recognised without a cycle, as it was sent'
);
SELECT is(
  pg_temp.confirm('72', '71', :'cycle', 's1', '1 2 3 4 5', '71 72 73', '11') - 'resume_ordinal',
  :'s1'::jsonb || '{"already_recorded": true}' #- '{resume_ordinal}',
  'and with the cycle learnt since'
);
SELECT is(
  ARRAY[
    pg_temp.confirm('71', '71', :'cycle', 's2', '6 7 8', '71 72', '6'),
    pg_temp.confirm('71', '71', :'cycle', 's2', '6 7 8 9', '71 72 73', '6'),
    pg_temp.confirm('71', '72', NULL, 's2', '6 7 8 9', '71 72', '1')
  ],
  array_fill(jsonb_build_object('code', '23505', 'message', 'confirmation_key_conflict', 'detail', :'s2'::jsonb ->> 'session_id', 'hint', ''), ARRAY[3]),
  'the same key with other episodes, people or title is a conflict that names the saved session'
);
SELECT is(pg_temp.written(), :'before', 'none of these wrote anything');

-- ---------------------------------------------------------------------------
-- 3. The resume point the screen showed
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[
    pg_temp.confirm('72', '71', :'cycle', 'late', '10', '71 72 73', '10'),
    pg_temp.confirm('72', '71', NULL, 'late', '10', '71 72 73', '10'),
    pg_temp.confirm('72', '71', :'cycle', 'late', '10', '71 72 73', '0')
  ],
  array_fill(pg_temp.err('23514', 'room_progress_changed'), ARRAY[3]),
  'someone else confirmed the same evening: nothing is saved, with or without the cycle'
);
SELECT is(
  pg_temp.confirm('72', '71', :'cycle', 'late', '10', '71 72 73', NULL),
  pg_temp.err('22023', 'resume_point_required'),
  'the resume point cannot be left out'
);
SELECT is(pg_temp.written(), :'before', 'nothing was written');
SELECT is(
  pg_temp.short(pg_temp.confirm('72', '71', NULL, 'late', '10', '72', '11')),
  '10 | Noah | 11 | new',
  'the same key can then confirm on purpose, and without a cycle the open one is used'
);
SELECT is(
  ARRAY[
    pg_temp.short(pg_temp.confirm('72', '72', NULL, 'film', '90', '71 72', '1')),
    pg_temp.short(pg_temp.confirm('71', '72', NULL, 'film 2', '90', '71 72', '1')),
    pg_temp.short(pg_temp.confirm('71', '72', NULL, 'film 3', '90', '73', '0'))
  ],
  ARRAY['90 | Lina Noah | finished | new', 'room_progress_changed', '90 | Phil | finished | new'],
  'a film: once confirmed it is finished, and 0 says that the screen knew it'
);

-- ---------------------------------------------------------------------------
-- 4. A failure midway leaves nothing
-- ---------------------------------------------------------------------------

CREATE FUNCTION pg_temp.fail_for_noah() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF (SELECT member_id FROM public.viewings WHERE id = NEW.viewing_id) = '00000000-0000-4000-8000-000000000072' THEN
    RAISE EXCEPTION 'cut';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER cut AFTER INSERT ON public.viewing_episode_coverage FOR EACH ROW EXECUTE FUNCTION pg_temp.fail_for_noah();
SELECT pg_temp.written() AS before \gset
SELECT is(pg_temp.short(pg_temp.confirm('71', '73', NULL, 'cut', '80', '71 72', '1')), 'cut', 'the write fails on the second person');
SELECT is(pg_temp.written(), :'before', 'nothing remains, the new cycle included');
DROP TRIGGER cut ON public.viewing_episode_coverage;
SELECT is(pg_temp.short(pg_temp.confirm('71', '73', NULL, 'cut', '80', '71 72', '1')), '80 | Lina Noah | finished | new', 'the same key then succeeds');

-- ---------------------------------------------------------------------------
-- 5. Who, and what is refused
-- ---------------------------------------------------------------------------

SELECT pg_temp.written() AS before \gset
SELECT is(
  ARRAY[
    pg_temp.confirm('74', '71', :'cycle', 'x', '11', '71', '11'),
    pg_temp.confirm('75', '71', :'cycle', 'x', '11', '71', '11'),
    pg_temp.confirm('74', '71', :'cycle', 's2', '6 7 8 9', '71 72', '6'),
    pg_temp.confirm('74', '79', NULL, NULL, '', '', NULL),
    pg_temp.confirm('71', '71', :'cycle', 'x', '11', '71', '11', '79'),
    pg_temp.confirm('71', '72', :'cycle', 'x', '90', '71', '0'),
    pg_temp.confirm('71', '71', gen_random_uuid()::text, 'x', '11', '71', '11'),
    pg_temp.confirm('75', '71', :'cycle', 'x', '1', '75', '1', '72')
  ],
  array_fill(pg_temp.err('42501', 'room_unavailable'), ARRAY[8]),
  'outsider, replay by an outsider, unknown room, and cycle of another title, unknown or of another room get one answer'
);
SELECT is(pg_temp.confirm('76', '71', NULL, 'x', '1', '76', '1', '72'), pg_temp.err('42501', 'not_authenticated'), 'an anonymous sign-in is refused, even for a member');
SELECT is(
  (SELECT count(*)::integer FROM unnest(ARRAY[
    pg_temp.run_as(NULL, $q$ SELECT * FROM public.confirm_watch_session(NULL, NULL, NULL, 'x', '{}', '{}', 1) $q$),
    pg_temp.run_as(NULL, $q$ SELECT * FROM public.get_last_attendees(NULL) $q$)
  ]) r WHERE r ->> 'message' LIKE 'permission denied for function %'),
  2,
  'without a session neither function can be called'
);
SELECT is(
  ARRAY(SELECT p.oid::regprocedure::text FROM pg_catalog.pg_proc p WHERE p.proname = 'confirm_watch_session'),
  ARRAY['confirm_watch_session(uuid,uuid,uuid,text,uuid[],uuid[],integer)'],
  'only one version is left: none skips the resume point or takes a caller ID'
);
SELECT is(
  ARRAY[
    pg_temp.confirm('71', '71', :'cycle', NULL, '11', '71', '11'),
    pg_temp.confirm('71', '71', :'cycle', '  ', '11', '71', '11'),
    pg_temp.confirm('71', '71', :'cycle', repeat('k', 201), '11', '71', '11'),
    pg_temp.confirm('71', '79', NULL, 'x', '11', '71', '1')
  ],
  ARRAY[pg_temp.err('22023', 'confirmation_key_required'), pg_temp.err('22023', 'confirmation_key_required'), pg_temp.err('22023', 'confirmation_key_too_long'), pg_temp.err('22023', 'work_unavailable')],
  'a key is required, up to 200 characters, and so is a known title'
);
SELECT is(
  ARRAY[
    pg_temp.confirm('71', '71', :'cycle', 'x', '', '71', '11'),
    pg_temp.confirm('71', '71', :'cycle', 'x', '11', '', '11'),
    pg_temp.confirm('71', '71', :'cycle', 'x', '11 99', '71', '11'),
    pg_temp.confirm('71', '71', :'cycle', 'x', '11 80', '71', '11'),
    pg_temp.confirm('71', '71', :'cycle', 'x', '11', '71 75', '11')
  ],
  ARRAY[pg_temp.err('23514', 'episodes_required'), pg_temp.err('23514', 'attendees_required'), pg_temp.err('23514', 'invalid_session_episodes'), pg_temp.err('23514', 'invalid_session_episodes'), pg_temp.err('23514', 'invalid_attendee_admission')],
  'episodes and people are required; specials, other titles and people of other rooms are refused'
);
SELECT is(pg_temp.written(), :'before', 'no refusal wrote anything');
SELECT is(
  pg_temp.short(pg_temp.confirm('71', '71', :'cycle', repeat('k', 200), '11 11', '72 72', '11')),
  '11 | Noah | 12 | new',
  'someone who was not there can confirm; an ID sent twice counts once'
);

-- ---------------------------------------------------------------------------
-- 6. Removal, re-watch, archive
-- ---------------------------------------------------------------------------

SELECT pg_temp.confirm('73', '71', :'cycle', 's6', '12', '71 72 73', '12') AS s6 \gset
SELECT pg_temp.as_('71', 'SELECT * FROM public.remove_member(%L, %L)', '40000000-0000-4000-8000-000000000071', '50000000-0000-4000-8000-000000000072') AS removed \gset
SELECT is(
  ARRAY[
    pg_temp.confirm('71', '71', :'cycle', 'x', '12', '71 72', '0') ->> 'message',
    pg_temp.confirm('72', '71', :'cycle', 's6', '12', '71 72 73', '12') ->> 'message',
    pg_temp.short(pg_temp.confirm('73', '71', :'cycle', 's6', '12', '71 72 73', '12')),
    pg_temp.last('72')
  ],
  ARRAY['invalid_attendee_admission', 'room_unavailable', '12 | Lina Noah Phil | finished | known', 'room_unavailable'],
  'Noah removed: he cannot attend or send again, and a session he attended is still recognised with his name'
);
SELECT is(pg_temp.last('73'), '71 73', 'he is no longer ticked by default');
INSERT INTO public.memberships (id, room_id, member_id, display_name_snapshot)
VALUES ('50000000-0000-4000-8000-000000000078', '40000000-0000-4000-8000-000000000071', '00000000-0000-4000-8000-000000000072', 'Noah');
SELECT is(pg_temp.last('73'), '71 73 78', 'back in the room, he is, under his new admission');

SELECT pg_temp.as_('71', 'SELECT public.start_next_cycle(%L, %L) AS id', '40000000-0000-4000-8000-000000000071', '10000000-0000-4000-8000-000000000071') -> 0 ->> 'id' AS again \gset
SELECT pg_temp.written() AS before \gset
SELECT is(
  ARRAY[
    pg_temp.short(pg_temp.confirm('73', '71', :'cycle', 's1', '1 2 3 4 5', '71 72 73', '1')),
    pg_temp.short(pg_temp.confirm('73', '71', NULL, 's1', '1 2 3 4 5', '71 72 73', '1')),
    pg_temp.short(pg_temp.confirm('73', '71', :'again', 's1', '1 2 3 4 5', '71 72 73', '1')),
    pg_temp.short(pg_temp.confirm('73', '71', :'cycle', 'x', '1', '73', '0')),
    pg_temp.short(pg_temp.confirm('73', '71', NULL, 'x', '1', '73', '1'))
  ],
  ARRAY['1 2 3 4 5 | Lina Noah Phil | finished | known', '1 2 3 4 5 | Lina Noah Phil | finished | known', 'confirmation_key_conflict', 'cycle_closed', 'room_progress_changed'],
  'after a re-watch started: the first evening is still recognised, and a late screen records nothing in the re-watch'
);
UPDATE public.collective_cycles SET closed_at = clock_timestamp() WHERE id = :'again';
SELECT is(
  pg_temp.confirm('73', '71', NULL, 'x', '1', '73', '1'),
  pg_temp.err('23514', 'cycle_closed'),
  'with only closed cycles, a member does not start a re-watch by confirming'
);
SELECT is(pg_temp.written(), :'before', 'nothing was written');

UPDATE public.rooms SET archived_at = now() WHERE id = '40000000-0000-4000-8000-000000000071';
SELECT is(
  ARRAY[
    pg_temp.short(pg_temp.confirm('73', '72', NULL, 'x', '90', '73', '0')),
    pg_temp.short(pg_temp.confirm('73', '71', :'cycle', 's6', '12', '71 72 73', '12'))
  ],
  ARRAY['room_archived', '12 | Lina Noah Phil | finished | known'],
  'an archived room takes no new session, and still recognises a known one'
);
SELECT is(pg_temp.last('73'), '71 73 78', 'and its latest attendees can still be read');
SELECT is(pg_temp.last('74'), 'room_unavailable', 'someone outside does not read who was there');

SELECT * FROM finish();

ROLLBACK;
