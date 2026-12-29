-- #61: anyone leaves an archived room, the person who ran it included, with nobody to choose
-- (Philippe, 2026-12-28). The others still read it. When the last one leaves, nobody does.
-- Same names, arguments, results and rights: only the text of two functions changes.
-- To undo by hand: create leave_room (#59) and close_room (#64) again as they were. Those who
-- left an archive stay out.

CREATE OR REPLACE FUNCTION public.leave_room(p_room_id uuid, p_membership_id uuid)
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
      -- An archive needs nobody to run it.
      IF v_role = 'creator' AND v_archived_at IS NULL THEN
        RAISE EXCEPTION 'creator_cannot_leave' USING ERRCODE = 'check_violation';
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

CREATE OR REPLACE FUNCTION public.close_room(p_room_id uuid, p_membership_id uuid)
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
  -- Their own open membership as creator, or the one this operation has ended: it alone
  -- ends it at the instant of the archive. Whoever left an archive afterwards did not close it.
  SELECT m.ended_at INTO v_ended_at
  FROM public.memberships m
  JOIN public.rooms r ON r.id = m.room_id
  WHERE m.id = p_membership_id
    AND m.room_id = p_room_id
    AND m.member_id = v_actor_id
    AND m.role = 'creator'
    AND (m.ended_at IS NULL OR (m.end_reason = 'left' AND m.ended_at = r.archived_at));

  IF NOT FOUND THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  -- Already closed: same answer as the first time, without the lock of the room.
  IF v_ended_at IS NULL THEN
    SELECT r.archived_at INTO v_archived_at
    FROM public.rooms r
    WHERE r.id = p_room_id
    FOR UPDATE;

    -- Again under the lock: closed by the same call sent twice, handed over, or left, meanwhile.
    SELECT m.ended_at INTO v_ended_at
    FROM public.memberships m
    WHERE m.id = p_membership_id
      AND (m.ended_at IS NULL OR (m.end_reason = 'left' AND m.ended_at = v_archived_at));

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
