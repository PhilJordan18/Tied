-- #64: someone alone in their room leaves, and the room closes (Philippe, 2026-12-28).

-- The room becomes archived and the last membership ends, at the same instant. Nothing is
-- erased, but nobody has an open membership any more, so nobody reads the room.
-- Alone: no other open membership. Someone blocked counts, or the room would close under
-- them. Someone waiting does not: the archive closes their request, by the trigger of #17.
-- Lock order: room, request, membership.
CREATE FUNCTION public.close_room(p_room_id uuid, p_membership_id uuid)
RETURNS TABLE (membership_id uuid, ended_at timestamptz)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
  v_ended_at timestamptz;
  v_archived_at timestamptz;
BEGIN
  -- Their own open membership as creator, or the one this operation has ended.
  SELECT m.ended_at INTO v_ended_at
  FROM public.memberships m
  JOIN public.rooms r ON r.id = m.room_id
  WHERE m.id = p_membership_id
    AND m.room_id = p_room_id
    AND m.member_id = v_actor_id
    AND m.role = 'creator'
    AND (m.ended_at IS NULL OR (m.end_reason = 'left' AND r.archived_at IS NOT NULL));

  IF NOT FOUND THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  -- Already closed: same answer as the first time, without the lock of the room.
  IF v_ended_at IS NULL THEN
    SELECT r.archived_at INTO v_archived_at
    FROM public.rooms r
    WHERE r.id = p_room_id
    FOR UPDATE;

    -- Again under the lock: closed by the same call sent twice, or handed over meanwhile.
    SELECT m.ended_at INTO v_ended_at
    FROM public.memberships m
    WHERE m.id = p_membership_id
      AND (m.ended_at IS NULL OR (m.end_reason = 'left' AND v_archived_at IS NOT NULL));

    IF NOT FOUND THEN
      RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF v_ended_at IS NULL THEN
      IF v_archived_at IS NOT NULL THEN
        RAISE EXCEPTION 'room_archived' USING ERRCODE = 'check_violation';
      END IF;

      IF EXISTS (
        SELECT 1 FROM public.memberships m
        WHERE m.room_id = p_room_id
          AND m.id <> p_membership_id
          AND m.ended_at IS NULL
      ) THEN
        RAISE EXCEPTION 'members_remain' USING ERRCODE = 'check_violation';
      END IF;

      v_ended_at := pg_catalog.clock_timestamp();

      UPDATE public.rooms r
      SET archived_at = v_ended_at
      WHERE r.id = p_room_id;

      UPDATE public.memberships m
      SET ended_at = v_ended_at, end_reason = 'left'
      WHERE m.id = p_membership_id;
    END IF;
  END IF;

  RETURN QUERY SELECT p_membership_id, v_ended_at;
END;
$$;

GRANT EXECUTE ON FUNCTION public.close_room(uuid, uuid) TO authenticated;
