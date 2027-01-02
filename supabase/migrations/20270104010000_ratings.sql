-- #55: a person's rating of one of their own viewings.
--
-- The rating is on the viewing: another context is another viewing, so another rating. It is
-- erased with it. Only its owner reads it, through list_viewings: the column is not granted.
-- To undo by hand: drop rate_viewing and list_viewings, run list_viewings of 20270102010000
-- again with its grant, then drop the column. Every rating is lost.

ALTER TABLE public.viewings
  ADD COLUMN rating smallint CHECK (rating BETWEEN 1 AND 10),
  -- A catch-up is part of the viewing of the room it serves.
  ADD CONSTRAINT viewings_rating_chk CHECK (rating IS NULL OR catch_up_target_viewing_id IS NULL);

-- Gives, changes or, with null, removes the caller's rating of a viewing.
CREATE FUNCTION public.rate_viewing(p_viewing_id uuid, p_rating integer)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
  v_viewing public.viewings;
BEGIN
  IF p_rating NOT BETWEEN 1 AND 10 THEN
    RAISE EXCEPTION 'rating_invalid' USING ERRCODE = 'check_violation';
  END IF;

  SELECT * INTO v_viewing
  FROM public.viewings v
  WHERE v.id = p_viewing_id
    AND v.member_id = v_actor_id
    AND v.catch_up_target_viewing_id IS NULL;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'viewing_unavailable' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  -- Once the person has left or the room is archived, the rating no longer moves (#55). Read
  -- again under the lock: the admission of this viewing, and whether the person is blocked.
  IF v_viewing.kind = 'room' THEN
    PERFORM public.lock_room_as_member(v_viewing.room_id);
    IF NOT EXISTS (
      SELECT 1 FROM public.memberships m
      WHERE m.id = v_viewing.membership_id
        AND m.ended_at IS NULL
        AND m.room_id IN (SELECT public.my_active_room_ids())
    ) THEN
      RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
    END IF;
  END IF;

  -- Emptied by a correction or a deletion, it is not listed either.
  IF NOT EXISTS (
    SELECT 1 FROM public.viewings part
    JOIN public.viewing_episode_coverage c ON c.viewing_id = part.id
    WHERE v_viewing.id IN (part.id, part.catch_up_target_viewing_id)
  ) THEN
    RAISE EXCEPTION 'viewing_unavailable' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  UPDATE public.viewings v SET rating = p_rating WHERE v.id = v_viewing.id;
END;
$$;
GRANT EXECUTE ON FUNCTION public.rate_viewing(uuid, integer) TO authenticated;

-- As in 20270102010000_rewatch.sql, and the rating.
DROP FUNCTION public.list_viewings(uuid);
CREATE FUNCTION public.list_viewings(p_work_id uuid)
RETURNS TABLE (
  viewing_id uuid,
  viewing_number integer,
  kind text,
  room_id uuid,
  room_name text,
  cycle_number integer,
  first_recorded_at timestamptz,
  last_recorded_at timestamptz,
  episode_ids uuid[],
  missed_episode_ids uuid[],
  rating integer,
  can_rate boolean
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
#variable_conflict use_column
DECLARE
  v_actor_id uuid := public.require_actor_id();
BEGIN
  RETURN QUERY
  WITH mine AS (
    SELECT v.id, v.kind, v.room_id, v.cycle_id, v.membership_id, v.created_at, v.rating,
      pg_catalog.min(c.recorded_at) AS first_at,
      pg_catalog.max(c.recorded_at) AS last_at,
      pg_catalog.array_agg(c.episode_id) AS covered
    FROM public.viewings part
    JOIN public.viewings v ON v.id = COALESCE(part.catch_up_target_viewing_id, part.id)
    JOIN public.viewing_episode_coverage c ON c.viewing_id = part.id
    WHERE part.member_id = v_actor_id
      AND part.work_id = p_work_id
    GROUP BY v.id
  )
  SELECT mine.id,
    (pg_catalog.row_number() OVER (ORDER BY mine.first_at, mine.created_at, mine.id))::integer,
    mine.kind, r.id, r.name, cc.cycle_number, mine.first_at, mine.last_at,
    ARRAY(
      SELECT e.id FROM public.episodes e
      WHERE e.id = ANY (mine.covered)
      ORDER BY e.ordinal NULLS LAST, e.id
    ),
    CASE WHEN r.archived_at IS NULL AND cc.closed_at IS NULL AND m.ended_at IS NULL AND m.id IS NOT NULL
      THEN public.get_membership_catch_up_episode_ids(cc.id, m.id) END,
    mine.rating::integer,
    -- As rate_viewing decides it.
    mine.kind = 'solo' OR (r.id IS NOT NULL AND r.archived_at IS NULL AND m.ended_at IS NULL)
  FROM mine
  LEFT JOIN public.collective_cycles cc ON cc.id = mine.cycle_id
  LEFT JOIN public.memberships m ON m.id = mine.membership_id
  LEFT JOIN public.rooms r
    ON r.id = mine.room_id AND r.id IN (SELECT public.my_active_room_ids())
  ORDER BY 2 DESC;
END;
$$;
GRANT EXECUTE ON FUNCTION public.list_viewings(uuid) TO authenticated;
