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

-- As in 20261222090000_join_requests.sql, with one change: the name is checked
-- before the room is locked, so that nobody who is refused waits for the lock.
-- A name can be changed, never removed: no need to check it again.
CREATE OR REPLACE FUNCTION public.request_to_join(p_token text)
RETURNS TABLE (state text, room_id uuid, request_id uuid, requested_at timestamptz)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
  v_invitation public.invitations := public.require_usable_invitation(p_token);
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles p WHERE p.id = v_actor_id AND p.display_name IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'display_name_required' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  PERFORM 1 FROM public.rooms r WHERE r.id = v_invitation.room_id FOR UPDATE;
  -- Again under the lock: the link, the room or the person may have changed.
  v_invitation := public.require_usable_invitation(p_token);

  IF EXISTS (
    SELECT 1 FROM public.my_active_room_ids() AS a(id) WHERE a.id = v_invitation.room_id
  ) THEN
    RETURN QUERY SELECT 'member', v_invitation.room_id, NULL::uuid, NULL::timestamptz;
    RETURN;
  END IF;

  -- One that waited too long makes room for the new one.
  UPDATE public.join_requests q
  SET closed_at = pg_catalog.clock_timestamp(), outcome = 'closed'
  WHERE q.room_id = v_invitation.room_id
    AND q.member_id = v_actor_id
    AND q.closed_at IS NULL
    AND NOT public.join_request_is_open(q.requested_at, q.closed_at);

  INSERT INTO public.join_requests AS q (room_id, member_id, invitation_id)
  VALUES (v_invitation.room_id, v_actor_id, v_invitation.id)
  ON CONFLICT DO NOTHING;

  RETURN QUERY
  SELECT 'waiting', NULL::uuid, q.id, q.requested_at
  FROM public.join_requests q
  WHERE q.room_id = v_invitation.room_id
    AND q.member_id = v_actor_id
    AND q.closed_at IS NULL;
END;
$$;
