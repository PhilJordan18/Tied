-- #256: a confirmed session is deleted.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(70);

-- Room A: Lina created it, with Noah, Phil and Max. Zoe is in no room. Omar created
-- room B. Ann signed in anonymously, and is a member of room A on purpose.
INSERT INTO auth.users (id, email, raw_user_meta_data)
SELECT ('00000000-0000-4000-8000-0000000000' || who)::uuid, CASE WHEN who <> '87' THEN who || '-delete@example.test' END, jsonb_build_object('display_name', name)
FROM (VALUES ('81', 'Lina'), ('82', 'Noah'), ('83', 'Phil'), ('84', 'Max'), ('85', 'Zoe'), ('86', 'Omar'), ('87', 'Ann')) p(who, name);

-- Runs one statement as a person, or without a session when the ID is NULL.
-- Returns the rows, or the whole error as the API would give it.
CREATE FUNCTION pg_temp.run_as(p_person uuid, p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_rows jsonb;
  v_code text; v_message text; v_detail text; v_hint text;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN p_person IS NULL THEN '' ELSE
    jsonb_build_object('sub', p_person, 'role', 'authenticated', 'is_anonymous', p_person = '00000000-0000-4000-8000-000000000087')::text END, true);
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
  ('40000000-0000-4000-8000-000000000081', 'Room A', '00000000-0000-4000-8000-000000000081'),
  ('40000000-0000-4000-8000-000000000082', 'Room B', '00000000-0000-4000-8000-000000000086');
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at)
SELECT ('50000000-0000-4000-8000-0000000000' || m.who)::uuid, ('40000000-0000-4000-8000-0000000000' || m.room)::uuid,
  ('00000000-0000-4000-8000-0000000000' || m.who)::uuid, m.role, m.name, '2026-01-01T18:00:00Z'
FROM (VALUES
  ('81', '81', 'creator', 'Lina'), ('82', '81', 'member', 'Noah'), ('83', '81', 'member', 'Phil'),
  ('84', '81', 'member', 'Max'), ('87', '81', 'member', 'Ann'), ('86', '82', 'creator', 'Omar')
) m(who, room, role, name);

-- 81 is a finished series of 12, 82 a film, 83 a series of 12 still airing.
INSERT INTO public.works (id, kind, title, airing) VALUES
  ('10000000-0000-4000-8000-000000000081', 'series', 'Series', false),
  ('10000000-0000-4000-8000-000000000082', 'film', 'Film', false),
  ('10000000-0000-4000-8000-000000000083', 'series', 'Airing', true);
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal, air_date)
SELECT ('20000000-0000-4000-8000-00000000' || w || lpad(n::text, 2, '0'))::uuid, ('10000000-0000-4000-8000-0000000000' || w)::uuid, 'regular', 1, n, n, '2026-01-01'
FROM generate_series(1, 12) n, (VALUES ('81'), ('83')) l(w);
INSERT INTO public.episodes (id, work_id, kind, ordinal) VALUES
  ('20000000-0000-4000-8000-000000008201', '10000000-0000-4000-8000-000000000082', 'film', 1);
INSERT INTO public.external_mappings (entity_type, work_id, provider, external_kind, external_id, source, fetched_at, refresh_due_at)
VALUES ('work', '10000000-0000-4000-8000-000000000083', 'tmdb', 'tv', '83', 'test', now() - interval '2 days', now() + interval '90 days');

CREATE FUNCTION pg_temp.eps(p_work text, p_episodes text) RETURNS text LANGUAGE sql AS $$
  SELECT ARRAY(SELECT '20000000-0000-4000-8000-00000000' || p_work || lpad(e, 2, '0') FROM unnest(string_to_array(p_episodes, ' ')) e)::text
$$;
CREATE FUNCTION pg_temp.people(p_people text) RETURNS text LANGUAGE sql AS $$
  SELECT ARRAY(SELECT '50000000-0000-4000-8000-0000000000' || m FROM unnest(string_to_array(p_people, ' ')) m)::text
$$;
CREATE FUNCTION pg_temp.confirm(p_who text, p_work text, p_cycle text, p_key text, p_episodes text, p_people text, p_resume text)
RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, 'SELECT * FROM public.confirm_watch_session(%L, %L, %L, %L, %L, %L, %L)',
    '40000000-0000-4000-8000-000000000081', '10000000-0000-4000-8000-0000000000' || p_work, p_cycle, p_key,
    pg_temp.eps(p_work, p_episodes), pg_temp.people(p_people), p_resume)
$$;
CREATE FUNCTION pg_temp.numbers(p_ids uuid[]) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg(ordinal::text, ' ' ORDER BY ordinal), '-') FROM public.episodes WHERE id = ANY (p_ids)
$$;
CREATE FUNCTION pg_temp.gap(p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE((
    SELECT string_agg(o, ' ' ORDER BY i)
    FROM jsonb_array_elements(pg_temp.as_(p_who, 'SELECT * FROM public.list_catch_ups()')) r,
      jsonb_array_elements_text(r -> 'episode_ordinals') WITH ORDINALITY l(o, i)
    WHERE r ->> 'work_id' = '10000000-0000-4000-8000-000000000081'), '-')
$$;
-- What one admission has seen with the room, and which evening gave it.
CREATE FUNCTION pg_temp.seen(p_membership text) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg(format('%s/%s', e.ordinal, s.confirmation_key), ' ' ORDER BY e.ordinal), '-')
  FROM public.viewings v
  JOIN public.viewing_episode_coverage c ON c.viewing_id = v.id
  JOIN public.episodes e ON e.id = c.episode_id
  JOIN public.watch_sessions s ON s.id = c.source_session_id AND s.confirmed_at = c.recorded_at
  WHERE v.membership_id = ('50000000-0000-4000-8000-0000000000' || p_membership)::uuid
$$;
-- Every correction as someone reads it:  revision author: episodes < those replaced; people < those replaced.
CREATE FUNCTION pg_temp.corrections(p_who text, p_session text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN (
    SELECT string_agg(format('%s %s: %s%s; %s %s%s', c ->> 'revision', c ->> 'corrected_by_name', c ->> 'episode_ordinals_after', ' < ' || (c ->> 'episode_ordinals_before'),
      c ->> 'attended_after', c ->> 'other_attendee_names_after', ' < ' || (c ->> 'attended_before') || ' ' || (c ->> 'other_attendee_names_before')), ' | ' ORDER BY i)
    FROM jsonb_array_elements(r) WITH ORDINALITY l(c, i)) ELSE r ->> 'message' END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.list_session_corrections(%L)', p_session) r
$$;
-- Everything a deletion can touch.
CREATE FUNCTION pg_temp.everything() RETURNS text LANGUAGE sql AS $$
  SELECT md5(string_agg(x, ',' ORDER BY x)) FROM (
    SELECT 's' || s::text FROM public.watch_sessions s UNION ALL SELECT 'e' || e::text FROM public.watch_session_episodes e
    UNION ALL SELECT 'a' || a::text FROM public.watch_session_attendees a UNION ALL SELECT 'v' || v::text FROM public.viewings v
    UNION ALL SELECT 'c' || c::text FROM public.viewing_episode_coverage c UNION ALL SELECT 't' || t::text FROM public.watch_session_corrections t
    UNION ALL SELECT 'p' || p::text FROM public.playlist_entries p UNION ALL SELECT 'y' || y::text FROM public.collective_cycles y
  ) l(x)
$$;

CREATE FUNCTION pg_temp.del(p_who text, p_session text, p_revision text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN COALESCE(r -> 0 ->> 'resume_ordinal', 'end')
    || CASE WHEN (r -> 0 ->> 'already_deleted')::boolean THEN ' again' ELSE '' END ELSE r ->> 'message' END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.delete_watch_session(%L, %L)', p_session, p_revision) r
$$;
-- resume before > after, state before > after, the room's title or not, the only session or
-- not, then for each person: x no longer seen, + what enters their gap, - what leaves it.
CREATE FUNCTION pg_temp.told(p_who text, p_session text, p_revision text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN format('%s > %s, %s > %s, %s, %s', COALESCE(r -> 0 ->> 'resume_before', 'end'), COALESCE(r -> 0 ->> 'resume_after', 'end'),
      r -> 0 ->> 'state_before', r -> 0 ->> 'state_after', CASE WHEN (r -> 0 ->> 'is_current_title')::boolean THEN 'current' ELSE 'other' END,
      CASE WHEN (r -> 0 ->> 'was_only_session')::boolean THEN 'only' ELSE 'more' END) || COALESCE((
    SELECT string_agg(format(' | %s x%s +%s -%s', x ->> 'display_name', translate(x ->> 'removed_ordinals', '[] ', '{}'), translate(x ->> 'entering_ordinals', '[] ', '{}'),
      translate(x ->> 'leaving_ordinals', '[] ', '{}')), '' ORDER BY x ->> 'display_name')
    FROM jsonb_array_elements(r) x WHERE x ->> 'membership_id' IS NOT NULL), '') ELSE r ->> 'message' END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.preview_session_deletion(%L, %L)', p_session, p_revision) r
$$;
-- The deleted sessions as someone reads them, latest first.
CREATE FUNCTION pg_temp.deleted(p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN COALESCE((
    SELECT string_agg(format('%s by %s: %s; %s %s, left %s, revision %s', right(d ->> 'work_id', 2), d ->> 'deleted_by_name', d ->> 'episode_ordinals',
      d ->> 'attended', d ->> 'other_attendee_names', d ->> 'former_attendee_names', d ->> 'revision'), ' | ' ORDER BY i)
    FROM jsonb_array_elements(r) WITH ORDINALITY l(d, i)), 'none') ELSE r ->> 'message' END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.list_deleted_sessions(%L)', '40000000-0000-4000-8000-000000000081') r
$$;
-- Everything the app can read of the room, of Home and of each person's own history, by
-- everyone, and what the daily refresh would do. Left out: the ID of a viewing, which stays
-- once opened, and a viewing without an episode, which shows nowhere.
CREATE FUNCTION pg_temp.reads() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(regexp_replace(format('%s %s: %s', who, call, pg_temp.as_(who, call)), '"cycle_id": ("[^"]*"|null)', '', 'g'), E'\n' ORDER BY who, call)
  FROM unnest(ARRAY['81', '82', '83', '84', '85']) who, (
    SELECT unnest(ARRAY[
      'SELECT * FROM public.list_resumes()', 'SELECT * FROM public.list_catch_ups()', 'SELECT * FROM public.list_library(NULL)',
      'SELECT * FROM public.list_room_sessions(''40000000-0000-4000-8000-000000000081'', NULL)', 'SELECT * FROM public.get_current_title(''40000000-0000-4000-8000-000000000081'')',
      'SELECT * FROM public.list_playlist(''40000000-0000-4000-8000-000000000081'')', 'SELECT * FROM public.get_last_attendees(''40000000-0000-4000-8000-000000000081'')',
      'SELECT * FROM public.list_room_members(''40000000-0000-4000-8000-000000000081'')',
      'SELECT id, room_id, work_id, confirmed_at FROM public.watch_sessions ORDER BY id', 'SELECT session_id, work_id, episode_id FROM public.watch_session_episodes ORDER BY 1, 3',
      'SELECT session_id, room_id, display_name_snapshot FROM public.watch_session_attendees ORDER BY 1, 3',
      'SELECT viewing_id, work_id, episode_id, source, recorded_at FROM public.viewing_episode_coverage ORDER BY 1, 3',
      'SELECT v.id, v.work_id, v.kind FROM public.viewings v WHERE EXISTS (SELECT 1 FROM public.viewing_episode_coverage c WHERE c.viewing_id = v.id) ORDER BY 1'])
    UNION ALL
    SELECT format('SELECT x.*, public.get_cycle_resume(%L) FROM public.get_cycle_progress(%L) x', cc.id, cc.id) FROM public.collective_cycles cc
    WHERE EXISTS (SELECT 1 FROM public.watch_session_episodes se JOIN public.watch_sessions s ON s.id = se.session_id WHERE s.cycle_id = cc.id)
  ) l(call)
$$;
CREATE FUNCTION pg_temp.due() RETURNS bigint LANGUAGE sql AS $$ SELECT count(*) FROM public.catalog_due_works(50) $$;
CREATE FUNCTION pg_temp.on_screen() RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE((SELECT right(t ->> 'work_id', 2) || ' ' || (t ->> 'state') || ' ' || COALESCE(t ->> 'resume_ordinal', 'end')
    FROM (SELECT pg_temp.as_('81', 'SELECT * FROM public.get_current_title(%L)', '40000000-0000-4000-8000-000000000081') -> 0) q(t) WHERE t IS NOT NULL), 'nothing')
$$;
CREATE FUNCTION pg_temp.propose(p_who text, p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, 'SELECT * FROM public.propose_title(%L, %L)', '40000000-0000-4000-8000-000000000081', '10000000-0000-4000-8000-0000000000' || p_work) -> 0 ->> 'entry_id'
$$;
CREATE FUNCTION pg_temp.start(p_entry text) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(r ->> 'message', 'started') FROM pg_temp.as_('81', 'SELECT * FROM public.start_title(%L, %L)', '40000000-0000-4000-8000-000000000081', p_entry) r
$$;
CREATE FUNCTION pg_temp.stop() RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.as_('81', 'SELECT public.stop_title(%L, %L, true) AS done', '40000000-0000-4000-8000-000000000081',
    pg_temp.as_('81', 'SELECT * FROM public.get_current_title(%L)', '40000000-0000-4000-8000-000000000081') -> 0 ->> 'entry_id') -> 0 ->> 'done'
$$;
CREATE FUNCTION pg_temp.places() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(right(work_id::text, 2) || COALESCE(outcome, position::text, 'now'), ' ' ORDER BY created_at, id) FROM public.playlist_entries
$$;

-- ---------------------------------------------------------------------------
-- 1. Before the evening, and after it was saved then deleted: the same readings
-- ---------------------------------------------------------------------------

-- The only session of a title, in progress.
SELECT pg_temp.start(pg_temp.propose('81', '81')) AS x \gset
SELECT pg_temp.reads() AS before \gset
SELECT pg_temp.confirm('81', '81', NULL, 'k1', '1 2 3 4 5', '81 82 84', '1') -> 0 ->> 'session_id' AS s1 \gset
SELECT isnt(pg_temp.reads(), :'before', 'the readings do see an evening');
SELECT pg_temp.everything() AS rows \gset
SELECT is(pg_temp.told('82', :'s1', '1'),
  '6 > 1, watching > watching, current, only | Ann x{} +{} -{1,2,3,4,5} | Lina x{1,2,3,4,5} +{} -{} | Max x{1,2,3,4,5} +{} -{} | Noah x{1,2,3,4,5} +{} -{} | Phil x{} +{} -{1,2,3,4,5}',
  'announced to Noah, who was there: back to episode 1');
SELECT is(pg_temp.everything(), :'rows', 'announcing changes nothing');
SELECT is(pg_temp.del('82', :'s1', '1') || ', ' || pg_temp.on_screen(), '1, 81 watching 1', 'he deletes it: the title stays in progress, at episode 1');
SELECT is(pg_temp.reads(), :'before', 'the only session: everything reads as before that evening');
SELECT is(pg_temp.stop() || ', ' || pg_temp.places(), 'true, 811', 'taken out, the title goes back to the front, like one started by mistake');
SELECT pg_temp.start(entry) AS x FROM (SELECT id::text FROM public.playlist_entries WHERE position = 1) l(entry) \gset

-- The evening is entered again: the same key would not do, a new one does.
SELECT pg_temp.confirm('81', '81', NULL, 'k2', '1 2 3 4 5', '81 82 84', '1') -> 0 ->> 'session_id' AS s2 \gset
SELECT cycle_id AS cycle FROM public.watch_sessions WHERE id = :'s2' \gset
SELECT is((SELECT count(*) FROM public.collective_cycles), 1::bigint, 'entered again, in the same viewing');
SELECT matches(pg_temp.told('81', :'s2', '1'), ', current, only \|', 'the only one again: the deleted one does not count');

-- A session in the middle of a title, not the first.
SELECT pg_temp.reads() AS before \gset
SELECT pg_temp.confirm('82', '81', :'cycle', 'k3', '6 7 8', '82 83', '6') -> 0 ->> 'session_id' AS s3 \gset
SELECT is(pg_temp.told('81', :'s3', '1'),
  '9 > 6, watching > watching, current, more | Ann x{} +{} -{6,7,8} | Lina x{} +{} -{6,7,8} | Max x{} +{} -{6,7,8} | Noah x{6,7,8} +{} -{} | Phil x{6,7,8} +{} -{}',
  'Lina was not there and runs the room: announced');
SELECT is(pg_temp.del('81', :'s3', '1') || ', ' || pg_temp.on_screen(), '6, 81 watching 6', 'as announced');
SELECT is(pg_temp.reads(), :'before', 'the last session: everything reads as before it');

-- The session that finished the title.
SELECT pg_temp.reads() AS before \gset
SELECT pg_temp.confirm('82', '81', :'cycle', 'k4', '6 7 8 9 10 11 12', '81 82', '6') -> 0 ->> 'session_id' AS s4 \gset
SELECT is(pg_temp.on_screen(), '81 finished end', 'finished');
SELECT is(pg_temp.told('81', :'s4', '1'),
  'end > 6, finished > watching, current, more | Ann x{} +{} -{6,7,8,9,10,11,12} | Lina x{6,7,8,9,10,11,12} +{} -{} | Max x{} +{} -{6,7,8,9,10,11,12} | Noah x{6,7,8,9,10,11,12} +{} -{} | Phil x{} +{} -{6,7,8,9,10,11,12}',
  'announced: not finished any more');
SELECT is(pg_temp.del('81', :'s4', '1') || ', ' || pg_temp.on_screen(), '6, 81 watching 6', 'still the room''s title, it is in progress again');
SELECT is(pg_temp.reads(), :'before', 'the session that finished it: everything reads as before it');

-- A series still airing, up to date, waiting in the playlist and never started. Phil proposed it.
SELECT pg_temp.propose('83', '83') AS airing \gset
SELECT pg_temp.reads() AS before, pg_temp.due() AS due \gset
SELECT pg_temp.confirm('82', '83', NULL, 'k5', '1 2 3 4 5 6 7 8 9 10 11 12', '82', '1') -> 0 ->> 'session_id' AS s5 \gset
SELECT is(pg_temp.as_('83', 'SELECT public.withdraw_title(%L, %L)', '40000000-0000-4000-8000-000000000081', :'airing') ->> 'message', 'title_already_started', 'Phil cannot take out what the room has watched');
SELECT is(split_part(pg_temp.told('82', :'s5', '1'), ' |', 1), 'end > 1, up_to_date > watching, other, only', 'announced: not the room''s title, nothing reopens');
SELECT is(pg_temp.del('82', :'s5', '1') || ', ' || pg_temp.on_screen(), '1, 81 watching 6', 'the title in progress does not move');
SELECT is(pg_temp.reads(), :'before', 'the only session of a waiting title: everything reads as before it');
SELECT is(ARRAY[:'due', pg_temp.due()::text], ARRAY['0', '1'], 'the one difference: a viewing was opened, and the title keeps its daily refresh');
SELECT is(pg_temp.as_('83', 'SELECT public.withdraw_title(%L, %L) AS done', '40000000-0000-4000-8000-000000000081', :'airing') -> 0 ->> 'done', 'true', 'and Phil takes it out');

-- Home: an old session, then one of tonight.
UPDATE public.watch_sessions SET confirmed_at = now() - interval '30 days' WHERE id = :'s2';
UPDATE public.viewing_episode_coverage SET recorded_at = now() - interval '30 days' WHERE source_session_id = :'s2';
UPDATE public.memberships SET started_at = '2025-01-01T18:00:00Z' WHERE room_id = '40000000-0000-4000-8000-000000000081';
CREATE FUNCTION pg_temp.card() RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws(' ', c ->> 'resume_ordinal', c ->> 'signal', c ->> 'new_episode_count', now()::date - (c ->> 'last_activity_at')::date, now()::date - (c ->> 'title_activity_at')::date)
  FROM (SELECT pg_temp.as_('81', 'SELECT * FROM public.list_resumes()') -> 0) q(c)
$$;
SELECT is(pg_temp.card(), '6 inactive 30 30', 'Home: nothing for a month');
SELECT pg_temp.confirm('81', '81', :'cycle', 'k6', '6', '81', '6') -> 0 ->> 'session_id' AS s6 \gset
SELECT is(pg_temp.card(), '7 0 0', 'an evening tonight');
UPDATE public.episodes SET air_date = (now() - interval '3 days')::date WHERE id::text LIKE '%810_' AND ordinal >= 6;
SELECT is(pg_temp.del('81', :'s6', '1') || ' ' || pg_temp.card(), '6 6 new_episodes 4 30 30', 'deleted: the date goes back, and what came out since the session before is new again');
UPDATE public.episodes SET air_date = '2026-01-01' WHERE work_id = '10000000-0000-4000-8000-000000000081';

-- ---------------------------------------------------------------------------
-- 2. Finished, and the room has moved on; a hole; an episode seen twice
-- ---------------------------------------------------------------------------

SELECT pg_temp.confirm('81', '81', :'cycle', 'k7', '6 7 8 9 10 11 12', '81 82', '6') -> 0 ->> 'session_id' AS s7 \gset
SELECT pg_temp.start(pg_temp.propose('81', '82')) AS x \gset
SELECT is(pg_temp.on_screen() || ', ' || pg_temp.places(), '82 watching 1, 81finished 82now', 'the room is on the film');
SELECT is(split_part(pg_temp.told('81', :'s7', '1'), ' |', 1), 'end > 6, finished > watching, other, more', 'announced: the room watches something else');
SELECT is(pg_temp.del('81', :'s7', '1') || ', ' || pg_temp.on_screen() || ', ' || pg_temp.places(), '6, 82 watching 1, 81finished 82now', 'nothing reopens by itself');
SELECT is(pg_temp.stop() || ', ' || pg_temp.start(pg_temp.propose('82', '81')) || ', ' || pg_temp.on_screen() || ', ' || (SELECT count(*) FROM public.collective_cycles WHERE work_id::text LIKE '%81'),
  'true, started, 81 watching 6, 1', 'proposed again, it goes on at the right episode, in the same viewing');

-- 6-8 with Noah and Phil, 8-10 with Lina and Noah, then the first of the two is deleted.
SELECT pg_temp.confirm('82', '81', :'cycle', 'k8', '6 7 8', '82 83', '6') -> 0 ->> 'session_id' AS s8 \gset
SELECT pg_temp.confirm('82', '81', :'cycle', 'k9', '8 9 10', '81 82', '9') -> 0 ->> 'session_id' AS s9 \gset
SELECT pg_temp.as_('83', 'SELECT * FROM public.record_solo_viewing(%L, %L, %L, %L)', '10000000-0000-4000-8000-000000000081', pg_temp.eps('81', '1 9'), 'solo', :'cycle') AS solo \gset
SELECT concat_ws(' ', pg_temp.seen('82'), pg_temp.gap('81'), pg_temp.gap('83')) AS x \gset
SELECT is(:'x'::text, '1/k2 2/k2 3/k2 4/k2 5/k2 6/k8 7/k8 8/k8 9/k9 10/k9 6 7 2 3 4 5 10', 'Noah saw 8 twice, the first evening counts');
SELECT is(pg_temp.told('83', :'s8', '1'),
  '11 > 11, watching > watching, current, more | Ann x{} +{} -{6,7} | Lina x{} +{} -{6,7} | Max x{} +{} -{6,7} | Noah x{6,7} +{} -{} | Phil x{6,7,8} +{8} -{}',
  'announced: a hole stays a hole, Noah keeps 8, and Phil now has it to catch up');
SELECT is(pg_temp.del('83', :'s8', '1') || ', ' || pg_temp.on_screen(), '11, 81 watching 11', 'the room keeps its place');
SELECT is(ARRAY[pg_temp.seen('82'), pg_temp.gap('81'), pg_temp.gap('83')], ARRAY['1/k2 2/k2 3/k2 4/k2 5/k2 8/k9 9/k9 10/k9', '-', '2 3 4 5 8 10'], 'as announced: 8 comes back from the other evening, 6 and 7 are missing for nobody');
SELECT is(
  (SELECT count(*) FROM public.viewings v JOIN public.viewing_episode_coverage c ON c.viewing_id = v.id WHERE v.kind = 'solo' AND v.member_id = '00000000-0000-4000-8000-000000000083'),
  2::bigint, 'what Phil saw alone is still his'
);

-- ---------------------------------------------------------------------------
-- 3. The trace
-- ---------------------------------------------------------------------------

SELECT pg_temp.as_('82', 'SELECT * FROM public.correct_watch_session(%L, %L, %L, 1, %L)', :'s9', pg_temp.eps('81', '8 9'), pg_temp.people('81 82'), 'c1') AS x \gset
SELECT pg_temp.as_('82', 'SELECT * FROM public.set_my_display_name(%L)', 'Noé') AS renamed \gset
SELECT is(pg_temp.del('82', :'s9', '2'), '6', 'an evening corrected, then deleted by Noah, now Noé');
SELECT is(
  ARRAY[split_part(pg_temp.deleted('83'), ' | ', 1), split_part(pg_temp.deleted('82'), ' | ', 1), split_part(pg_temp.deleted('83'), ' | ', 2)],
  ARRAY['81 by Noé: [8, 9]; false ["Lina", "Noah"], left [], revision 3', '81 by Noé: [8, 9]; true ["Lina"], left [], revision 3', '81 by Phil: [6, 7, 8]; true ["Noah"], left [], revision 2'],
  'everyone reads who deleted it and what it was, the latest first; the reader is apart, whatever their name was'
);
SELECT is(pg_temp.corrections('83', :'s9'),
  '3 Noé: [] < [8, 9]; false [] < false ["Lina", "Noah"] | 2 Noah: [8, 9] < [8, 9, 10]; false ["Lina", "Noah"]', 'its corrections stay, and the deletion is the last');
SELECT is(
  (SELECT count(*) FROM jsonb_array_elements(pg_temp.as_('83', 'SELECT * FROM public.list_deleted_sessions(%L)', '40000000-0000-4000-8000-000000000081')) d
   JOIN public.watch_sessions s ON s.id = (d ->> 'session_id')::uuid
   WHERE (d ->> 'confirmed_at')::timestamptz = s.confirmed_at AND (d ->> 'deleted_at')::timestamptz > s.confirmed_at AND (d ->> 'cycle_number')::integer = 1),
  (SELECT count(*) FROM public.watch_session_corrections WHERE correction_key IS NULL), 'each with the date of its evening and its own'
);
SELECT is(
  (SELECT concat_ws(' ', count(*), count(DISTINCT s.id)) FROM public.watch_sessions s JOIN public.watch_session_corrections c ON c.session_id = s.id AND c.revision = s.revision
   WHERE s.deleted_at = c.corrected_at AND c.correction_key IS NULL AND NOT EXISTS (SELECT 1 FROM public.watch_session_corrections later WHERE later.session_id = s.id AND later.revision > c.revision)),
  (SELECT concat_ws(' ', count(*), count(*)) FROM public.watch_sessions WHERE deleted_at IS NOT NULL), 'one last row per deleted session'
);
SELECT is(
  ARRAY[pg_temp.deleted('85'), pg_temp.deleted('86'), pg_temp.deleted('87'),
    pg_temp.as_('81', 'SELECT * FROM public.list_deleted_sessions(NULL)') ->> 'message', pg_temp.as_('86', 'SELECT * FROM public.list_deleted_sessions(%L)', '40000000-0000-4000-8000-000000000082')::text],
  ARRAY['room_unavailable', 'room_unavailable', 'not_authenticated', 'room_unavailable', '[]'], 'nobody outside reads them, and another room has none'
);
-- What the trace accepts: a correction leaves something, a deletion nothing and once.
CREATE FUNCTION pg_temp.trace(p_session text, p_episodes text, p_people text, p_key text, p_hash text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v_constraint text;
BEGIN
  INSERT INTO public.watch_session_corrections (session_id, room_id, revision, corrected_by_membership_id, corrected_by_name, corrected_at, episode_ids_before, episode_ids_after,
    attendee_membership_ids_before, attendee_names_before, attendee_membership_ids_after, attendee_names_after, correction_key, request_payload_hash)
  VALUES (p_session::uuid, '40000000-0000-4000-8000-000000000081', 9, '50000000-0000-4000-8000-000000000081', 'Lina', now(), pg_temp.eps('81', '1')::uuid[], pg_temp.eps('81', p_episodes)::uuid[],
    pg_temp.people('81')::uuid[], '{Lina}', pg_temp.people(p_people)::uuid[], CASE WHEN p_people = '' THEN '{}' ELSE '{Lina}' END::text[], p_key, p_hash);
  RETURN 'written';
EXCEPTION WHEN check_violation OR unique_violation THEN
  GET STACKED DIAGNOSTICS v_constraint = CONSTRAINT_NAME;
  RETURN replace(v_constraint, 'watch_session_corrections_', '');
END;
$$;
SELECT is(
  ARRAY[pg_temp.trace(:'s2', '', '', 'k', 'h'), pg_temp.trace(:'s2', '', '81', 'k', 'h'), pg_temp.trace(:'s2', '1', '', 'k', 'h'),
    pg_temp.trace(:'s2', '1', '81', NULL, NULL), pg_temp.trace(:'s2', '', '', NULL, 'h'), pg_temp.trace(:'s9', '', '', NULL, NULL)],
  ARRAY['deletion_chk', 'deletion_chk', 'deletion_chk', 'deletion_chk', 'deletion_chk', 'one_deletion_uidx'],
  'the table refuses a correction that empties a session, a deletion that leaves something, and a second one'
);

-- ---------------------------------------------------------------------------
-- 4. Sent again, or kept on a phone (#50)
-- ---------------------------------------------------------------------------

SELECT pg_temp.everything() AS rows \gset
SELECT is(
  ARRAY[pg_temp.del('82', :'s9', '2'), pg_temp.del('81', :'s9', '1'), pg_temp.del('83', :'s9', NULL)],
  ARRAY['6 again', '6 again', '6 again'], 'deleted already: the same answer for everyone in the room, whatever they had on screen'
);
SELECT is(pg_temp.told('82', :'s9', '3'), 'session_deleted', 'and nothing left to announce');
SELECT is(
  ARRAY[pg_temp.confirm('82', '81', :'cycle', 'k9', '8 9 10', '81 82', '9') ->> 'message', pg_temp.confirm('82', '81', NULL, 'k9', '10 9 8', '82 81', '6') ->> 'message',
    pg_temp.confirm('81', '81', :'cycle', 'k9', '8 9 10', '81 82', '9') ->> 'message', pg_temp.confirm('82', '81', :'cycle', 'k9', '8', '81 82', '9') ->> 'message'],
  ARRAY['session_deleted', 'session_deleted', 'session_deleted', 'confirmation_key_conflict'], 'the evening sent again says it was deleted; with another content, the key is taken as before'
);
SELECT is(
  ARRAY[pg_temp.as_('82', 'SELECT public.get_confirmation(%L, %L) AS id', '40000000-0000-4000-8000-000000000081', 'k9') ->> 'message',
    (pg_temp.as_('81', 'SELECT public.get_confirmation(%L, %L) AS id', '40000000-0000-4000-8000-000000000081', 'k9') -> 0)::text,
    pg_temp.as_('81', 'SELECT public.get_confirmation(%L, %L) AS id', '40000000-0000-4000-8000-000000000081', 'k2') -> 0 ->> 'id'],
  ARRAY['session_deleted', '{"id": null}', :'s2'], 'looked for, only its author learns it; another evening is still found'
);
SELECT is(
  ARRAY(SELECT pg_temp.as_('82', 'SELECT * FROM public.correct_watch_session(%L, %L, %L, %L, %L)', :'s9', pg_temp.eps('81', '8 9'), pg_temp.people('81 82'), rev, key) ->> 'message'
    FROM (VALUES ('1', 'c1'), ('3', 'c2'), ('3', NULL)) l(rev, key)) || (pg_temp.as_('82', 'SELECT * FROM public.preview_session_correction(%L, %L, %L, 3)', :'s9', pg_temp.eps('81', '8'), pg_temp.people('82')) ->> 'message'),
  array_fill('session_deleted'::text, ARRAY[4]), 'no correction after it, new or sent again, nor its announcement'
);
SELECT is(pg_temp.everything(), :'rows', 'none of this left anything');

-- ---------------------------------------------------------------------------
-- 5. Who may, and the refusals in their order
-- ---------------------------------------------------------------------------

SELECT pg_temp.confirm('82', '81', :'cycle', 'k10', '6 7', '82 84', '6') -> 0 ->> 'session_id' AS s10 \gset
SELECT pg_temp.as_('86', 'SELECT * FROM public.confirm_watch_session(%L, %L, NULL, %L, %L, %L, 1)', '40000000-0000-4000-8000-000000000082', '10000000-0000-4000-8000-000000000081', 'k10', pg_temp.eps('81', '1'), pg_temp.people('86')) -> 0 ->> 'session_id' AS other \gset
SELECT pg_temp.everything() AS rows \gset
SELECT is(
  ARRAY(SELECT f FROM (VALUES ('83', :'s10'), ('85', :'s10'), ('86', :'s10'), ('85', :'s9'), ('86', :'s9'), ('81', :'other'), ('81', '99999999-0000-4000-8000-000000000000'), ('81', NULL)) l(who, session),
    LATERAL unnest(ARRAY[pg_temp.del(who, session, '1'), pg_temp.told(who, session, '1')]) f),
  array_fill('room_unavailable'::text, ARRAY[16]),
  'someone who was not there, an outsider, also for a session already deleted, the session of another room and an unknown one get one answer'
);
SELECT is(
  ARRAY[pg_temp.del('87', :'s10', '1'), pg_temp.told('87', :'s10', '1'), pg_temp.del('87', :'s9', '1'),
    pg_temp.run_as(NULL, 'SELECT * FROM public.delete_watch_session(NULL, NULL)') ->> 'message', pg_temp.run_as(NULL, 'SELECT * FROM public.preview_session_deletion(NULL, NULL)') ->> 'message',
    pg_temp.run_as(NULL, 'SELECT * FROM public.list_deleted_sessions(NULL)') ->> 'message'],
  ARRAY['not_authenticated', 'not_authenticated', 'not_authenticated', 'permission denied for function delete_watch_session',
    'permission denied for function preview_session_deletion', 'permission denied for function list_deleted_sessions'],
  'an anonymous sign-in and nobody are refused'
);
SELECT is(
  ARRAY(SELECT pg_temp.as_('81', x) ->> 'code' FROM unnest(ARRAY[
    'SELECT deleted_at FROM public.watch_sessions', 'UPDATE public.watch_sessions SET deleted_at = now()', 'DELETE FROM public.watch_sessions',
    'SELECT public.rewrite_session(NULL, NULL, NULL, NULL, NULL)', 'SELECT public.require_session_change(NULL, NULL)', 'SELECT public.ordinals_only_in(NULL, NULL)']) x),
  array_fill('42501'::text, ARRAY[6]), 'the mark and what is internal are closed'
);
SELECT is(
  ARRAY[pg_temp.del('82', :'s10', '2'), pg_temp.del('82', :'s10', NULL), pg_temp.told('82', :'s10', '2'), pg_temp.del('83', :'s10', '2')],
  ARRAY['session_changed', 'session_changed', 'session_changed', 'room_unavailable'], 'corrected since it was read: refused, once the right is known'
);
SELECT is(
  ARRAY[(pg_temp.as_('82', 'SELECT count(*) AS n FROM public.watch_sessions WHERE id = %L', :'s10') -> 0 ->> 'n'), (pg_temp.as_('82', 'SELECT count(*) AS n FROM public.watch_sessions WHERE id = %L', :'s9') -> 0 ->> 'n'),
    (pg_temp.as_('82', 'SELECT count(*) AS n FROM public.watch_session_episodes WHERE session_id = %L', :'s9') -> 0 ->> 'n'), (pg_temp.as_('82', 'SELECT count(*) AS n FROM public.watch_session_attendees WHERE session_id = %L', :'s9') -> 0 ->> 'n')],
  ARRAY['1', '0', '0', '0'], 'straight on the tables, a member reads an evening and nothing of a deleted one'
);
SELECT is(pg_temp.everything(), :'rows', 'none of this left anything');
SELECT is(
  ARRAY(SELECT h ->> 'session_id' FROM jsonb_array_elements(pg_temp.as_('81', 'SELECT * FROM public.list_room_sessions(%L, %L)', '40000000-0000-4000-8000-000000000081', :'s9')) h),
  ARRAY[:'s2'], 'a page of the history starts after a session deleted since'
);

-- ---------------------------------------------------------------------------
-- 6. People who left, came back, or run the room now
-- ---------------------------------------------------------------------------

SELECT pg_temp.as_('84', 'SELECT * FROM public.leave_room(%L, %L)', '40000000-0000-4000-8000-000000000081', '50000000-0000-4000-8000-000000000084') AS x \gset
CREATE FUNCTION pg_temp.own(p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT concat(pg_temp.as_(p_who, 'SELECT id, work_id, kind, cycle_id FROM public.viewings ORDER BY id'),
    pg_temp.as_(p_who, 'SELECT viewing_id, episode_id, source, recorded_at FROM public.viewing_episode_coverage ORDER BY 1, 2'), pg_temp.as_(p_who, 'SELECT * FROM public.list_library(NULL)'), pg_temp.seen(p_who))
$$;
SELECT pg_temp.own('84') AS max, pg_temp.seen('84') AS max_seen \gset
SELECT is(pg_temp.told('82', :'s10', '1'), '8 > 6, watching > watching, current, more | Ann x{} +{} -{6,7} | Lina x{} +{} -{6,7} | Noé x{6,7} +{} -{} | Phil x{} +{} -{6,7}', 'Max has left: nothing is announced about him');
SELECT is(pg_temp.del('82', :'s10', '1'), '6', 'deleted');
SELECT is(ARRAY[pg_temp.own('84'), :'max_seen'], ARRAY[:'max', '1/k2 2/k2 3/k2 4/k2 5/k2 6/k10 7/k10'], 'his own history is identical, and still has 6 and 7');
SELECT is(split_part(pg_temp.deleted('81'), ' | ', 1), '81 by Noé: [6, 7]; false ["Max", "Noé"], left ["Max"], revision 2', 'the trace says that he has left since');
SELECT is(ARRAY[pg_temp.deleted('84'), pg_temp.del('84', :'s10', '1'), pg_temp.told('84', :'s10', '1'), pg_temp.corrections('84', :'s10')], array_fill('room_unavailable'::text, ARRAY[4]), 'he reads nothing of the deletion');
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at)
VALUES ('50000000-0000-4000-8000-000000000094', '40000000-0000-4000-8000-000000000081', '00000000-0000-4000-8000-000000000084', 'member', 'Max', clock_timestamp());
SELECT is(
  ARRAY[pg_temp.own('84'), pg_temp.seen('94'), pg_temp.gap('84'), split_part(pg_temp.deleted('84'), ' | ', 1)],
  ARRAY[:'max', '-', '-', '81 by Noé: [6, 7]; true ["Noé"], left ["Max"], revision 2'], 'back, he has what he had, nothing is given back in the room, and he reads that he was there'
);

-- Someone who left is the only one of an evening.
SELECT pg_temp.confirm('84', '81', :'cycle', 'k11', '6', '94', '6') -> 0 ->> 'session_id' AS s11 \gset
SELECT pg_temp.as_('84', 'SELECT * FROM public.leave_room(%L, %L)', '40000000-0000-4000-8000-000000000081', '50000000-0000-4000-8000-000000000094') AS x \gset
SELECT is(ARRAY[pg_temp.del('82', :'s11', '1'), pg_temp.del('81', :'s11', '1'), pg_temp.seen('94')], ARRAY['room_unavailable', '6', '6/k11'], 'whoever runs the room deletes it, and he keeps it');

-- Another title: an evening corrected and kept.
SELECT pg_temp.confirm('82', '83', NULL, 'm1', '1', '82', '1') -> 0 ->> 'session_id' AS m1 \gset
SELECT pg_temp.as_('82', 'SELECT * FROM public.correct_watch_session(%L, %L, %L, 1, %L)', :'m1', pg_temp.eps('83', '1 2'), pg_temp.people('82'), 'c3') AS x \gset

-- The room changes hands: the right follows.
SELECT pg_temp.confirm('82', '81', :'cycle', 'k12', '6', '82', '6') -> 0 ->> 'session_id' AS s12 \gset
SELECT pg_temp.as_('81', 'SELECT * FROM public.hand_over_room(%L, %L, %L)', '40000000-0000-4000-8000-000000000081', '50000000-0000-4000-8000-000000000081', '50000000-0000-4000-8000-000000000083') AS x \gset
SELECT is(ARRAY[pg_temp.del('81', :'s12', '1'), pg_temp.told('83', :'s12', '2')], ARRAY['room_unavailable', 'session_changed'], 'Lina does nothing there any more, Phil runs the room');
SELECT pg_temp.as_('83', 'SELECT * FROM public.record_solo_viewing(%L, %L, %L, %L)', '10000000-0000-4000-8000-000000000081', pg_temp.eps('81', '6'), 'solo 6', :'cycle') AS x \gset
SELECT is(pg_temp.told('83', :'s12', '1'), '7 > 6, watching > watching, current, more | Ann x{} +{} -{6} | Noé x{6} +{} -{}', 'Phil has caught up alone: nothing changes for him, he is not named');

-- What is left to catch up follows the latest evening kept.
CREATE FUNCTION pg_temp.titles() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(right(r ->> 'work_id', 2), ' ' ORDER BY i) FROM jsonb_array_elements(pg_temp.as_('83', 'SELECT * FROM public.list_catch_ups()')) WITH ORDINALITY l(r, i)
$$;
SELECT pg_temp.titles() AS first \gset
SELECT pg_temp.confirm('82', '83', NULL, 'm2', '3', '82', '3') -> 0 ->> 'session_id' AS m2 \gset
SELECT pg_temp.titles() AS second \gset
SELECT is(ARRAY[:'first', :'second', pg_temp.del('82', :'m2', '1'), pg_temp.titles()], ARRAY['81 83', '83 81', '3', '81 83'], 'the titles to catch up are back in their order');

-- ---------------------------------------------------------------------------
-- 7. A failure midway, someone blocked, a closed viewing, an archived room
-- ---------------------------------------------------------------------------

SELECT pg_temp.everything() AS rows \gset
CREATE FUNCTION pg_temp.fail() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'stopped'; END $$;
CREATE TRIGGER stop_here BEFORE INSERT ON public.watch_session_corrections FOR EACH ROW EXECUTE FUNCTION pg_temp.fail();
SELECT is(pg_temp.del('83', :'s12', '1'), 'stopped', 'a failure at the last step');
DROP TRIGGER stop_here ON public.watch_session_corrections;
SELECT is(pg_temp.everything(), :'rows', 'leaves the session as it was');
UPDATE auth.users SET banned_until = 'infinity' WHERE id = '00000000-0000-4000-8000-000000000082';
SELECT is(ARRAY[pg_temp.del('82', :'s12', '1'), pg_temp.told('82', :'s12', '1'), pg_temp.deleted('82')], array_fill('not_authenticated'::text, ARRAY[3]), 'someone blocked does and reads nothing');
UPDATE auth.users SET banned_until = NULL WHERE id = '00000000-0000-4000-8000-000000000082';
CREATE FUNCTION pg_temp.block() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER AS $$ BEGIN
  UPDATE auth.users SET banned_until = 'infinity' WHERE id = '00000000-0000-4000-8000-000000000082'; RETURN NEW; END $$;
CREATE TRIGGER block_here BEFORE UPDATE ON public.watch_sessions FOR EACH ROW EXECUTE FUNCTION pg_temp.block();
SELECT is(
  ARRAY[pg_temp.del('82', :'s12', '1'), pg_temp.as_('82', 'SELECT * FROM public.correct_watch_session(%L, %L, %L, 1, %L)', :'s12', pg_temp.eps('81', '7'), pg_temp.people('82'), 'late') ->> 'message'],
  array_fill('room_unavailable'::text, ARRAY[2]), 'blocked after the check: no deletion and no correction without its trace'
);
DROP TRIGGER block_here ON public.watch_sessions;
SELECT is(pg_temp.everything(), :'rows', 'and the session is as it was');
SELECT public.start_next_cycle('40000000-0000-4000-8000-000000000081', '10000000-0000-4000-8000-000000000081', '00000000-0000-4000-8000-000000000083') AS x \gset
SELECT is(
  ARRAY[pg_temp.del('82', :'s12', '1'), pg_temp.told('82', :'s12', '1'), pg_temp.del('82', :'s12', '9'), pg_temp.del('82', :'s9', '1')],
  ARRAY['cycle_closed', 'cycle_closed', 'cycle_closed', '7 again'], 'the room started the title again: refused, but one already deleted still says so'
);
UPDATE public.rooms SET archived_at = now() WHERE id = '40000000-0000-4000-8000-000000000081';
SELECT is(
  ARRAY[pg_temp.del('82', :'s12', '1'), pg_temp.told('82', :'s12', '1'), pg_temp.del('82', :'s9', '1'), (SELECT count(*)::text FROM regexp_split_to_table(pg_temp.deleted('82'), ' \| '))],
  ARRAY['room_archived', 'room_archived', '7 again', (SELECT count(*)::text FROM public.watch_sessions WHERE deleted_at IS NOT NULL)], 'an archived room deletes nothing, and keeps its trace'
);

SELECT * FROM finish();
ROLLBACK;
