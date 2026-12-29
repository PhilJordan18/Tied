-- #23: why to come back to a title. Home's cards say that new episodes came out, or
-- that nothing was watched for 21 days, and airing titles are read again every day.
-- To undo by hand: drop list_resumes(), then run again its definition of
-- 20261225210000_list_resumes.sql, with its grant, and those of catalog_due_works() and
-- catalog_import_work() of 20261223200000_catalog_import.sql. Nothing is lost.

-- The return type changes: dropped, not replaced.
DROP FUNCTION public.list_resumes();

-- One signal at most per card, for the caller only:
--   new_episodes: all that was out at the last session had been seen, and more came out
--     since. A date without a time cannot tell which came first on the day itself.
--   inactive: an episode is waiting, and the last session is 21 days old or more.
--   title_activity_at: the last session of the viewing in progress, not of the room.
-- The caller's own status wins: dropped says nothing, on_hold only new episodes.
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
        WHERE ws.room_id = r.id
      ) AS last_activity_at,
      (
        SELECT pg_catalog.max(ws.confirmed_at) FROM public.watch_sessions ws
        WHERE ws.cycle_id = t.cycle_id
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
    c.resume_ordinal, c.missed_ordinals, c.next_entry_id, c.next_work_id,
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
      WHEN c.resume_ordinal IS NULL OR c.title_activity_at IS NULL OR l.status = 'dropped' THEN NULL
      WHEN f.resume_is_new AND f.latest + 21 > v_today THEN 'new_episodes'
      WHEN l.status = 'on_hold' THEN NULL
      WHEN c.title_activity_at <= pg_catalog.now() - interval '21 days' THEN 'inactive'
    END AS signal
  ) g
  ORDER BY c.last_activity_at DESC NULLS LAST, c.room_id IS NULL, c.joined_at DESC,
    c.room_id, c.work_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.list_resumes() TO authenticated;

-- The titles the 6-month limit makes due come first, open issue or not. Then the airing
-- ones somebody watches: 20 hours and not 24, or a daily call would skip every other day.
CREATE OR REPLACE FUNCTION public.catalog_due_works("limit" integer)
RETURNS TABLE (work_id uuid, external_kind text, external_id text, refresh_due_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT m.work_id, m.external_kind, m.external_id, m.refresh_due_at
  FROM public.external_mappings m
  JOIN public.works w ON w.id = m.work_id
  LEFT JOIN public.catalog_refresh_issues i ON i.work_id = m.work_id AND i.resolved_at IS NULL
  WHERE m.provider = 'tmdb' AND m.entity_type = 'work' AND (
    m.refresh_due_at <= now()
    OR w.airing AND m.fetched_at < now() - interval '20 hours' AND (
      EXISTS (SELECT 1 FROM public.collective_cycles cc WHERE cc.work_id = m.work_id)
      OR EXISTS (SELECT 1 FROM public.viewings v WHERE v.work_id = m.work_id)
      OR EXISTS (
        SELECT 1 FROM public.playlist_entries e
        WHERE e.work_id = m.work_id AND e.started_at IS NOT NULL AND e.ended_at IS NULL
      )
    )
  )
  ORDER BY m.refresh_due_at > now(), i.id IS NOT NULL, m.refresh_due_at, m.work_id
  LIMIT $1
$$;

-- Unchanged but for the same 20 hours: with 24, it would ignore what the call reads.
CREATE OR REPLACE FUNCTION public.catalog_import_work(payload jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_work_id uuid;
  v_due boolean;
  v_created boolean;
  v_differs boolean;
BEGIN
  PERFORM public.catalog_check_payload(payload);
  PERFORM public.catalog_lock_title(payload);

  -- Locked against the purge, and against a change of the structure lock.
  SELECT m.work_id, m.fetched_at < (payload ->> 'fetched_at')::timestamptz AND (
      m.refresh_due_at <= now()
      OR COALESCE(w.airing, false) AND m.fetched_at < now() - interval '20 hours'
    )
  INTO v_work_id, v_due
  FROM public.external_mappings m
  JOIN public.works w ON w.id = m.work_id
  WHERE m.provider = 'tmdb'
    AND m.external_kind = payload ->> 'external_kind'
    AND m.external_id = payload ->> 'external_id'
  FOR UPDATE OF m FOR NO KEY UPDATE OF w;
  v_created := NOT FOUND;

  IF v_created THEN
    INSERT INTO public.works (kind, title)
    VALUES (payload -> 'work' ->> 'kind', payload -> 'work' ->> 'title')
    RETURNING id INTO v_work_id;
  ELSIF NOT v_due THEN
    RETURN jsonb_build_object('work_id', v_work_id, 'created', false);
  END IF;

  -- A locked work is written whatever its structure: it is not touched.
  IF public.catalog_is_renumbered(v_work_id, payload)
    AND NOT EXISTS (SELECT 1 FROM public.works w WHERE w.id = v_work_id AND w.structure_locked_at IS NOT NULL)
  THEN
    IF v_created THEN
      RAISE EXCEPTION 'catalog_renumbered: part of this title belongs to another work'
        USING ERRCODE = 'check_violation';
    END IF;
    PERFORM public.catalog_open_issue(v_work_id, 'renumbered', false);
    RETURN jsonb_build_object('work_id', v_work_id, 'created', false, 'renumbered', true);
  END IF;

  v_differs := public.catalog_write_work(v_work_id, payload);
  RETURN jsonb_strip_nulls(jsonb_build_object(
    'work_id', v_work_id, 'created', v_created, 'locked_difference', v_differs));
END;
$$;
