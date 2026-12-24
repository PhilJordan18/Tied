-- #39: move a waiting title in a room's playlist. To undo by hand: drop the function.

-- Any member. Puts the title right after another one, or first when
-- p_after_entry_id is null; the value has no default, because forgetting it would
-- move the title to the top. It names titles, not ranks: a list out of date never
-- moves the wrong one. Two moves at once: the second applies to the order left by the
-- first. The title in progress has no position, so nothing here can displace it.
CREATE FUNCTION public.move_title(p_room_id uuid, p_entry_id uuid, p_after_entry_id uuid)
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

  IF p_after_entry_id = p_entry_id THEN
    RETURN;
  END IF;

  IF p_after_entry_id IS NOT NULL THEN
    SELECT e.position INTO v_after
    FROM public.playlist_entries e
    WHERE e.id = p_after_entry_id AND e.room_id = p_room_id AND e.position IS NOT NULL;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'playlist_changed' USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  -- Numbered again from 1. The positions are compared at commit only.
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

GRANT EXECUTE ON FUNCTION public.move_title(uuid, uuid, uuid) TO authenticated;
