-- #58: the room's creator removes a member. The person loses the room at their
-- next call, with the session still valid; their own history stays theirs.

-- One admission is ended, never the creator's. The room's link ends with it, and
-- its requests by the trigger of #17: the person could otherwise come back at once
-- or pass the link on. Repeating it changes nothing, so a newer link stays live.
-- Lock order: room, link, request, membership.
CREATE FUNCTION public.remove_member(p_room_id uuid, p_membership_id uuid)
RETURNS TABLE (membership_id uuid, ended_at timestamptz)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_role text;
  v_ended_at timestamptz;
BEGIN
  PERFORM public.lock_room_as_creator(p_room_id);

  -- No row lock needed: an admission ends only under the lock of the room.
  SELECT m.role, m.ended_at INTO v_role, v_ended_at
  FROM public.memberships m
  WHERE m.id = p_membership_id
    AND m.room_id = p_room_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'member_unavailable' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  IF v_role = 'creator' THEN
    RAISE EXCEPTION 'creator_not_removable' USING ERRCODE = 'check_violation';
  END IF;

  IF v_ended_at IS NULL THEN
    v_ended_at := pg_catalog.clock_timestamp();

    UPDATE public.invitations i
    SET revoked_at = v_ended_at
    WHERE i.room_id = p_room_id
      AND i.revoked_at IS NULL;

    UPDATE public.memberships m
    SET ended_at = v_ended_at, end_reason = 'removed'
    WHERE m.id = p_membership_id;
  END IF;

  RETURN QUERY SELECT p_membership_id, v_ended_at;
END;
$$;

GRANT EXECUTE ON FUNCTION public.remove_member(uuid, uuid) TO authenticated;
