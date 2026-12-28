-- #63: the creator leaves, and a member takes over (Philippe, 2026-12-24).

-- The member chosen, or without a choice the one who has been there longest, as listed
-- by list_room_members(). The role moves to their own membership: their arrival, their
-- viewings and their gap stay. rooms.creator_id says who created the room, and stays too.
-- The room's link ends, with its requests: it names the person who leaves.
-- Lock order: room, link, request, membership.
CREATE FUNCTION public.hand_over_room(p_room_id uuid, p_membership_id uuid, p_successor_id uuid)
RETURNS TABLE (membership_id uuid, ended_at timestamptz)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
  v_ended_at timestamptz;
  v_archived_at timestamptz;
  v_successor_id uuid;
BEGIN
  SELECT m.ended_at INTO v_ended_at
  FROM public.memberships m
  WHERE m.id = p_membership_id
    AND m.room_id = p_room_id
    AND m.member_id = v_actor_id
    AND m.role = 'creator'
    AND (m.ended_at IS NULL OR m.end_reason = 'succession');

  IF NOT FOUND THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  -- Already handed over: same answer as the first time, without the lock of the room.
  IF v_ended_at IS NULL THEN
    SELECT r.archived_at INTO v_archived_at
    FROM public.rooms r
    WHERE r.id = p_room_id
    FOR UPDATE;

    -- Again under the lock: the same call may have been sent twice, or their membership
    -- ended in another way.
    SELECT m.ended_at INTO v_ended_at
    FROM public.memberships m
    WHERE m.id = p_membership_id
      AND (m.ended_at IS NULL OR m.end_reason = 'succession');

    IF NOT FOUND THEN
      RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF v_ended_at IS NULL THEN
      IF v_archived_at IS NOT NULL THEN
        RAISE EXCEPTION 'room_archived' USING ERRCODE = 'check_violation';
      END IF;

      -- Nobody blocked: they could not manage the room.
      SELECT m.id INTO v_successor_id
      FROM public.memberships m
      WHERE m.room_id = p_room_id
        AND m.ended_at IS NULL
        AND m.role = 'member'
        AND (p_successor_id IS NULL OR m.id = p_successor_id)
        AND public.is_active_account(m.member_id)
      ORDER BY m.started_at, m.id
      LIMIT 1;

      IF NOT FOUND AND p_successor_id IS NULL THEN
        RAISE EXCEPTION 'no_successor' USING ERRCODE = 'check_violation';
      ELSIF NOT FOUND THEN
        RAISE EXCEPTION 'member_unavailable' USING ERRCODE = 'invalid_parameter_value';
      END IF;

      v_ended_at := pg_catalog.clock_timestamp();

      UPDATE public.invitations i
      SET revoked_at = v_ended_at
      WHERE i.room_id = p_room_id
        AND i.revoked_at IS NULL;

      -- In this order: a room never has two open creators.
      UPDATE public.memberships m
      SET ended_at = v_ended_at, end_reason = 'succession'
      WHERE m.id = p_membership_id;

      UPDATE public.memberships m
      SET role = 'creator'
      WHERE m.id = v_successor_id;
    END IF;
  END IF;

  RETURN QUERY SELECT p_membership_id, v_ended_at;
END;
$$;

GRANT EXECUTE ON FUNCTION public.hand_over_room(uuid, uuid, uuid) TO authenticated;
