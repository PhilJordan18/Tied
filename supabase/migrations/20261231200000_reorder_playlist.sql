-- #42: put all the waiting titles of a playlist in a new order at once, and say which ones
-- come from the same person. The order itself is worked out on the phone.
-- No table, column or row changes, and list_playlist stays as it is.
-- To undo by hand: drop the two functions. Nothing is lost.

-- The waiting titles, in order. group_number: 1 for the first person met in that order, 2 for
-- the next. It means nothing outside this answer, and replaces the proposer's ID, which is
-- never given: two people can have the same name.
CREATE FUNCTION public.list_playlist_groups(p_room_id uuid)
RETURNS TABLE (entry_id uuid, group_number integer)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  PERFORM public.require_actor_id();

  IF NOT EXISTS (
    SELECT 1 FROM public.my_active_room_ids() AS a(id) WHERE a.id = p_room_id
  ) THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  RETURN QUERY
  SELECT w.id, (pg_catalog.dense_rank() OVER (ORDER BY w.first_position))::integer
  FROM (
    SELECT e.id, e.position,
      pg_catalog.min(e.position) OVER (PARTITION BY e.proposer_id) AS first_position
    FROM public.playlist_entries e
    WHERE e.room_id = p_room_id AND e.position IS NOT NULL
  ) w
  ORDER BY w.position;
END;
$$;

-- Any member, as for move_title. p_base: the waiting titles as the person saw them. All or
-- nothing: a whole order cannot be fitted to a list that changed meanwhile.
CREATE FUNCTION public.reorder_playlist(p_room_id uuid, p_base uuid[], p_order uuid[])
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_current uuid[];
BEGIN
  PERFORM public.lock_room_as_member(p_room_id);

  -- The same titles in both, each once. Looks nothing up: a title of another room and an
  -- unknown one get the same answer.
  IF p_base IS NULL OR p_order IS NULL
     OR (
       SELECT pg_catalog.count(*) <> pg_catalog.count(DISTINCT o.id)
       FROM pg_catalog.unnest(p_order) AS o(id)
     )
     OR ARRAY(SELECT b.id FROM pg_catalog.unnest(p_base) AS b(id) ORDER BY b.id)
       <> ARRAY(SELECT o.id FROM pg_catalog.unnest(p_order) AS o(id) ORDER BY o.id) THEN
    RAISE EXCEPTION 'invalid_playlist_order' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  v_current := ARRAY(
    SELECT e.id FROM public.playlist_entries e
    WHERE e.room_id = p_room_id AND e.position IS NOT NULL
    ORDER BY e.position
  );

  -- Sent again after a lost answer.
  IF v_current = p_order THEN
    RETURN;
  END IF;
  IF v_current <> p_base THEN
    RAISE EXCEPTION 'playlist_changed' USING ERRCODE = 'check_violation';
  END IF;

  -- The positions are compared at commit only.
  UPDATE public.playlist_entries e
  SET position = o.rank
  FROM pg_catalog.unnest(p_order) WITH ORDINALITY AS o(id, rank)
  WHERE e.id = o.id;
END;
$$;

GRANT EXECUTE ON FUNCTION
  public.list_playlist_groups(uuid),
  public.reorder_playlist(uuid, uuid[], uuid[])
TO authenticated;
