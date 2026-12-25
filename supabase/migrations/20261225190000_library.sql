-- #21: a person's own list of titles, with the status they give each one.
--
-- The progress is computed from their viewings each time it is read, and stored nowhere.
-- To undo by hand: drop the three functions, then the table. The statuses are lost.

CREATE TABLE public.library_entries (
  member_id uuid NOT NULL REFERENCES public.profiles (id) ON DELETE RESTRICT,
  work_id uuid NOT NULL REFERENCES public.works (id) ON DELETE RESTRICT,
  status text NOT NULL
    CHECK (status IN ('planned', 'watching', 'on_hold', 'completed', 'dropped')),
  PRIMARY KEY (member_id, work_id)
);
ALTER TABLE public.library_entries ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.library_entries FROM PUBLIC, anon, authenticated;

-- Adds the title or changes its status; the last call wins. Also the way to undo a removal.
CREATE FUNCTION public.set_library_status(p_work_id uuid, p_status text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.works w WHERE w.id = p_work_id) THEN
    RAISE EXCEPTION 'work_unavailable' USING ERRCODE = 'invalid_parameter_value';
  END IF;
  IF p_status IS NULL
     OR p_status NOT IN ('planned', 'watching', 'on_hold', 'completed', 'dropped') THEN
    RAISE EXCEPTION 'library_status_invalid' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  INSERT INTO public.library_entries AS e (member_id, work_id, status)
  VALUES (v_actor_id, p_work_id, p_status)
  ON CONFLICT (member_id, work_id) DO UPDATE SET status = EXCLUDED.status;
END;
$$;

-- False when the title was not in the list. No viewing is touched.
CREATE FUNCTION public.remove_from_library(p_work_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
BEGIN
  DELETE FROM public.library_entries e
  WHERE e.member_id = v_actor_id AND e.work_id = p_work_id;
  RETURN FOUND;
END;
$$;

-- The caller's list, or one title of it. p_work_id: NULL for the whole list.
-- seen_count: distinct episodes of all the caller's viewings, alone or in any room.
-- episode_count: NULL when it is not known, as on the title page: no numbered episode,
-- or a season without any. Specials are in neither.
CREATE FUNCTION public.list_library(p_work_id uuid)
RETURNS TABLE (work_id uuid, status text, seen_count integer, episode_count integer)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
BEGIN
  RETURN QUERY
  SELECT l.work_id, l.status,
    (
      SELECT pg_catalog.count(DISTINCT c.episode_id)::integer
      FROM public.viewings v
      JOIN public.viewing_episode_coverage c ON c.viewing_id = v.id
      JOIN public.episodes e ON e.id = c.episode_id
      WHERE v.member_id = v_actor_id
        AND v.work_id = l.work_id
        AND e.ordinal IS NOT NULL
    ),
    CASE WHEN NOT EXISTS (
      SELECT 1 FROM public.segments s
      WHERE s.work_id = l.work_id
        AND NOT s.is_specials
        AND NOT EXISTS (
          SELECT 1 FROM public.episodes e
          WHERE e.work_id = s.work_id AND e.segment_id = s.id
        )
    ) THEN (
      SELECT NULLIF(pg_catalog.count(*), 0)::integer
      FROM public.episodes e
      WHERE e.work_id = l.work_id AND e.ordinal IS NOT NULL
    ) END
  FROM public.library_entries l
  WHERE l.member_id = v_actor_id
    AND (p_work_id IS NULL OR l.work_id = p_work_id)
  ORDER BY l.work_id;
END;
$$;

GRANT EXECUTE ON FUNCTION
  public.set_library_status(uuid, text),
  public.remove_from_library(uuid),
  public.list_library(uuid)
TO authenticated;
