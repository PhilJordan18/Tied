-- #26: a title someone dropped is not offered to them any more, and its gap is no reminder.
-- Both functions are as in 20261229021000_delete_session.sql, with the caller's own status
-- read where it says so. Nothing is stored, and nobody else's answer changes.
--
-- To go back: the same two functions from that file, after dropping list_catch_ups(), then its
-- grant. No row changes either way.

-- No solo card for a dropped title, left out before the 50 are counted. A room keeps its card,
-- without the caller's gap.
CREATE OR REPLACE FUNCTION public.list_resumes()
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
  last_activity_at timestamptz,
  signal text,
  new_episode_count integer,
  title_activity_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
  v_today date := (pg_catalog.now() AT TIME ZONE 'UTC')::date;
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
        WHERE ws.room_id = r.id AND ws.deleted_at IS NULL
      ) AS last_activity_at,
      (
        SELECT pg_catalog.max(ws.confirmed_at) FROM public.watch_sessions ws
        WHERE ws.cycle_id = t.cycle_id AND ws.deleted_at IS NULL
      ) AS title_activity_at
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
      AND NOT EXISTS (
        SELECT 1 FROM public.library_entries d
        WHERE d.member_id = v_actor_id AND d.work_id = v.work_id AND d.status = 'dropped'
      )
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
      NULL, NULL, s.last_activity_at, s.last_activity_at
    FROM solo_cards s
  )
  SELECT c.room_id, c.name, c.member_count, c.work_id, c.cycle_id, c.state,
    c.resume_ordinal,
    CASE WHEN l.status = 'dropped' THEN '{}' ELSE c.missed_ordinals END,
    c.next_entry_id, c.next_work_id,
    c.last_activity_at, g.signal,
    CASE WHEN g.signal = 'new_episodes' THEN f.episode_count END,
    c.title_activity_at
  FROM cards c
  LEFT JOIN public.library_entries l ON l.member_id = v_actor_id AND l.work_id = c.work_id
  CROSS JOIN LATERAL (
    SELECT pg_catalog.count(*)::integer AS episode_count, pg_catalog.max(e.air_date) AS latest,
      pg_catalog.bool_or(e.ordinal = c.resume_ordinal) AS resume_is_new
    FROM public.episodes e
    WHERE e.work_id = c.work_id
      AND e.ordinal >= c.resume_ordinal
      AND e.air_date > (c.title_activity_at AT TIME ZONE 'UTC')::date
      AND e.air_date <= v_today
  ) f
  CROSS JOIN LATERAL (
    SELECT CASE
      WHEN c.resume_ordinal IS NULL OR l.status = 'dropped' THEN NULL
      WHEN f.resume_is_new AND f.latest + 21 > v_today THEN 'new_episodes'
      WHEN l.status = 'on_hold' THEN NULL
      WHEN c.title_activity_at <= pg_catalog.now() - interval '21 days' THEN 'inactive'
    END AS signal
  ) g
  ORDER BY c.last_activity_at DESC NULLS LAST, c.room_id IS NULL, c.joined_at DESC,
    c.room_id, c.work_id;
END;
$$;

-- One more column, `dropped`: the rows stay, the room page and the catch-up page need them.
-- A new return type needs a new function, so the grant is given again.
DROP FUNCTION public.list_catch_ups();

CREATE FUNCTION public.list_catch_ups()
RETURNS TABLE (
  room_id uuid,
  work_id uuid,
  cycle_id uuid,
  episode_ids uuid[],
  episode_ordinals integer[],
  dropped boolean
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
  ),
  -- The numbers of every gap in one pass: one lookup per gap is a third slower. Both lists
  -- follow the ordinal, which is unique within a work. An empty gap has no row here.
  numbers AS (
    SELECT g.cycle_id, pg_catalog.array_agg(e.ordinal ORDER BY e.ordinal) AS ordinals
    FROM gaps g
    CROSS JOIN LATERAL pg_catalog.unnest(g.episode_ids) AS missed(id)
    JOIN public.episodes e ON e.id = missed.id
    GROUP BY g.cycle_id
  )
  SELECT g.room_id, g.work_id, g.cycle_id, g.episode_ids, n.ordinals,
    l.status IS NOT DISTINCT FROM 'dropped'
  FROM gaps g
  JOIN numbers n ON n.cycle_id = g.cycle_id
  LEFT JOIN public.library_entries l ON l.member_id = v_actor_id AND l.work_id = g.work_id
  ORDER BY (
    SELECT pg_catalog.max(ws.confirmed_at) FROM public.watch_sessions ws
    WHERE ws.cycle_id = g.cycle_id AND ws.deleted_at IS NULL
  ) DESC, g.room_id, g.work_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.list_catch_ups() TO authenticated;
