-- #38: propose a title to a room's playlist, read the playlist, take a title out.
--
-- A row of playlist_entries means "in the playlist now": taking a title out deletes
-- it, so that it can come back. To undo by hand: drop the functions and the
-- constraint below.

ALTER TABLE public.playlist_entries
  ADD CONSTRAINT playlist_entries_room_work_uidx UNIQUE (room_id, work_id);

-- Locks the room for a change to its playlist, and returns the caller's role. The
-- first check is made without the lock: nobody outside can make the members wait.
-- A confirmation, a removal and an archive lock the same row.
CREATE FUNCTION public.lock_room_as_member(p_room_id uuid)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
  v_archived_at timestamptz;
  v_role text;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.my_active_room_ids() AS a(id) WHERE a.id = p_room_id
  ) THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  SELECT r.archived_at INTO v_archived_at
  FROM public.rooms r
  WHERE r.id = p_room_id
  FOR UPDATE;

  SELECT m.role INTO v_role
  FROM public.memberships m
  WHERE m.room_id = p_room_id
    AND m.member_id = v_actor_id
    AND m.ended_at IS NULL;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  IF v_archived_at IS NOT NULL THEN
    RAISE EXCEPTION 'room_archived' USING ERRCODE = 'check_violation';
  END IF;

  RETURN v_role;
END;
$$;

-- Whether the room watched the title since it was proposed. An older session does
-- not count: a title can be proposed for a second viewing.
CREATE FUNCTION public.playlist_entry_started(p_entry public.playlist_entries)
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.watch_sessions ws
    WHERE ws.room_id = p_entry.room_id
      AND ws.work_id = p_entry.work_id
      AND ws.confirmed_at >= p_entry.created_at
  );
$$;

-- Adds the title at the end. Sent again by the same person, returns their entry with
-- already_proposed. The room shows the rank in the list: positions have gaps.
CREATE FUNCTION public.propose_title(p_room_id uuid, p_work_id uuid)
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
    AND e.work_id = p_work_id;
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

-- Before the title starts: one's own proposal, or any for the room's creator.
-- False when the entry is not in this playlist any more, so repeating it is safe.
CREATE FUNCTION public.withdraw_title(p_room_id uuid, p_entry_id uuid)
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
    AND e.room_id = p_room_id;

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

-- In order. can_withdraw follows the rule of withdraw_title. The proposer is given
-- by the stored name only, as for past sessions.
CREATE FUNCTION public.list_playlist(p_room_id uuid)
RETURNS TABLE (
  entry_id uuid,
  work_id uuid,
  proposer_display_name text,
  created_at timestamptz,
  proposed_by_me boolean,
  can_withdraw boolean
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
    r.archived_at IS NULL
      AND (e.proposer_id = v_actor_id OR m.role = 'creator')
      AND NOT public.playlist_entry_started(e)
  FROM public.playlist_entries e
  JOIN public.rooms r ON r.id = e.room_id
  JOIN public.memberships m
    ON m.room_id = e.room_id
    AND m.member_id = v_actor_id
    AND m.ended_at IS NULL
  WHERE e.room_id = p_room_id
  ORDER BY e.position;
END;
$$;

GRANT EXECUTE ON FUNCTION
  public.propose_title(uuid, uuid),
  public.withdraw_title(uuid, uuid),
  public.list_playlist(uuid)
TO authenticated;
