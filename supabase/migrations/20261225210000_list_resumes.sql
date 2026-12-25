-- #22: what Home offers to resume, in one call. One card per room, one per title watched
-- alone, the latest activity first.
-- To undo by hand: drop the function and the two indexes. Nothing is lost.

-- Read once per room and per call: without them, each read goes through the sessions and
-- the viewings of everybody.
CREATE INDEX watch_sessions_cycle_idx ON public.watch_sessions (cycle_id);
CREATE INDEX viewings_catch_up_idx ON public.viewings (catch_up_target_viewing_id)
  WHERE catch_up_target_viewing_id IS NOT NULL;

-- Room cards: every room the caller is in now, archived ones apart; never cut by a limit.
--   work_id to resume_ordinal: the title in progress, as get_current_title gives it.
--   next_*: the first ready title of list_playlist, when there is nothing to resume.
--   missed_ordinals: the caller's own gap, while it can still be caught up.
--   last_activity_at: the latest session confirmed in the room, whatever the title.
-- Solo cards (room_id empty): the latest solo viewing of each title, with a next episode;
--   50 at most. Its date is that of the latest episode added.
-- Same date: rooms first. Rooms without a session come last, the latest joined first.
CREATE FUNCTION public.list_resumes()
RETURNS TABLE (
  room_id uuid,
  room_name text,
  member_count integer,
  work_id uuid,
  cycle_id uuid,
  state text,
  resume_ordinal integer,
  missed_ordinals integer[],
  next_entry_id uuid,
  next_work_id uuid,
  last_activity_at timestamptz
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
  WITH room_cards AS (
    SELECT r.id AS room_id, r.name, m.started_at AS joined_at,
      (
        SELECT pg_catalog.count(*)::integer FROM public.memberships o
        WHERE o.room_id = r.id AND o.ended_at IS NULL
      ) AS member_count,
      t.work_id, t.cycle_id, t.state, t.resume_ordinal,
      ARRAY(
        SELECT e.ordinal
        FROM public.collective_cycles cc
        CROSS JOIN LATERAL pg_catalog.unnest(
          public.get_membership_catch_up_episode_ids(cc.id, m.id)
        ) AS missed(id)
        JOIN public.episodes e ON e.id = missed.id
        WHERE cc.id = t.cycle_id AND cc.closed_at IS NULL
        ORDER BY e.ordinal
      ) AS missed_ordinals,
      n.entry_id AS next_entry_id, n.work_id AS next_work_id,
      (
        SELECT pg_catalog.max(ws.confirmed_at) FROM public.watch_sessions ws
        WHERE ws.room_id = r.id
      ) AS last_activity_at
    FROM public.memberships m
    JOIN public.rooms r ON r.id = m.room_id
    LEFT JOIN LATERAL public.get_current_title(r.id) t ON true
    LEFT JOIN LATERAL (
      SELECT p.entry_id, p.work_id
      FROM public.list_playlist(r.id) WITH ORDINALITY AS p(
        entry_id, work_id, proposer, created_at, mine, can_withdraw, can_stop, state, place
      )
      WHERE p.state = 'ready' AND t.state IS DISTINCT FROM 'watching'
      ORDER BY p.place
      LIMIT 1
    ) n ON true
    WHERE m.member_id = v_actor_id
      AND m.ended_at IS NULL
      AND r.archived_at IS NULL
  ),
  latest AS (
    SELECT DISTINCT ON (v.work_id) v.id, v.work_id
    FROM public.viewings v
    WHERE v.member_id = v_actor_id
      AND v.kind = 'solo'
      AND v.catch_up_target_viewing_id IS NULL
    ORDER BY v.work_id, v.created_at DESC, v.id DESC
  ),
  seen AS (
    SELECT l.work_id, pg_catalog.max(c.recorded_at) AS last_activity_at,
      COALESCE(pg_catalog.max(e.ordinal), 0) AS last_ordinal
    FROM latest l
    JOIN public.viewing_episode_coverage c ON c.viewing_id = l.id
    JOIN public.episodes e ON e.id = c.episode_id
    GROUP BY l.work_id
  ),
  solo_cards AS (
    SELECT s.work_id, s.last_activity_at, x.ordinal
    FROM seen s
    CROSS JOIN LATERAL (
      SELECT pg_catalog.min(e.ordinal) AS ordinal
      FROM public.episodes e
      WHERE e.work_id = s.work_id AND e.ordinal > s.last_ordinal
    ) x
    WHERE x.ordinal IS NOT NULL
    ORDER BY s.last_activity_at DESC, s.work_id
    LIMIT 50
  ),
  cards AS (
    SELECT * FROM room_cards
    UNION ALL
    SELECT NULL, NULL, NULL, NULL, s.work_id, NULL, 'watching', s.ordinal, '{}',
      NULL, NULL, s.last_activity_at
    FROM solo_cards s
  )
  SELECT c.room_id, c.name, c.member_count, c.work_id, c.cycle_id, c.state,
    c.resume_ordinal, c.missed_ordinals, c.next_entry_id, c.next_work_id,
    c.last_activity_at
  FROM cards c
  ORDER BY c.last_activity_at DESC NULLS LAST, c.room_id IS NULL, c.joined_at DESC,
    c.room_id, c.work_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.list_resumes() TO authenticated;
