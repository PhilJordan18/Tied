-- #50: whether an evening whose answer never came back was saved, as the app asks it.
-- Synthetic records only; runs inside a rolled-back transaction. The wait for a save in
-- progress is in two_connections.sh.

BEGIN;

SELECT plan(11);

-- Lina created rooms A and B, Noah is in both. Zoe is in neither. Ann signed in
-- anonymously, and is in room A on purpose.
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('00000000-0000-4000-8000-0000000000a1', 'a1-confirm@example.test', '{"display_name":"Lina"}'),
  ('00000000-0000-4000-8000-0000000000a2', 'a2-confirm@example.test', '{"display_name":"Noah"}'),
  ('00000000-0000-4000-8000-0000000000a4', 'a4-confirm@example.test', '{"display_name":"Zoe"}'),
  ('00000000-0000-4000-8000-0000000000a6', NULL, '{"display_name":"Ann"}');
INSERT INTO public.works (id, kind, title) VALUES ('10000000-0000-4000-8000-0000000000a1', 'series', 'One');
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
SELECT ('20000000-0000-4000-8000-0000000000a' || n)::uuid, '10000000-0000-4000-8000-0000000000a1', 'regular', 1, n, n FROM generate_series(1, 3) n;
INSERT INTO public.rooms (id, name, creator_id) VALUES
  ('40000000-0000-4000-8000-0000000000a1', 'A', '00000000-0000-4000-8000-0000000000a1'),
  ('40000000-0000-4000-8000-0000000000a2', 'B', '00000000-0000-4000-8000-0000000000a1');
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at)
SELECT ('50000000-0000-4000-8000-0000000000' || r || w)::uuid, ('40000000-0000-4000-8000-0000000000a' || r)::uuid, ('00000000-0000-4000-8000-0000000000a' || w)::uuid,
  CASE w WHEN 1 THEN 'creator' ELSE 'member' END, 'P', '2026-01-01'
FROM (VALUES (1, 1), (1, 2), (1, 6), (2, 1), (2, 2)) m(r, w);

-- One statement as the person with these last two digits. Returns the rows, or the message
-- of the refusal.
CREATE FUNCTION pg_temp.as_(p_who text, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  v_rows text;
BEGIN
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', '00000000-0000-4000-8000-0000000000' || p_who, 'role', 'authenticated', 'is_anonymous', p_who = 'a6')::text, true);
  PERFORM set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-0000000000' || p_who, true);
  PERFORM set_config('role', 'authenticated', true);
  EXECUTE 'SELECT COALESCE(jsonb_agg(to_jsonb(q)), ''[]'') FROM (' || p_sql || ') q' INTO v_rows;
  PERFORM set_config('role', 'none', true);
  RETURN v_rows;
EXCEPTION WHEN OTHERS THEN
  RETURN SQLERRM;
END;
$$;
-- The evening of one person: a room, a key and an episode.
CREATE FUNCTION pg_temp.confirm(p_who text, p_room integer, p_key text, p_episode integer) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, format('SELECT session_id FROM public.confirm_watch_session(%1$L, %2$L, (SELECT id FROM public.collective_cycles WHERE room_id = %1$L), %3$L, %4$L, %5$L, %6$L)',
    '40000000-0000-4000-8000-0000000000a' || p_room, '10000000-0000-4000-8000-0000000000a1', p_key,
    '{20000000-0000-4000-8000-0000000000a' || p_episode || '}', '{50000000-0000-4000-8000-0000000000' || p_room || '1}', p_episode))
$$;
-- "saved", "null", or the message of the refusal. "saved" only for the session of this key.
CREATE FUNCTION pg_temp.ask(p_who text, p_room integer, p_key text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE
    WHEN r = (SELECT format('[{"id": "%s"}]', id) FROM public.watch_sessions WHERE room_id = ('40000000-0000-4000-8000-0000000000a' || p_room)::uuid AND confirmation_key = p_key) THEN 'saved'
    WHEN r = '[{"id": null}]' THEN 'null' ELSE r END
  FROM pg_temp.as_(p_who, format('SELECT public.get_confirmation(%L, %L) AS id', '40000000-0000-4000-8000-0000000000a' || p_room, p_key)) r
$$;

SELECT is(
  ARRAY(SELECT left(c, 15) FROM unnest(ARRAY[pg_temp.confirm('a2', 1, 'noah', 1), pg_temp.confirm('a1', 1, 'lina', 2), pg_temp.confirm('a1', 2, 'noah', 1)]) c),
  ARRAY['[{"session_id":', '[{"session_id":', '[{"session_id":'], 'three evenings are saved'
);
SELECT is(ARRAY[pg_temp.ask('a2', 1, 'noah'), pg_temp.ask('a1', 1, 'lina')], ARRAY['saved', 'saved'], 'a member and the creator find their own evening');
SELECT is(
  ARRAY[pg_temp.ask('a2', 1, 'lina'), pg_temp.ask('a1', 1, 'noah'), pg_temp.ask('a2', 1, 'unknown')], ARRAY['null', 'null', 'null'],
  'the evening of someone else and an unknown key: the same answer, for the creator too'
);
SELECT is(ARRAY[pg_temp.ask('a2', 2, 'noah'), pg_temp.ask('a1', 2, 'noah')], ARRAY['null', 'saved'], 'the same key in another room is another evening');
SELECT is(
  ARRAY[pg_temp.ask('a4', 1, 'noah'), pg_temp.ask('a4', 1, 'unknown'), pg_temp.ask('a4', 1, ''), pg_temp.ask('a4', 9, 'noah')],
  ARRAY['room_unavailable', 'room_unavailable', 'room_unavailable', 'room_unavailable'], 'someone outside learns nothing, not even that the room exists'
);
SELECT is(
  ARRAY[pg_temp.ask('a2', 1, NULL), pg_temp.ask('a2', 1, '  '), pg_temp.ask('a2', 1, repeat('k', 201)), pg_temp.ask('a2', 1, repeat('k', 200))],
  ARRAY['confirmation_key_required', 'confirmation_key_required', 'confirmation_key_too_long', 'null'], 'the keys confirm_watch_session refuses'
);
SELECT is(pg_temp.ask('a6', 1, 'noah'), 'not_authenticated', 'an anonymous sign-in');
SELECT is(has_function_privilege('anon', 'public.get_confirmation(uuid, text)', 'EXECUTE'), false, 'nobody signed in');

SELECT pg_temp.as_('a1', $q$ SELECT * FROM public.remove_member('40000000-0000-4000-8000-0000000000a1', '50000000-0000-4000-8000-000000000012') $q$);
SELECT is(ARRAY[pg_temp.ask('a2', 1, 'noah'), pg_temp.ask('a2', 1, 'unknown')], ARRAY['room_unavailable', 'room_unavailable'], 'removed: the same answer whatever the key');
INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('40000000-0000-4000-8000-0000000000a1', '00000000-0000-4000-8000-0000000000a2', 'P');
SELECT is(pg_temp.ask('a2', 1, 'noah'), 'saved', 'let in again: their own evening is still theirs');
UPDATE public.rooms SET archived_at = clock_timestamp() WHERE name = 'A';
SELECT is(ARRAY[pg_temp.ask('a2', 1, 'noah'), pg_temp.ask('a2', 1, 'unknown')], ARRAY['saved', 'null'], 'an archived room still answers');

SELECT * FROM finish();

ROLLBACK;
