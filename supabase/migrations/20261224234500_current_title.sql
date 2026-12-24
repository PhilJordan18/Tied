-- #40: the title in progress of a room: start it, stop it, read it.
--
-- A row of playlist_entries is now waiting (it has a position), in progress
-- (started_at, one at most per room) or over (ended_at). Only the operations below
-- change that: recording a session never does. Rows that are over are kept, for who
-- proposed them.
-- To undo by hand: delete the rows that are over (that history is lost), give the
-- title in progress a position, put back the policy of 20261222070000 and NOT NULL on
-- position, drop the constraints, indexes and columns below, drop the functions below
-- and those of 20261224223000_playlist.sql, then run that file again.

ALTER TABLE public.playlist_entries
  ADD COLUMN started_at timestamptz,
  ADD COLUMN ended_at timestamptz,
  ADD COLUMN outcome text CHECK (outcome IN ('finished', 'stopped')),
  ALTER COLUMN position DROP NOT NULL,
  ADD CONSTRAINT playlist_entries_waiting_chk
    CHECK ((position IS NOT NULL) = (started_at IS NULL AND ended_at IS NULL)),
  ADD CONSTRAINT playlist_entries_outcome_chk
    CHECK ((outcome IS NULL) = (ended_at IS NULL)),
  -- A title that is over can come back.
  DROP CONSTRAINT playlist_entries_room_work_uidx;

CREATE UNIQUE INDEX playlist_entries_room_work_uidx
  ON public.playlist_entries (room_id, work_id)
  WHERE ended_at IS NULL;
CREATE UNIQUE INDEX playlist_entries_one_current_uidx
  ON public.playlist_entries (room_id)
  WHERE started_at IS NOT NULL AND ended_at IS NULL;

-- A direct read could not tell a title that is over from the one in progress.
ALTER POLICY active_member ON public.playlist_entries
  USING (ended_at IS NULL AND room_id IN (SELECT public.my_active_room_ids()));

-- Where the room is with a title, in its latest viewing. A title without a known
-- episode is still to watch. airing is unknown once a title is purged: it is then
-- finished, like one that is not airing.
CREATE FUNCTION public.room_title_state(p_room_id uuid, p_work_id uuid)
RETURNS text
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT CASE
    WHEN NOT EXISTS (
      SELECT 1 FROM public.collective_cycles cc
      WHERE cc.room_id = p_room_id AND cc.work_id = p_work_id
    ) THEN 'watching'
    WHEN NOT EXISTS (
      SELECT 1 FROM public.episodes e WHERE e.work_id = p_work_id AND e.ordinal IS NOT NULL
    ) THEN 'watching'
    WHEN (
      SELECT public.get_cycle_resume_ordinal(cc.id)
      FROM public.collective_cycles cc
      WHERE cc.room_id = p_room_id AND cc.work_id = p_work_id
      ORDER BY cc.cycle_number DESC
      LIMIT 1
    ) IS NOT NULL THEN 'watching'
    WHEN (SELECT w.airing FROM public.works w WHERE w.id = p_work_id) THEN 'up_to_date'
    ELSE 'finished'
  END;
$$;

-- The title in progress, or a session since the proposal: a series sent back to the
-- front after ten evenings has started, and nobody can take it out as if it had not.
CREATE OR REPLACE FUNCTION public.playlist_entry_started(p_entry public.playlist_entries)
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT p_entry.started_at IS NOT NULL OR EXISTS (
    SELECT 1 FROM public.watch_sessions ws
    WHERE ws.room_id = p_entry.room_id
      AND ws.work_id = p_entry.work_id
      AND ws.confirmed_at >= p_entry.created_at
  );
$$;

-- The title in progress goes back to the front of the waiting list. The caller holds
-- the room's lock, as for every change of position.
CREATE FUNCTION public.send_title_to_front(p_entry public.playlist_entries)
RETURNS void
LANGUAGE sql
SET search_path = ''
AS $$
  UPDATE public.playlist_entries e
  SET position = CASE WHEN e.id = p_entry.id THEN 1 ELSE e.position + 1 END,
    started_at = NULL
  WHERE e.room_id = p_entry.room_id
    AND (e.id = p_entry.id OR e.position IS NOT NULL);
$$;

-- Any member, any waiting title. The title in progress is protected while there is
-- something left to watch in it; finished, it leaves; up to date, it goes back to
-- the front. Sent again, returns the same answer with already_started.
CREATE FUNCTION public.start_title(p_room_id uuid, p_entry_id uuid)
RETURNS TABLE (entry_id uuid, started_at timestamptz, already_started boolean)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_entry public.playlist_entries;
  v_current public.playlist_entries;
  v_now timestamptz;
BEGIN
  PERFORM public.lock_room_as_member(p_room_id);
  v_now := pg_catalog.clock_timestamp();

  SELECT * INTO v_entry
  FROM public.playlist_entries e
  WHERE e.id = p_entry_id
    AND e.room_id = p_room_id
    AND e.ended_at IS NULL;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'proposal_unavailable' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  IF v_entry.started_at IS NOT NULL THEN
    RETURN QUERY SELECT v_entry.id, v_entry.started_at, true;
    RETURN;
  END IF;

  IF public.room_title_state(p_room_id, v_entry.work_id) = 'finished' THEN
    RAISE EXCEPTION 'title_already_finished' USING ERRCODE = 'check_violation';
  END IF;

  SELECT * INTO v_current
  FROM public.playlist_entries e
  WHERE e.room_id = p_room_id
    AND e.started_at IS NOT NULL
    AND e.ended_at IS NULL;

  IF FOUND THEN
    CASE public.room_title_state(p_room_id, v_current.work_id)
      WHEN 'watching' THEN
        RAISE EXCEPTION 'title_in_progress' USING ERRCODE = 'check_violation';
      WHEN 'up_to_date' THEN
        PERFORM public.send_title_to_front(v_current);
      WHEN 'finished' THEN
        UPDATE public.playlist_entries e
        SET ended_at = v_now, outcome = 'finished'
        WHERE e.id = v_current.id;
    END CASE;
  END IF;

  UPDATE public.playlist_entries e
  SET position = NULL, started_at = v_now
  WHERE e.id = p_entry_id;

  RETURN QUERY SELECT p_entry_id, v_now, false;
END;
$$;

-- The title in progress leaves, or goes back to the front when nothing was watched
-- since it started: a mistaken tap loses no proposal. A waiting title leaves only if
-- the room had started it, and the title in progress is not touched; otherwise it is
-- withdraw_title.
-- p_in_progress: whether the screen showed it in progress. False when that is no
-- longer so, or the title has left: a stop sent twice would otherwise end the title
-- that the first one sent back to the front.
CREATE FUNCTION public.stop_title(p_room_id uuid, p_entry_id uuid, p_in_progress boolean)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_entry public.playlist_entries;
  v_state text;
BEGIN
  PERFORM public.lock_room_as_member(p_room_id);

  SELECT * INTO v_entry
  FROM public.playlist_entries e
  WHERE e.id = p_entry_id
    AND e.room_id = p_room_id
    AND e.ended_at IS NULL;

  IF NOT FOUND OR (v_entry.started_at IS NOT NULL) IS DISTINCT FROM p_in_progress THEN
    RETURN false;
  END IF;

  IF NOT public.playlist_entry_started(v_entry) THEN
    RAISE EXCEPTION 'title_not_started' USING ERRCODE = 'check_violation';
  END IF;

  v_state := public.room_title_state(p_room_id, v_entry.work_id);

  IF p_in_progress AND v_state <> 'finished' AND NOT EXISTS (
    SELECT 1 FROM public.watch_sessions ws
    WHERE ws.room_id = p_room_id
      AND ws.work_id = v_entry.work_id
      AND ws.confirmed_at >= v_entry.started_at
  ) THEN
    PERFORM public.send_title_to_front(v_entry);
    RETURN true;
  END IF;

  UPDATE public.playlist_entries e
  SET position = NULL,
    ended_at = pg_catalog.clock_timestamp(),
    outcome = CASE v_state WHEN 'finished' THEN 'finished' ELSE 'stopped' END
  WHERE e.id = p_entry_id;
  RETURN true;
END;
$$;

-- Nothing, or one row. cycle_id is empty before the first session of the title, and
-- resume_ordinal when there is no next episode.
CREATE FUNCTION public.get_current_title(p_room_id uuid)
RETURNS TABLE (
  entry_id uuid,
  work_id uuid,
  proposer_display_name text,
  started_at timestamptz,
  cycle_id uuid,
  resume_ordinal integer,
  state text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  PERFORM public.require_actor_id();

  IF NOT EXISTS (
    SELECT 1 FROM public.my_active_room_ids() AS a(id) WHERE a.id = p_room_id
  ) THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  RETURN QUERY
  SELECT e.id, e.work_id, e.proposer_display_name_snapshot, e.started_at, c.id,
    CASE WHEN c.id IS NULL THEN (
      SELECT pg_catalog.min(ep.ordinal) FROM public.episodes ep WHERE ep.work_id = e.work_id
    ) ELSE public.get_cycle_resume_ordinal(c.id) END,
    public.room_title_state(e.room_id, e.work_id)
  FROM public.playlist_entries e
  LEFT JOIN LATERAL (
    SELECT cc.id
    FROM public.collective_cycles cc
    WHERE cc.room_id = e.room_id AND cc.work_id = e.work_id
    ORDER BY cc.cycle_number DESC
    LIMIT 1
  ) c ON true
  WHERE e.room_id = p_room_id
    AND e.started_at IS NOT NULL
    AND e.ended_at IS NULL;
END;
$$;

-- ---------------------------------------------------------------------------
-- The operations of #38, for the titles that are not over
-- ---------------------------------------------------------------------------

-- As in 20261224223000_playlist.sql, except that a title that is over can come back.
-- The position is empty when the caller's title is in progress.
CREATE OR REPLACE FUNCTION public.propose_title(p_room_id uuid, p_work_id uuid)
RETURNS TABLE (
  entry_id uuid,
  "position" integer,
  created_at timestamptz,
  already_proposed boolean
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
  v_name text;
  v_entry public.playlist_entries;
  v_existing boolean;
BEGIN
  PERFORM public.lock_room_as_member(p_room_id);

  IF NOT EXISTS (SELECT 1 FROM public.works w WHERE w.id = p_work_id) THEN
    RAISE EXCEPTION 'work_unavailable' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  SELECT * INTO v_entry
  FROM public.playlist_entries e
  WHERE e.room_id = p_room_id
    AND e.work_id = p_work_id
    AND e.ended_at IS NULL;
  v_existing := FOUND;

  IF v_existing AND v_entry.proposer_id <> v_actor_id THEN
    RAISE EXCEPTION 'title_already_proposed' USING ERRCODE = 'unique_violation';
  END IF;

  IF NOT v_existing THEN
    SELECT p.display_name INTO v_name FROM public.profiles p WHERE p.id = v_actor_id;
    IF v_name IS NULL THEN
      RAISE EXCEPTION 'display_name_required' USING ERRCODE = 'invalid_parameter_value';
    END IF;

    -- Dated here, under the lock: a session confirmed before is an older one.
    INSERT INTO public.playlist_entries AS e (
      room_id, work_id, proposer_id, proposer_display_name_snapshot, position, created_at
    )
    SELECT p_room_id, p_work_id, v_actor_id, v_name,
      COALESCE(pg_catalog.max(o.position), 0) + 1, pg_catalog.clock_timestamp()
    FROM public.playlist_entries o
    WHERE o.room_id = p_room_id
    RETURNING e.* INTO v_entry;
  END IF;

  RETURN QUERY SELECT v_entry.id, v_entry.position, v_entry.created_at, v_existing;
END;
$$;

-- As in 20261224223000_playlist.sql, except that a title that is over is not there.
CREATE OR REPLACE FUNCTION public.withdraw_title(p_room_id uuid, p_entry_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_role text := public.lock_room_as_member(p_room_id);
  v_entry public.playlist_entries;
BEGIN
  SELECT * INTO v_entry
  FROM public.playlist_entries e
  WHERE e.id = p_entry_id
    AND e.room_id = p_room_id
    AND e.ended_at IS NULL;

  IF NOT FOUND THEN
    RETURN false;
  END IF;

  IF v_role <> 'creator' AND v_entry.proposer_id <> public.current_actor_id() THEN
    RAISE EXCEPTION 'proposal_not_yours' USING ERRCODE = 'insufficient_privilege';
  END IF;

  IF public.playlist_entry_started(v_entry) THEN
    RAISE EXCEPTION 'title_already_started' USING ERRCODE = 'check_violation';
  END IF;

  DELETE FROM public.playlist_entries e WHERE e.id = p_entry_id;
  RETURN true;
END;
$$;

-- The waiting titles only, in order. The title to offer is the first one that is
-- ready: up_to_date has no episode to watch now, and start_title refuses finished.
-- can_stop: stop_title takes it, because the room had started it.
DROP FUNCTION public.list_playlist(uuid);
CREATE FUNCTION public.list_playlist(p_room_id uuid)
RETURNS TABLE (
  entry_id uuid,
  work_id uuid,
  proposer_display_name text,
  created_at timestamptz,
  proposed_by_me boolean,
  can_withdraw boolean,
  can_stop boolean,
  state text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.my_active_room_ids() AS a(id) WHERE a.id = p_room_id
  ) THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  RETURN QUERY
  SELECT e.id, e.work_id, e.proposer_display_name_snapshot, e.created_at,
    e.proposer_id = v_actor_id,
    r.archived_at IS NULL AND NOT s.started
      AND (e.proposer_id = v_actor_id OR m.role = 'creator'),
    r.archived_at IS NULL AND s.started,
    CASE
      WHEN s.state <> 'watching' THEN s.state
      WHEN EXISTS (
        SELECT 1 FROM public.episodes ep WHERE ep.work_id = e.work_id AND ep.ordinal IS NOT NULL
      ) THEN 'ready'
      ELSE 'up_to_date'
    END
  FROM public.playlist_entries e
  JOIN public.rooms r ON r.id = e.room_id
  JOIN public.memberships m
    ON m.room_id = e.room_id
    AND m.member_id = v_actor_id
    AND m.ended_at IS NULL
  CROSS JOIN LATERAL (
    SELECT public.playlist_entry_started(e) AS started,
      public.room_title_state(e.room_id, e.work_id) AS state
  ) s
  WHERE e.room_id = p_room_id
    AND e.position IS NOT NULL
  ORDER BY e.position;
END;
$$;

GRANT EXECUTE ON FUNCTION
  public.start_title(uuid, uuid),
  public.stop_title(uuid, uuid, boolean),
  public.get_current_title(uuid),
  public.list_playlist(uuid)
TO authenticated;
