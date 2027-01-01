-- #44: freeze the titles that wait, so that the plan stops moving. Proposals land after them.
--
-- The sequence is always the top of the list, without a gap. It exists while a waiting title is
-- frozen, so it ends by itself with its last title, and nothing has to write that down.
-- To undo by hand: run again send_title_to_front, start_title and list_playlist of
-- 20261224234500, move_title of 20261225001500, stop_title of 20261229021000 and
-- reorder_playlist of 20261231200000, as CREATE OR REPLACE; then drop the three functions below,
-- the table and the column. Who froze or unfroze is lost; the order of the titles stays.

ALTER TABLE public.playlist_entries
  ADD COLUMN frozen boolean NOT NULL DEFAULT false,
  ADD CONSTRAINT playlist_entries_frozen_waits_chk CHECK (NOT frozen OR position IS NOT NULL);

-- The last freeze of each room. The admission is kept with the name, as for archive_requests: a
-- name alone could not be erased, since two people can have the same one.
CREATE TABLE public.playlist_freezes (
  room_id uuid PRIMARY KEY REFERENCES public.rooms (id) ON DELETE RESTRICT,
  id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  frozen_by_membership_id uuid NOT NULL,
  frozen_by_name text NOT NULL,
  frozen_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  unfrozen_by_membership_id uuid,
  unfrozen_by_name text,
  unfrozen_at timestamptz,
  FOREIGN KEY (frozen_by_membership_id, room_id) REFERENCES public.memberships (id, room_id) ON DELETE RESTRICT,
  FOREIGN KEY (unfrozen_by_membership_id, room_id) REFERENCES public.memberships (id, room_id) ON DELETE RESTRICT,
  CONSTRAINT playlist_freezes_unfrozen_whole_chk CHECK (
    pg_catalog.num_nulls(unfrozen_by_membership_id, unfrozen_by_name, unfrozen_at) IN (0, 3)
  )
);

-- Closed to everyone: get_playlist_freeze() is the way to read it.
ALTER TABLE public.playlist_freezes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.playlist_freezes FROM PUBLIC, anon, authenticated;

-- Any member. p_base: the waiting titles as the person saw them. All of them are frozen, or none.
-- A sequence already there is accepted and stays as it is, with the first person's name.
CREATE FUNCTION public.freeze_playlist(p_room_id uuid, p_base uuid[])
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  PERFORM public.lock_room_as_member(p_room_id);

  IF EXISTS (SELECT 1 FROM public.playlist_entries e WHERE e.room_id = p_room_id AND e.frozen) THEN
    RETURN;
  END IF;

  IF COALESCE(pg_catalog.cardinality(p_base), 0) = 0 OR (
    SELECT pg_catalog.count(*) <> pg_catalog.count(DISTINCT b.id)
    FROM pg_catalog.unnest(p_base) AS b(id)
  ) THEN
    RAISE EXCEPTION 'invalid_playlist_order' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  IF p_base <> ARRAY(
    SELECT e.id FROM public.playlist_entries e
    WHERE e.room_id = p_room_id AND e.position IS NOT NULL
    ORDER BY e.position
  ) THEN
    RAISE EXCEPTION 'playlist_changed' USING ERRCODE = 'check_violation';
  END IF;

  UPDATE public.playlist_entries e
  SET frozen = true
  WHERE e.room_id = p_room_id AND e.position IS NOT NULL;

  -- A new row, so a new ID: an unfreeze meant for the former one does not touch this one.
  DELETE FROM public.playlist_freezes f WHERE f.room_id = p_room_id;
  INSERT INTO public.playlist_freezes (room_id, frozen_by_membership_id, frozen_by_name)
  SELECT p_room_id, m.id, COALESCE(p.display_name, m.display_name_snapshot)
  FROM public.memberships m
  JOIN public.profiles p ON p.id = m.member_id
  WHERE m.room_id = p_room_id AND m.member_id = public.current_actor_id() AND m.ended_at IS NULL;
  -- Blocked while this call waited for the room: nothing is kept.
  IF NOT FOUND THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;
END;
$$;

-- Any member (#65). p_freeze_id: the freeze the person saw. True when this call ended it, false
-- when it was over already.
CREATE FUNCTION public.unfreeze_playlist(p_room_id uuid, p_freeze_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  PERFORM public.lock_room_as_member(p_room_id);

  -- Another one, an unknown one or one of another room: the same answer.
  IF NOT EXISTS (
    SELECT 1 FROM public.playlist_freezes f WHERE f.room_id = p_room_id AND f.id = p_freeze_id
  ) THEN
    RAISE EXCEPTION 'playlist_changed' USING ERRCODE = 'check_violation';
  END IF;

  UPDATE public.playlist_entries e SET frozen = false WHERE e.room_id = p_room_id AND e.frozen;
  IF NOT FOUND THEN
    RETURN false;
  END IF;

  UPDATE public.playlist_freezes f
  SET unfrozen_by_membership_id = m.id,
    unfrozen_by_name = COALESCE(p.display_name, m.display_name_snapshot),
    unfrozen_at = pg_catalog.clock_timestamp()
  FROM public.memberships m
  JOIN public.profiles p ON p.id = m.member_id
  WHERE f.room_id = p_room_id
    AND m.room_id = p_room_id AND m.member_id = public.current_actor_id() AND m.ended_at IS NULL;
  -- Blocked while this call waited for the room: nothing is kept.
  IF NOT FOUND THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;
  RETURN true;
END;
$$;

-- For members, in an archive too. No row when nothing is frozen and nobody unfroze it: never
-- frozen, or a sequence that ended by itself.
CREATE FUNCTION public.get_playlist_freeze(p_room_id uuid)
RETURNS TABLE (
  freeze_id uuid,
  frozen_entry_ids uuid[],
  frozen_by_name text,
  frozen_at timestamptz,
  unfrozen_by_name text,
  unfrozen_at timestamptz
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
  SELECT f.id, s.ids, f.frozen_by_name, f.frozen_at, f.unfrozen_by_name, f.unfrozen_at
  FROM public.playlist_freezes f
  CROSS JOIN LATERAL (
    SELECT ARRAY(
      SELECT e.id FROM public.playlist_entries e
      WHERE e.room_id = p_room_id AND e.frozen
      ORDER BY e.position
    ) AS ids
  ) s
  WHERE f.room_id = p_room_id
    AND (f.unfrozen_at IS NOT NULL OR pg_catalog.cardinality(s.ids) > 0);
END;
$$;

GRANT EXECUTE ON FUNCTION
  public.freeze_playlist(uuid, uuid[]),
  public.unfreeze_playlist(uuid, uuid),
  public.get_playlist_freeze(uuid)
TO authenticated;

-- ---------------------------------------------------------------------------
-- The operations that already exist, each as in the file named above but for the sequence
-- ---------------------------------------------------------------------------

-- A title that comes back joins the sequence, if there is one now: nothing stands above it.
CREATE OR REPLACE FUNCTION public.send_title_to_front(p_entry public.playlist_entries)
RETURNS void
LANGUAGE sql
SET search_path = ''
AS $$
  UPDATE public.playlist_entries e
  SET position = CASE WHEN e.id = p_entry.id THEN 1 ELSE e.position + 1 END,
    started_at = NULL,
    frozen = CASE WHEN e.id = p_entry.id THEN EXISTS (
      SELECT 1 FROM public.playlist_entries f WHERE f.room_id = p_entry.room_id AND f.frozen
    ) ELSE e.frozen END
  WHERE e.room_id = p_entry.room_id
    AND (e.id = p_entry.id OR e.position IS NOT NULL);
$$;

CREATE OR REPLACE FUNCTION public.start_title(p_room_id uuid, p_entry_id uuid)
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

  -- It leaves the sequence first: when it was the last one, the title sent to the front below
  -- finds no sequence to join.
  UPDATE public.playlist_entries e SET frozen = false WHERE e.id = p_entry_id AND e.frozen;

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

-- A frozen title leaves with its proposer or the creator only.
CREATE OR REPLACE FUNCTION public.stop_title(p_room_id uuid, p_entry_id uuid, p_in_progress boolean)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_role text := public.lock_room_as_member(p_room_id);
  v_entry public.playlist_entries;
  v_state text;
BEGIN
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

  -- #65: out of a frozen sequence, as for withdraw_title. The title in progress is never frozen.
  IF v_entry.frozen AND v_role <> 'creator' AND v_entry.proposer_id IS DISTINCT FROM public.current_actor_id() THEN
    RAISE EXCEPTION 'proposal_not_yours' USING ERRCODE = 'insufficient_privilege';
  END IF;

  v_state := public.room_title_state(p_room_id, v_entry.work_id);

  IF p_in_progress AND v_state <> 'finished' AND NOT EXISTS (
    SELECT 1 FROM public.watch_sessions ws
    WHERE ws.room_id = p_room_id
      AND ws.work_id = v_entry.work_id
      AND ws.confirmed_at >= v_entry.started_at
      AND ws.deleted_at IS NULL
  ) THEN
    PERFORM public.send_title_to_front(v_entry);
    RETURN true;
  END IF;

  UPDATE public.playlist_entries e
  SET position = NULL,
    frozen = false,
    ended_at = pg_catalog.clock_timestamp(),
    outcome = CASE v_state WHEN 'finished' THEN 'finished' ELSE 'stopped' END
  WHERE e.id = p_entry_id;
  RETURN true;
END;
$$;

-- can_stop follows stop_title.
CREATE OR REPLACE FUNCTION public.list_playlist(p_room_id uuid)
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
    r.archived_at IS NULL AND s.started
      AND (NOT e.frozen OR e.proposer_id = v_actor_id OR m.role = 'creator'),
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

-- A frozen title does not move, and nothing goes above the last one.
CREATE OR REPLACE FUNCTION public.move_title(p_room_id uuid, p_entry_id uuid, p_after_entry_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_after integer := 0;
BEGIN
  PERFORM public.lock_room_as_member(p_room_id);

  -- First, so that the answer is this one when both titles have left.
  IF NOT EXISTS (
    SELECT 1 FROM public.playlist_entries e
    WHERE e.id = p_entry_id AND e.room_id = p_room_id AND e.position IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'proposal_unavailable' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  IF p_after_entry_id IS NOT NULL THEN
    SELECT e.position INTO v_after
    FROM public.playlist_entries e
    WHERE e.id = p_after_entry_id AND e.room_id = p_room_id AND e.position IS NOT NULL;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'playlist_changed' USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  -- Right after the last frozen title is the first place left.
  IF EXISTS (
    SELECT 1 FROM public.playlist_entries e
    WHERE e.room_id = p_room_id AND e.frozen AND (e.id = p_entry_id OR e.position > v_after)
  ) THEN
    RAISE EXCEPTION 'playlist_frozen' USING ERRCODE = 'check_violation';
  END IF;

  -- Numbered again from 1; after itself, a title keeps its place. The positions are compared at commit only.
  UPDATE public.playlist_entries e
  SET position = o.rank
  FROM (
    SELECT w.id, pg_catalog.row_number() OVER (
      ORDER BY CASE WHEN w.id = p_entry_id THEN v_after ELSE w.position END, w.id = p_entry_id
    ) AS rank
    FROM public.playlist_entries w
    WHERE w.room_id = p_room_id AND w.position IS NOT NULL
  ) o
  WHERE e.id = o.id;
END;
$$;

-- A whole order keeps the sequence first, as it is.
CREATE OR REPLACE FUNCTION public.reorder_playlist(p_room_id uuid, p_base uuid[], p_order uuid[])
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_current uuid[];
  v_frozen integer;
BEGIN
  PERFORM public.lock_room_as_member(p_room_id);

  -- The same titles in both, each once. Looks nothing up: a title of another room and an
  -- unknown one get the same answer.
  IF p_base IS NULL OR p_order IS NULL
     OR (
       SELECT pg_catalog.count(*) <> pg_catalog.count(DISTINCT o.id)
       FROM pg_catalog.unnest(p_order) AS o(id)
     )
     OR ARRAY(SELECT b.id FROM pg_catalog.unnest(p_base) AS b(id) ORDER BY b.id)
       <> ARRAY(SELECT o.id FROM pg_catalog.unnest(p_order) AS o(id) ORDER BY o.id) THEN
    RAISE EXCEPTION 'invalid_playlist_order' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  v_current := ARRAY(
    SELECT e.id FROM public.playlist_entries e
    WHERE e.room_id = p_room_id AND e.position IS NOT NULL
    ORDER BY e.position
  );

  -- Numbered from 1: an array can be sent with other bounds, and the sequence is compared by rank.
  p_order := ARRAY(SELECT o.id FROM pg_catalog.unnest(p_order) WITH ORDINALITY AS o(id, n) ORDER BY o.n);

  -- Sent again after a lost answer.
  IF v_current = p_order THEN
    RETURN;
  END IF;
  IF v_current <> p_base THEN
    RAISE EXCEPTION 'playlist_changed' USING ERRCODE = 'check_violation';
  END IF;

  -- The frozen titles are the first ones, always.
  SELECT pg_catalog.count(*) INTO v_frozen
  FROM public.playlist_entries e
  WHERE e.room_id = p_room_id AND e.frozen;
  IF p_order[1:v_frozen] <> v_current[1:v_frozen] THEN
    RAISE EXCEPTION 'playlist_frozen' USING ERRCODE = 'check_violation';
  END IF;

  -- The positions are compared at commit only.
  UPDATE public.playlist_entries e
  SET position = o.rank
  FROM pg_catalog.unnest(p_order) WITH ORDINALITY AS o(id, rank)
  WHERE e.id = o.id;
END;
$$;
