-- #74: demo people, rooms and history for a LOCAL stack. Run by tool/demo_seed.sh;
-- never paste it into a hosted project.
-- Les Corbeaux is at step S1 of the acceptance scenario (#1).
--
-- The rows of auth.users are the only ones written here. Everything else goes through
-- the functions the app calls, as the person concerned; titles go through the one the
-- `catalog` Edge Function calls. Titles and episode counts are illustrative, as in
-- lib/data/fixtures/, and their external IDs are made up: nothing here is TMDB data.
-- One transaction: all or nothing. What it leaves is checked by check.sql.

BEGIN;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM auth.users WHERE email LIKE '%@example.test') THEN
    RAISE EXCEPTION 'The demo accounts are already in this database. Nothing was changed.';
  END IF;
END;
$$;

-- One call as a person, with the rights of a signed-in person. Returns its first row.
CREATE FUNCTION pg_temp.as_(p_who text, p_sql text, VARIADIC p_args text[] DEFAULT '{}') RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_row jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', jsonb_build_object(
    'sub', (SELECT u.id FROM auth.users u WHERE u.email = p_who || '@example.test'), 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  EXECUTE format('SELECT to_jsonb(r) FROM ' || p_sql || ' r', VARIADIC p_args) INTO v_row;
  RESET ROLE;
  RETURN v_row;
END;
$$;

-- A title, as the `catalog` function sends it. Blocks: 'season[/part]:first-last'; none for a film.
CREATE FUNCTION pg_temp.title(p_id text, p_title text, p_title_fr text, p_original text, p_date date, p_blocks text DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE
  v_payload jsonb;
  v_result jsonb;
BEGIN
  WITH block AS (
    SELECT m[1]::integer AS season, m[2]::integer AS part, m[3]::integer AS first, m[4]::integer AS last
    FROM regexp_matches(p_blocks, '(\d+)(?:/(\d+))?:(\d+)-(\d+)', 'g') m
  )
  SELECT jsonb_build_object(
    'provider', 'tmdb', 'external_kind', CASE WHEN p_blocks IS NULL THEN 'movie' ELSE 'tv' END,
    'external_id', p_id, 'fetched_at', now(),
    'work', jsonb_build_object('kind', CASE WHEN p_blocks IS NULL THEN 'film' ELSE 'series' END,
      'title', p_title, 'title_fr', p_title_fr, 'original_title', p_original,
      'first_date', p_date, 'poster_path', NULL, 'airing', false),
    'segments', COALESCE((SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('season_number', season, 'part_number', part,
      'external_id', CASE WHEN COALESCE(part, 1) = 1 THEN p_id || '-s' || season END))) FROM block), '[]'),
    'episodes', CASE WHEN p_blocks IS NULL
      THEN jsonb_build_array(jsonb_build_object('kind', 'film', 'air_date', p_date, 'runtime_minutes', 100))
      ELSE (SELECT jsonb_agg(jsonb_build_object('external_id', p_id || '-e' || season || '-' || n,
        'kind', CASE WHEN season = 0 THEN 'special' ELSE 'regular' END, 'season_number', season, 'part_number', part,
        'episode_number', n, 'air_date', p_date + season * 100 + n, 'runtime_minutes', 24))
        FROM block, generate_series(first, last) n) END)
  INTO v_payload;
  SET LOCAL ROLE service_role;
  v_result := public.catalog_import_work(payload => v_payload);
  RESET ROLE;
  RETURN v_result ->> 'work_id';
END;
$$;

CREATE FUNCTION pg_temp.episodes(p_work uuid, p_first integer, p_last integer) RETURNS text LANGUAGE sql AS $$
  SELECT array_agg(e.id ORDER BY e.ordinal)::text FROM public.episodes e
  WHERE e.work_id = p_work AND e.ordinal BETWEEN p_first AND p_last
$$;

-- Someone asks to join with the link, and the creator accepts.
CREATE FUNCTION pg_temp.join_room(p_who text, p_name text, p_creator text, p_token text) RETURNS void LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_creator, 'answer_join_request(%L, true, %L)',
    pg_temp.as_(p_who, 'request_to_join(%L)', p_token) ->> 'request_id', p_name)
$$;

-- The admissions of the people named, as someone in the room reads them.
CREATE FUNCTION pg_temp.members(p_who text, p_room text, p_names text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, '(SELECT array_agg(m.membership_id)::text AS ids FROM public.list_room_members(%L) m
    WHERE m.display_name = ANY (string_to_array(%L, '' '')))', p_room, p_names) ->> 'ids'
$$;

-- Already confirmed, with no password: Tied signs people in with a code. Auth reads
-- the token columns as text and fails on NULL.
INSERT INTO auth.users (
  instance_id, id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
  created_at, updated_at, confirmation_token, recovery_token, email_change, email_change_token_new
)
SELECT '00000000-0000-0000-0000-000000000000', gen_random_uuid(), 'authenticated', 'authenticated', who || '@example.test', '',
  now(), '{"provider": "email", "providers": ["email"]}', '{}', now(), now(), '', '', '', ''
FROM unnest(ARRAY['lina', 'noah', 'phil', 'sami', 'zoe']) who;

DO $$
DECLARE
  v_haikyu uuid := pg_temp.title('demo-haikyu', 'Haikyu!!', 'Haikyu!!', 'ハイキュー!!', '2014-04-06', '0:1-2 1:1-25 2:1-25 3:1-10 4:1-25');
  v_86 uuid := pg_temp.title('demo-86', '86 EIGHTY-SIX', '86 EIGHTY-SIX', '86―エイティシックス―', '2021-04-11', '1/1:1-11 1/2:12-23');
  v_pancreas uuid := pg_temp.title('demo-pancreas', 'I Want to Eat Your Pancreas', 'Je veux manger ton pancréas', '君の膵臓をたべたい', '2018-09-01');
  v_battle uuid := pg_temp.title('demo-battle', 'Haikyu!! The Dumpster Battle', 'Haikyu!! La Guerre des poubelles', NULL, '2024-02-16');
  v_room text;
  v_token text;
  v_entry text;
  v_cycle text;
BEGIN
  PERFORM pg_temp.as_(who, 'set_my_display_name(%L)', name)
  FROM (VALUES ('lina', 'Lina'), ('noah', 'Noah'), ('phil', 'Phil'), ('sami', 'Sami'), ('zoe', 'Zoé')) p(who, name);

  -- S7 of #1: Phil watched the whole series before, alone.
  PERFORM pg_temp.as_('phil', 'record_solo_viewing(%L, %L, %L)', v_haikyu::text, pg_temp.episodes(v_haikyu, 1, 85), 'demo-solo');

  -- Three people, S1 of #1: 1-5 watched together. Sami waits for an answer.
  v_room := pg_temp.as_('lina', 'create_room(%L, %L)', 'demo-room', 'Les Corbeaux') ->> 'id';
  v_token := pg_temp.as_('lina', 'create_invitation(%L)', v_room) ->> 'token';
  PERFORM pg_temp.join_room('noah', 'Noah', 'lina', v_token);
  PERFORM pg_temp.join_room('phil', 'Phil', 'lina', v_token);
  PERFORM pg_temp.as_('sami', 'request_to_join(%L)', v_token);
  v_entry := pg_temp.as_('lina', 'propose_title(%L, %L)', v_room, v_haikyu::text) ->> 'entry_id';
  PERFORM pg_temp.as_('noah', 'propose_title(%L, %L)', v_room, v_pancreas::text);
  PERFORM pg_temp.as_('lina', 'start_title(%L, %L)', v_room, v_entry);
  PERFORM pg_temp.as_('lina', 'confirm_watch_session(%L, %L, NULL, %L, %L, %L, 1)', v_room, v_haikyu::text, 'demo-1',
    pg_temp.episodes(v_haikyu, 1, 5), pg_temp.members('lina', v_room, 'Lina Noah Phil'));

  -- Two people: a history of two evenings, the second without Lina.
  v_room := pg_temp.as_('phil', 'create_room(%L, %L)', 'demo-room', 'Nous deux') ->> 'id';
  v_token := pg_temp.as_('phil', 'create_invitation(%L)', v_room) ->> 'token';
  PERFORM pg_temp.join_room('lina', 'Lina', 'phil', v_token);
  v_entry := pg_temp.as_('phil', 'propose_title(%L, %L)', v_room, v_86::text) ->> 'entry_id';
  PERFORM pg_temp.as_('lina', 'propose_title(%L, %L)', v_room, v_pancreas::text);
  PERFORM pg_temp.as_('phil', 'propose_title(%L, %L)', v_room, v_battle::text);
  PERFORM pg_temp.as_('phil', 'start_title(%L, %L)', v_room, v_entry);
  v_cycle := pg_temp.as_('phil', 'confirm_watch_session(%L, %L, NULL, %L, %L, %L, 1)', v_room, v_86::text, 'demo-1',
    pg_temp.episodes(v_86, 1, 2), pg_temp.members('phil', v_room, 'Lina Phil')) ->> 'cycle_id';
  PERFORM pg_temp.as_('phil', 'confirm_watch_session(%L, %L, %L, %L, %L, %L, 3)', v_room, v_86::text, v_cycle, 'demo-2',
    pg_temp.episodes(v_86, 3, 3), pg_temp.members('phil', v_room, 'Phil'));
END;
$$;

COMMIT;
