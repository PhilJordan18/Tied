-- #11, slice 3: a title with very long names, for tool/real_journeys.sh web catalog only.
-- Run after supabase/demo/seed.sql, on the disposable stack. Never a seed of its own:
-- the title is made up, and no title of the demo has a poster, as here.
-- Zoé gets a room of her own with it, one evening of 1–2, and it in her list.
BEGIN;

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

DO $$
DECLARE
  -- Long names of real light novel adaptations run near 120 characters; these go
  -- past them, with one word longer than a phone line.
  v_en text := 'The Extraordinarily Long and Entirely Made-Up Chronicle of a Volleyball Club That '
    || 'Practised Every Single Evening Until the Gymnasium Lights Went Out: Supercalifragilisticexpialidocious Edition';
  v_fr text := 'La chronique extraordinairement longue et entièrement inventée d''un club de volley '
    || 'qui s''entraînait chaque soir jusqu''à l''extinction des lumières du gymnase : édition anticonstitutionnellement intégrale';
  v_work uuid;
  v_room text;
  v_entry text;
BEGIN
  SET LOCAL ROLE service_role;
  v_work := (public.catalog_import_work(payload => jsonb_build_object(
    'provider', 'tmdb', 'external_kind', 'tv', 'external_id', 'demo-long', 'fetched_at', now(),
    'work', jsonb_build_object('kind', 'series', 'title', v_en, 'title_fr', v_fr, 'original_title', NULL,
      'first_date', '2020-01-10', 'poster_path', NULL, 'airing', false),
    'segments', jsonb_build_array(jsonb_build_object('season_number', 1, 'external_id', 'demo-long-s1')),
    'episodes', (SELECT jsonb_agg(jsonb_build_object('external_id', 'demo-long-e1-' || n, 'kind', 'regular',
      'season_number', 1, 'episode_number', n, 'air_date', DATE '2020-01-10' + 7 * n, 'runtime_minutes', 24))
      FROM generate_series(1, 12) n))) ->> 'work_id')::uuid;
  RESET ROLE;

  v_room := pg_temp.as_('zoe', 'create_room(%L, %L)', 'demo-long-room', 'Soirée longue') ->> 'id';
  v_entry := pg_temp.as_('zoe', 'propose_title(%L, %L)', v_room, v_work::text) ->> 'entry_id';
  PERFORM pg_temp.as_('zoe', 'propose_title(%L, %L)', v_room,
    (SELECT id::text FROM public.works WHERE title = 'I Want to Eat Your Pancreas'));
  PERFORM pg_temp.as_('zoe', 'start_title(%L, %L)', v_room, v_entry);
  PERFORM pg_temp.as_('zoe', 'confirm_watch_session(%L, %L, NULL, %L, %L, %L, 1)', v_room, v_work::text, 'demo-long-1',
    (SELECT array_agg(e.id ORDER BY e.ordinal)::text FROM public.episodes e WHERE e.work_id = v_work AND e.ordinal <= 2),
    (SELECT pg_temp.as_('zoe', '(SELECT array_agg(m.membership_id)::text AS ids FROM public.list_room_members(%L) m)', v_room) ->> 'ids'));
  PERFORM pg_temp.as_('zoe', 'set_library_status(%L, %L)', v_work::text, 'watching');
END;
$$;

-- #42: in Nous deux, Phil's two titles then Lina's, for one alternation.
-- After: The Dumpster Battle (Phil), Pancreas (Lina), Haikyu!! (Phil).
DO $$
DECLARE
  v_room text := (SELECT id::text FROM public.rooms WHERE name = 'Nous deux');
  v_entry text;
BEGIN
  v_entry := pg_temp.as_('phil', 'propose_title(%L, %L)', v_room,
    (SELECT id::text FROM public.works WHERE title = 'Haikyu!!')) ->> 'entry_id';
  PERFORM pg_temp.as_('phil', 'move_title(%L, %L, %L)', v_room,
    (SELECT e.id::text FROM public.playlist_entries e JOIN public.works w ON w.id = e.work_id
     WHERE e.room_id = v_room::uuid AND w.title = 'I Want to Eat Your Pancreas'), v_entry);
END;
$$;

COMMIT;
