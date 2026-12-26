-- #50: whether an evening whose answer never came back was saved.
--
-- To undo by hand: drop the function. Nothing is lost, it only reads.

-- The session saved with this key by the caller, or NULL: an unknown key and someone
-- else's get the same answer. NULL means "not there now": a request still on its way has
-- not reached the database.
-- VOLATILE, although it writes nothing: it waits for a save in progress, then has to see
-- it. A STABLE function would keep the data as it was before the wait.
CREATE FUNCTION public.get_confirmation(p_room_id uuid, p_key text)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
  v_session_id uuid;
BEGIN
  -- Before the lock: nobody outside the room can make its members wait.
  IF NOT EXISTS (
    SELECT 1 FROM public.my_active_room_ids() AS a(id) WHERE a.id = p_room_id
  ) THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  -- As in confirm_watch_session.
  IF p_key IS NULL OR pg_catalog.char_length(pg_catalog.btrim(p_key)) = 0 THEN
    RAISE EXCEPTION 'confirmation_key_required' USING ERRCODE = 'invalid_parameter_value';
  END IF;
  IF pg_catalog.char_length(p_key) > 200 THEN
    RAISE EXCEPTION 'confirmation_key_too_long' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  -- The lock of confirm_watch_session for this key, to wait for a save in progress.
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('session:' || p_room_id::text || ':' || p_key, 0)
  );

  -- Again after the wait: the person may have been removed or blocked meanwhile.
  IF NOT EXISTS (
    SELECT 1 FROM public.my_active_room_ids() AS a(id) WHERE a.id = p_room_id
  ) THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  -- By account, not by admission: someone let in again finds their own evening.
  SELECT ws.id INTO v_session_id
  FROM public.watch_sessions ws
  JOIN public.memberships m ON m.id = ws.confirmed_by_membership_id
  WHERE ws.room_id = p_room_id
    AND ws.confirmation_key = p_key
    AND m.member_id = v_actor_id;

  RETURN v_session_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_confirmation(uuid, text) TO authenticated;
