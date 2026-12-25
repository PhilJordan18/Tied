-- #48: the past sessions of a room, for its members.
--
-- Attendees are readable by stored name only, so a screen cannot tell which one is
-- the person reading: this read says it, about the caller and nobody else.
-- To undo by hand: drop the function.

-- Newest first, 50 at a time. p_before_session_id: the last session received, NULL
-- for the first call. An unknown one, or one of another room, is room_unavailable.
CREATE FUNCTION public.list_room_sessions(p_room_id uuid, p_before_session_id uuid)
RETURNS TABLE (
  session_id uuid,
  work_id uuid,
  cycle_id uuid,
  cycle_number integer,
  confirmed_at timestamptz,
  episode_ordinals integer[],
  attended boolean,
  other_attendee_names text[]
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
  v_before_at timestamptz;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.my_active_room_ids() AS a(id) WHERE a.id = p_room_id
  ) THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  IF p_before_session_id IS NOT NULL THEN
    SELECT s.confirmed_at INTO v_before_at
    FROM public.watch_sessions s
    WHERE s.id = p_before_session_id AND s.room_id = p_room_id;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
    END IF;
  END IF;

  RETURN QUERY
  SELECT s.id, s.work_id, s.cycle_id, cc.cycle_number, s.confirmed_at,
    ARRAY(
      SELECT e.ordinal
      FROM public.watch_session_episodes se
      JOIN public.episodes e ON e.id = se.episode_id
      WHERE se.session_id = s.id
      ORDER BY e.ordinal
    ),
    -- By person: someone removed then back has another admission.
    EXISTS (
      SELECT 1
      FROM public.watch_session_attendees a
      JOIN public.memberships m ON m.id = a.membership_id
      WHERE a.session_id = s.id AND m.member_id = v_actor_id
    ),
    ARRAY(
      SELECT a.display_name_snapshot
      FROM public.watch_session_attendees a
      JOIN public.memberships m ON m.id = a.membership_id
      WHERE a.session_id = s.id AND m.member_id <> v_actor_id
      ORDER BY a.display_name_snapshot
    )
  FROM public.watch_sessions s
  JOIN public.collective_cycles cc ON cc.id = s.cycle_id
  WHERE s.room_id = p_room_id
    AND (p_before_session_id IS NULL OR (s.confirmed_at, s.id) < (v_before_at, p_before_session_id))
  ORDER BY s.confirmed_at DESC, s.id DESC
  LIMIT 50;
END;
$$;

GRANT EXECUTE ON FUNCTION public.list_room_sessions(uuid, uuid) TO authenticated;
