-- #49: watching alone, as the app calls it.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(35);

-- Lina created room A; Phil and Noah are members. Zoe is in no room. Ann signed in
-- anonymously, and is a member of room A on purpose.
INSERT INTO auth.users (id, email, raw_user_meta_data)
SELECT ('00000000-0000-4000-8000-0000000000' || who)::uuid, CASE WHEN who <> 'e6' THEN who || '-solo@example.test' END, jsonb_build_object('display_name', name)
FROM (VALUES ('e1', 'Lina'), ('e2', 'Noah'), ('e3', 'Phil'), ('e4', 'Zoe'), ('e6', 'Ann')) p(who, name);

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
CREATE FUNCTION pg_temp.err(p_code text, p_message text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('code', p_code, 'message', p_message, 'detail', '', 'hint', '')
$$;

INSERT INTO public.rooms (id, name, creator_id) VALUES ('40000000-0000-4000-8000-0000000000e1', 'Room A', '00000000-0000-4000-8000-0000000000e1');
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at)
SELECT ('50000000-0000-4000-8000-0000000000' || m.who)::uuid, '40000000-0000-4000-8000-0000000000e1',
  ('00000000-0000-4000-8000-0000000000' || m.who)::uuid, m.role, m.name, '2026-01-01T18:00:00Z'
FROM (VALUES ('e1', 'creator', 'Lina'), ('e2', 'member', 'Noah'), ('e3', 'member', 'Phil'), ('e6', 'member', 'Ann')) m(who, role, name);

-- A series of 12 episodes with a special (99), and another title.
INSERT INTO public.works (id, kind, title) VALUES
  ('10000000-0000-4000-8000-0000000000e1', 'series', 'Series'),
  ('10000000-0000-4000-8000-0000000000e2', 'series', 'Other');
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
SELECT ('20000000-0000-4000-8000-00000000e1' || lpad(n::text, 2, '0'))::uuid, '10000000-0000-4000-8000-0000000000e1', 'regular', 1, n, n
FROM generate_series(1, 12) n;
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal) VALUES
  ('20000000-0000-4000-8000-00000000e199', '10000000-0000-4000-8000-0000000000e1', 'special', 0, 1, NULL),
  ('20000000-0000-4000-8000-00000000e201', '10000000-0000-4000-8000-0000000000e2', 'regular', 1, 1, 1);

-- One recording as the app sends it. Episodes by their number.
CREATE FUNCTION pg_temp.alone(p_who text, p_key text, p_episodes text, p_cycle text DEFAULT NULL, p_work text DEFAULT 'e1')
RETURNS jsonb LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN r -> 0 ELSE r END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.record_solo_viewing(p_work_id => %L, p_episode_ids => %L, p_request_key => %L, p_catch_up_cycle_id => %L)',
    '10000000-0000-4000-8000-0000000000' || p_work,
    ARRAY(SELECT '20000000-0000-4000-8000-00000000' || p_work || lpad(e, 2, '0') FROM unnest(string_to_array(p_episodes, ' ')) e)::text, p_key, p_cycle) r
$$;
CREATE FUNCTION pg_temp.numbers(p_ids jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg(right(e, 2)::integer::text, ' ' ORDER BY n), '-') FROM jsonb_array_elements_text(p_ids) WITH ORDINALITY t(e, n)
$$;
-- In short: what the viewing covers now | what this recording added | new or known.
CREATE FUNCTION pg_temp.short(r jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN r ? 'code' THEN split_part(r ->> 'message', ':', 1) ELSE concat_ws(' | ', pg_temp.numbers(r -> 'episode_ids'),
    pg_temp.numbers(r -> 'added_episode_ids'), CASE WHEN (r ->> 'already_recorded')::boolean THEN 'known' ELSE 'new' END) END
$$;
-- Phil's gap, as Lina reads it.
CREATE FUNCTION pg_temp.gap(p_cycle text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.numbers(m -> 'outstanding_episode_ids')
  FROM jsonb_array_elements(pg_temp.as_('e1', 'SELECT * FROM public.get_cycle_progress(%L)', p_cycle)) m
  WHERE m ->> 'display_name' = 'Phil'
$$;
-- Everything of the room that a solo viewing must leave alone, as Lina reads it.
CREATE FUNCTION pg_temp.room(p_cycle text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_array(
    pg_temp.as_('e1', 'SELECT * FROM public.list_room_sessions(%L, NULL)', '40000000-0000-4000-8000-0000000000e1'),
    pg_temp.as_('e1', 'SELECT public.get_cycle_resume(%L)', p_cycle),
    pg_temp.as_('e1', 'SELECT * FROM public.get_cycle_progress(%L) WHERE display_name <> %L', p_cycle, 'Phil'))
$$;
CREATE FUNCTION pg_temp.written() RETURNS text LANGUAGE sql AS $$
  SELECT format('%s viewings, %s covered, %s recordings', (SELECT count(*) FROM public.viewings),
    (SELECT count(*) FROM public.viewing_episode_coverage), (SELECT count(*) FROM public.solo_recordings))
$$;

-- ---------------------------------------------------------------------------
-- 1. A series watched alone over several evenings
-- ---------------------------------------------------------------------------

SELECT pg_temp.alone('e4', 'z1', '3 1 2') AS z1 \gset
SELECT is(pg_temp.short(:'z1'), '1 2 3 | 1 2 3 | new', 'the first evening opens the viewing; episodes come in order');
SELECT pg_temp.alone('e4', 'z2', '4 5') AS z2 \gset
SELECT is(pg_temp.short(:'z2'), '1 2 3 4 5 | 4 5 | new', 'the second joins it, and says what it added');
SELECT is(pg_temp.short(pg_temp.alone('e4', 'z3', '5 6 99')), '1 2 3 4 5 6 99 | 6 99 | new', 'an episode already there adds nothing; a special counts, after the others');
SELECT is(pg_temp.short(pg_temp.alone('e4', 'z4', '1 6')), '1 2 3 4 5 6 99 | - | new', 'only episodes already seen: nothing added, and the answer says so');
SELECT is(
  (SELECT format('%s, %s', count(*), bool_and(id = (:'z1'::jsonb ->> 'viewing_id')::uuid)) FROM public.viewings WHERE member_id = '00000000-0000-4000-8000-0000000000e4'),
  '1, t', 'four evenings are one viewing'
);
SELECT is(pg_temp.short(pg_temp.alone('e4', 'z5', '1', NULL, 'e2')), '1 | 1 | new', 'another title has its own viewing');
SELECT is(
  (SELECT count(DISTINCT c.recorded_at)::integer FROM public.viewing_episode_coverage c WHERE c.viewing_id = (:'z1'::jsonb ->> 'viewing_id')::uuid) > 1,
  true, 'each episode keeps its own date'
);

-- ---------------------------------------------------------------------------
-- 2. Sent again
-- ---------------------------------------------------------------------------

SELECT pg_temp.written() AS before \gset
SELECT is(pg_temp.short(pg_temp.alone('e4', 'z1', '2 3 1 1')), '1 2 3 4 5 6 99 | 1 2 3 | known', 'the same key and episodes: known, with what it had added and what the viewing covers now');
SELECT is(pg_temp.short(pg_temp.alone('e4', 'z4', '6 1')), '1 2 3 4 5 6 99 | - | known', 'a recording that added nothing still says so');
SELECT is(
  ARRAY[pg_temp.short(pg_temp.alone('e4', 'z1', '1 2')), pg_temp.short(pg_temp.alone('e4', 'z1', '1', NULL, 'e2'))],
  ARRAY['request_key_conflict', 'request_key_conflict'], 'the same key with other episodes or another title is a conflict'
);
SELECT is(
  ARRAY[pg_temp.short(pg_temp.alone('e4', NULL, '1')), pg_temp.short(pg_temp.alone('e4', '  ', '1')), pg_temp.short(pg_temp.alone('e4', repeat('k', 201), '1')),
    pg_temp.short(pg_temp.alone('e4', 'z9', '')), pg_temp.short(pg_temp.alone('e4', 'z9', '50'))],
  ARRAY['request_key_required', 'request_key_required', 'request_key_too_long', 'episodes_required', 'invalid_solo_episodes'],
  'a key up to 200 characters, and episodes of this title, are required'
);
SELECT is(pg_temp.written(), :'before', 'none of these wrote anything');
SELECT is(pg_temp.short(pg_temp.alone('e4', repeat('k', 200), '1')), '1 2 3 4 5 6 99 | - | new', '200 characters are accepted');
SELECT is(pg_temp.short(pg_temp.alone('e2', 'z1', '9')), '9 | 9 | new', 'someone else can use the same key, for a viewing of their own');

-- As the migration copies a recording made before it, when a key had no limit.
WITH v AS (
  INSERT INTO public.viewings (kind, member_id, work_id)
  VALUES ('solo', '00000000-0000-4000-8000-0000000000e2', '10000000-0000-4000-8000-0000000000e2')
  RETURNING id, member_id, work_id
), c AS (
  INSERT INTO public.solo_recordings (member_id, request_key, request_payload_hash, viewing_id, work_id, added_episode_ids)
  SELECT member_id, repeat('o', 300), public.canonical_uuid_array_hash(work_id::text || ':', '{20000000-0000-4000-8000-00000000e201}'), id, work_id, '{20000000-0000-4000-8000-00000000e201}' FROM v
)
SELECT id AS old_viewing FROM v \gset
INSERT INTO public.viewing_episode_coverage (viewing_id, work_id, episode_id, source)
VALUES (:'old_viewing', '10000000-0000-4000-8000-0000000000e2', '20000000-0000-4000-8000-00000000e201', 'solo');
SELECT is(pg_temp.short(pg_temp.alone('e2', repeat('o', 300), '1', NULL, 'e2')), '1 | 1 | known', 'a longer key recorded before the limit still answers');

-- ---------------------------------------------------------------------------
-- 3. Beside a room: S6 and S7 of #1
-- ---------------------------------------------------------------------------

SELECT pg_temp.as_('e1', 'SELECT * FROM public.confirm_watch_session(%L, %L, NULL, %L, %L, %L, 1)', '40000000-0000-4000-8000-0000000000e1', '10000000-0000-4000-8000-0000000000e1', 's1',
  ARRAY(SELECT id FROM public.episodes WHERE work_id = '10000000-0000-4000-8000-0000000000e1' AND ordinal BETWEEN 6 AND 9)::text, '{50000000-0000-4000-8000-0000000000e1}') -> 0 ->> 'cycle_id' AS cycle \gset
SELECT is(pg_temp.gap(:'cycle'), '6 7 8 9', 'the room watched 6-9 without Phil');
SELECT pg_temp.room(:'cycle') AS room \gset

SELECT pg_temp.alone('e3', 'p1', '1 2 3 4 5 6 7 8 9 10') AS p1 \gset
SELECT is(pg_temp.gap(:'cycle'), '6 7 8 9', 'S7: having seen everything for himself leaves his gap in the room');
SELECT pg_temp.alone('e3', 'p2', '7 6', :'cycle') AS p2 \gset
SELECT is(pg_temp.short(:'p2') || ' / ' || pg_temp.gap(:'cycle'), '6 7 | 6 7 | new / 8 9', 'S6: a catch-up attached to the room leaves 8-9');
SELECT is(pg_temp.short(pg_temp.alone('e3', 'p3', '7 8', :'cycle')) || ' / ' || pg_temp.gap(:'cycle'), '7 8 | 7 8 | new / 9', 'a second catch-up is a viewing of its own; an episode in both counts once');
SELECT is(pg_temp.short(pg_temp.alone('e3', 'p4', '11')), '1 2 3 4 5 6 7 8 9 10 11 | 11 | new', 'an evening for himself joins his own viewing, never a catch-up');
SELECT is(
  (SELECT string_agg(k || ' ' || n, ', ' ORDER BY k) FROM (
    SELECT CASE WHEN kind = 'room' THEN 'room' WHEN catch_up_target_viewing_id IS NULL THEN 'alone' ELSE 'attached' END AS k, count(*) AS n
    FROM public.viewings WHERE member_id = '00000000-0000-4000-8000-0000000000e3' GROUP BY 1) v),
  'alone 1, attached 2, room 1', 'the two kinds stay apart, with one viewing in the room'
);
SELECT is(pg_temp.room(:'cycle'), :'room'::jsonb, 'sessions, who was there, resume point and everyone else''s progress have not moved');
SELECT is(
  ARRAY[pg_temp.short(pg_temp.alone('e3', 'p2', '6 7')), pg_temp.short(pg_temp.alone('e3', 'p2', '6 7', :'cycle'))],
  ARRAY['request_key_conflict', '6 7 | 6 7 | known'], 'one key cannot be both for himself and for the room'
);

-- ---------------------------------------------------------------------------
-- 4. Who sees it, and who is refused
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[
    pg_temp.as_('e1', 'SELECT id FROM public.viewings WHERE member_id <> %L', '00000000-0000-4000-8000-0000000000e1'),
    pg_temp.as_('e1', 'SELECT c.episode_id FROM public.viewing_episode_coverage c WHERE c.source = %L', 'solo'),
    pg_temp.as_('e4', 'SELECT id FROM public.viewings WHERE member_id <> %L', '00000000-0000-4000-8000-0000000000e4')],
  ARRAY['[]', '[]', '[]']::jsonb[], 'neither the creator of the room nor someone outside reads another person''s solo viewings'
);
SELECT is(
  ARRAY(SELECT pg_temp.run_as(w, sql) ->> 'message' FROM (VALUES ('00000000-0000-4000-8000-0000000000e3'::uuid), (NULL)) p(w),
    (VALUES ('SELECT viewing_id FROM public.solo_recordings'), ('DELETE FROM public.solo_recordings'), ('INSERT INTO public.solo_recordings DEFAULT VALUES')) q(sql)),
  array_fill('permission denied for table solo_recordings'::text, ARRAY[6]), 'the table of keys is closed, to its owner too'
);
SELECT is(
  ARRAY[pg_temp.short(pg_temp.alone('e4', 'x', '6', :'cycle')), pg_temp.short(pg_temp.alone('e3', 'x', '6', '99999999-0000-4000-8000-000000000000')),
    pg_temp.short(pg_temp.alone('e3', 'x', '1', :'cycle', 'e2')), pg_temp.short(pg_temp.alone('e6', 'x', '6')),
    pg_temp.run_as(NULL, 'SELECT * FROM public.record_solo_viewing(NULL, NULL, NULL)') ->> 'message'],
  ARRAY['room_unavailable', 'room_unavailable', 'room_unavailable', 'not_authenticated', 'permission denied for function record_solo_viewing'],
  'outsider, unknown viewing of the room, that of another title, anonymous sign-in and nobody'
);
SELECT is(
  (SELECT string_agg(p.oid::regprocedure::text, ' ') FROM pg_proc p WHERE p.proname = 'record_solo_viewing' AND p.pronamespace = 'public'::regnamespace),
  'record_solo_viewing(uuid,uuid[],text,uuid,uuid)', 'one version is left: none takes a caller ID'
);

-- A failure midway leaves nothing.
CREATE FUNCTION pg_temp.boom() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'boom'; END $$;
CREATE TRIGGER boom BEFORE INSERT ON public.solo_recordings FOR EACH ROW EXECUTE FUNCTION pg_temp.boom();
SELECT pg_temp.written() AS before \gset
SELECT is(pg_temp.short(pg_temp.alone('e2', 'n1', '6', :'cycle')) || ', ' || pg_temp.written(), 'boom, ' || :'before', 'a failure at the last step leaves no viewing, no episode and no key');
DROP TRIGGER boom ON public.solo_recordings;

SELECT pg_temp.as_('e1', 'SELECT * FROM public.remove_member(%L, %L)', '40000000-0000-4000-8000-0000000000e1', '50000000-0000-4000-8000-0000000000e3') AS removed \gset
SELECT is(
  ARRAY[pg_temp.short(pg_temp.alone('e3', 'p2', '6 7', :'cycle')), pg_temp.short(pg_temp.alone('e3', 'p9', '9', :'cycle')), pg_temp.short(pg_temp.alone('e3', 'p5', '12'))],
  ARRAY['6 7 | 6 7 | known', 'room_unavailable', '1 2 3 4 5 6 7 8 9 10 11 12 | 12 | new'],
  'once removed: his own recording is still his, no new catch-up, and he goes on alone'
);

-- ---------------------------------------------------------------------------
-- 5. What the tables refuse by themselves
-- ---------------------------------------------------------------------------

SELECT is(
  (SELECT string_agg(conname, ' ' ORDER BY conname) FROM pg_constraint WHERE conrelid = 'public.viewings'::regclass AND contype <> 'n'),
  'viewings_catch_up_target_fk viewings_cycle_fk viewings_id_member_id_work_id_kind_key viewings_id_work_id_key viewings_kind_check viewings_member_id_fkey viewings_membership_fk viewings_no_self_link_chk viewings_pkey viewings_rating_check viewings_rating_chk viewings_room_fields_chk viewings_work_id_fkey',
  'viewings keeps every constraint that did not concern the key, and has those of the rating'
);
SELECT is(
  (SELECT regexp_replace(pg_get_constraintdef(oid), '[()]|::text', '', 'g') FROM pg_constraint WHERE conname = 'viewings_room_fields_chk'),
  'CHECK kind = ''room'' AND room_id IS NOT NULL AND cycle_id IS NOT NULL AND membership_id IS NOT NULL AND catch_up_target_viewing_id IS NULL OR kind = ''solo'' AND room_id IS NULL AND cycle_id IS NULL AND membership_id IS NULL',
  'and the one written again still asks for a room, a cycle and an admission, or none'
);
SELECT throws_ok(
  format($$ INSERT INTO public.viewings (kind, member_id, work_id, room_id) VALUES ('solo', '00000000-0000-4000-8000-0000000000e2', '10000000-0000-4000-8000-0000000000e1', '40000000-0000-4000-8000-0000000000e1') $$),
  '23514', 'new row for relation "viewings" violates check constraint "viewings_room_fields_chk"', 'a solo viewing cannot carry a room'
);
SELECT throws_ok(
  format($$ UPDATE public.viewings SET kind = 'room', room_id = '40000000-0000-4000-8000-0000000000e1', cycle_id = %L, membership_id = '50000000-0000-4000-8000-0000000000e3' WHERE id = %L $$, :'cycle', :'p2'::jsonb ->> 'viewing_id'),
  '23514', 'new row for relation "viewings" violates check constraint "viewings_room_fields_chk"', 'a room viewing cannot be a catch-up'
);
SELECT throws_ok(
  format($$ INSERT INTO public.solo_recordings (member_id, request_key, request_payload_hash, viewing_id, work_id, added_episode_ids)
    VALUES ('00000000-0000-4000-8000-0000000000e2', 'stolen', repeat('0', 64), %L, '10000000-0000-4000-8000-0000000000e1', '{}') $$, :'p1'::jsonb ->> 'viewing_id'),
  '23503', NULL, 'a recording cannot name another person than the owner of the viewing'
);

-- The erasure by hand (#67) deletes a person's viewings, and does not name the keys.
DELETE FROM public.viewing_episode_coverage WHERE viewing_id IN (SELECT id FROM public.viewings WHERE member_id = '00000000-0000-4000-8000-0000000000e3');
DELETE FROM public.viewings WHERE member_id = '00000000-0000-4000-8000-0000000000e3' AND catch_up_target_viewing_id IS NOT NULL;
DELETE FROM public.viewings WHERE member_id = '00000000-0000-4000-8000-0000000000e3';
SELECT is(
  (SELECT string_agg(DISTINCT right(member_id::text, 2), ' ') FROM public.solo_recordings), 'e2 e4',
  'a person''s recordings go with their viewings, and nobody else''s'
);

SELECT * FROM finish();

ROLLBACK;
