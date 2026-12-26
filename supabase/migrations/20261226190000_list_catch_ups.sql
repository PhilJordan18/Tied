-- #52: everything a person can still catch up, in all their rooms, in one call.
-- To undo by hand: drop the function. Nothing is lost.

-- The caller's own gaps, one row per room and title where something is left: rooms they
-- are in now, archived ones apart, and viewings still open, since a catch-up is refused
-- elsewhere. A row holds what record_solo_viewing needs to record it.
-- The latest session of the viewing first, then by room and title.
CREATE FUNCTION public.list_catch_ups()
RETURNS TABLE (
  room_id uuid,
  work_id uuid,
  cycle_id uuid,
  episode_ids uuid[],
  episode_ordinals integer[]
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
BEGIN
  RETURN QUERY
  -- Materialized: the gap is computed once per viewing, not once per use.
  WITH gaps AS MATERIALIZED (
    SELECT cc.room_id, cc.work_id, cc.id AS cycle_id,
      public.get_membership_catch_up_episode_ids(cc.id, m.id) AS episode_ids
    FROM public.memberships m
    JOIN public.rooms r ON r.id = m.room_id
    JOIN public.collective_cycles cc ON cc.room_id = m.room_id
    WHERE m.member_id = v_actor_id
      AND m.ended_at IS NULL
      AND r.archived_at IS NULL
      AND cc.closed_at IS NULL
  )
  SELECT g.room_id, g.work_id, g.cycle_id, g.episode_ids,
    ARRAY(
      SELECT e.ordinal
      FROM pg_catalog.unnest(g.episode_ids) WITH ORDINALITY AS missed(id, place)
      JOIN public.episodes e ON e.id = missed.id
      ORDER BY missed.place
    )
  FROM gaps g
  WHERE pg_catalog.cardinality(g.episode_ids) > 0
  ORDER BY (
    SELECT pg_catalog.max(ws.confirmed_at) FROM public.watch_sessions ws
    WHERE ws.cycle_id = g.cycle_id
  ) DESC, g.room_id, g.work_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.list_catch_ups() TO authenticated;
