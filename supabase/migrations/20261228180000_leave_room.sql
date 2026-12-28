-- #59: a member leaves a room. As after a removal, the room closes to them and their
-- own history stays theirs.

-- The membership is sent, not only the room: a call that arrives late, after the person
-- was let in again, does not end the new one.
-- Lock order: room, membership.
CREATE FUNCTION public.leave_room(p_room_id uuid, p_membership_id uuid)
RETURNS TABLE (membership_id uuid, ended_at timestamptz)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
  v_role text;
  v_ended_at timestamptz;
  v_archived_at timestamptz;
BEGIN
  SELECT m.ended_at INTO v_ended_at
  FROM public.memberships m
  WHERE m.id = p_membership_id
    AND m.room_id = p_room_id
    AND m.member_id = v_actor_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  -- Already closed: same answer as the first time, without the lock of the room, even
  -- if the room was archived since.
  IF v_ended_at IS NULL THEN
    SELECT r.archived_at INTO v_archived_at
    FROM public.rooms r
    WHERE r.id = p_room_id
    FOR UPDATE;

    -- Again under the lock: the creator may have removed them meanwhile.
    SELECT m.role, m.ended_at INTO v_role, v_ended_at
    FROM public.memberships m
    WHERE m.id = p_membership_id;

    IF v_ended_at IS NULL THEN
      IF v_role = 'creator' THEN
        RAISE EXCEPTION 'creator_cannot_leave' USING ERRCODE = 'check_violation';
      END IF;
      IF v_archived_at IS NOT NULL THEN
        RAISE EXCEPTION 'room_archived' USING ERRCODE = 'check_violation';
      END IF;

      v_ended_at := pg_catalog.clock_timestamp();
      UPDATE public.memberships m
      SET ended_at = v_ended_at, end_reason = 'left'
      WHERE m.id = p_membership_id;
    END IF;
  END IF;

  RETURN QUERY SELECT p_membership_id, v_ended_at;
END;
$$;

GRANT EXECUTE ON FUNCTION public.leave_room(uuid, uuid) TO authenticated;

-- As in 20261222100000_remove_member.sql, with one addition: someone who left just
-- before the creator removed them is removed too, or the link they know would still
-- let them ask to come back.
CREATE OR REPLACE FUNCTION public.remove_member(p_room_id uuid, p_membership_id uuid)
RETURNS TABLE (membership_id uuid, ended_at timestamptz)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_member_id uuid;
  v_role text;
  v_ended_at timestamptz;
  v_end_reason text;
BEGIN
  PERFORM public.lock_room_as_creator(p_room_id);

  -- No row lock needed: an admission ends only under the lock of the room.
  SELECT m.member_id, m.role, m.ended_at, m.end_reason
  INTO v_member_id, v_role, v_ended_at, v_end_reason
  FROM public.memberships m
  WHERE m.id = p_membership_id
    AND m.room_id = p_room_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'member_unavailable' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  IF v_role = 'creator' THEN
    RAISE EXCEPTION 'creator_not_removable' USING ERRCODE = 'check_violation';
  END IF;

  IF v_ended_at IS NULL OR (v_end_reason = 'left' AND NOT EXISTS (
    SELECT 1 FROM public.memberships m
    WHERE m.room_id = p_room_id
      AND m.member_id = v_member_id
      AND m.ended_at IS NULL
  )) THEN
    v_ended_at := COALESCE(v_ended_at, pg_catalog.clock_timestamp());

    -- If they had already left, a link created since stays live: they never had it as a
    -- member.
    UPDATE public.invitations i
    SET revoked_at = pg_catalog.clock_timestamp()
    WHERE i.room_id = p_room_id
      AND i.revoked_at IS NULL
      AND (v_end_reason IS NULL OR i.created_at <= v_ended_at);

    UPDATE public.memberships m
    SET ended_at = v_ended_at, end_reason = 'removed'
    WHERE m.id = p_membership_id;
  END IF;

  RETURN QUERY SELECT p_membership_id, v_ended_at;
END;
$$;
