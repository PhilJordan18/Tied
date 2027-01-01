-- #53: watching a title again, alone or in a room, and reading one's own viewings.
--
-- A rewatch is not stored as such: it is any viewing of a title that is not the person's
-- first. Nothing earlier is written. No table, no column.
-- To undo by hand: drop the three functions below; then run again record_solo_viewing of
-- 20261225090000 and start_next_cycle(uuid, uuid) of 20261222070000, each with its grant to
-- authenticated. The viewings already opened stay: those functions accept several.

-- It closed whatever the room was watching, and a second call opened one more. No app calls
-- it. The version that takes a caller ID stays, without a grant.
DROP FUNCTION public.start_next_cycle(uuid, uuid);

-- As in 20261225090000_solo_viewing.sql, and p_after_viewing_id: the caller's own viewing
-- alone of this title that this recording follows, to watch the title again. Without it, the
-- episodes join the latest one, a rewatch included.
DROP FUNCTION public.record_solo_viewing(uuid, uuid[], text, uuid);
CREATE FUNCTION public.record_solo_viewing(
  p_work_id uuid,
  p_episode_ids uuid[],
  p_request_key text,
  p_catch_up_cycle_id uuid DEFAULT NULL,
  p_after_viewing_id uuid DEFAULT NULL
)
RETURNS TABLE (
  viewing_id uuid,
  episode_ids uuid[],
  added_episode_ids uuid[],
  already_recorded boolean
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
#variable_conflict use_column
DECLARE
  v_actor_id uuid := public.require_actor_id();
  v_hash text;
  v_recording public.solo_recordings;
  v_replay boolean;
  v_wanted uuid[];
  v_room_id uuid;
  v_archived_at timestamptz;
  v_closed_at timestamptz;
  v_membership_id uuid;
  v_target_id uuid;
  v_viewing_id uuid;
  v_added uuid[];
BEGIN
  v_wanted := ARRAY(
    SELECT DISTINCT t.id FROM pg_catalog.unnest(p_episode_ids) AS t(id) WHERE t.id IS NOT NULL
  );
  IF pg_catalog.cardinality(v_wanted) = 0 THEN
    RAISE EXCEPTION 'episodes_required' USING ERRCODE = 'check_violation';
  END IF;
  IF p_request_key IS NULL OR pg_catalog.char_length(pg_catalog.btrim(p_request_key)) = 0 THEN
    RAISE EXCEPTION 'request_key_required' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  -- Without a viewing to follow, unchanged since 20261222060000: a key recorded before
  -- still answers.
  v_hash := public.canonical_uuid_array_hash(
    p_work_id::text || ':' || COALESCE(p_catch_up_cycle_id::text, '')
      || COALESCE(':after:' || p_after_viewing_id::text, ''),
    p_episode_ids
  );

  -- Two identical requests at once: the second waits, then returns the first's.
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('solo:' || v_actor_id::text || ':' || p_request_key, 0)
  );

  SELECT r.* INTO v_recording
  FROM public.solo_recordings r
  WHERE r.member_id = v_actor_id AND r.request_key = p_request_key;
  v_replay := FOUND;

  IF v_replay THEN
    IF v_recording.request_payload_hash IS DISTINCT FROM v_hash THEN
      RAISE EXCEPTION 'request_key_conflict: key % already used with different payload', p_request_key
        USING ERRCODE = 'unique_violation';
    END IF;
    v_viewing_id := v_recording.viewing_id;
    v_added := v_recording.added_episode_ids;
  ELSE
    -- Not before: there was no limit, and a longer key recorded then still answers.
    IF pg_catalog.char_length(p_request_key) > 200 THEN
      RAISE EXCEPTION 'request_key_too_long' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    IF (
      SELECT pg_catalog.count(*) FROM public.episodes e
      WHERE e.id = ANY (v_wanted) AND e.work_id = p_work_id
    ) <> pg_catalog.cardinality(v_wanted) THEN
      RAISE EXCEPTION 'invalid_solo_episodes: episodes must belong to work %', p_work_id
        USING ERRCODE = 'check_violation';
    END IF;
    -- One answer, whoever owns that viewing and whatever makes it unfit.
    IF p_after_viewing_id IS NOT NULL AND (p_catch_up_cycle_id IS NOT NULL OR NOT EXISTS (
      SELECT 1 FROM public.viewings v
      WHERE v.id = p_after_viewing_id
        AND v.kind = 'solo'
        AND v.member_id = v_actor_id
        AND v.work_id = p_work_id
        AND v.catch_up_target_viewing_id IS NULL
    )) THEN
      RAISE EXCEPTION 'viewing_unavailable' USING ERRCODE = 'invalid_parameter_value';
    END IF;

    IF p_catch_up_cycle_id IS NULL THEN
      -- Two first evenings at once open one viewing, and so do two rewatches.
      PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('solo-title:' || v_actor_id::text || ':' || p_work_id::text, 0)
      );

      SELECT v.id INTO v_viewing_id
      FROM public.viewings v
      WHERE v.kind = 'solo'
        AND v.member_id = v_actor_id
        AND v.work_id = p_work_id
        AND v.catch_up_target_viewing_id IS NULL
      ORDER BY v.created_at DESC, v.id DESC
      LIMIT 1;

      -- Still the latest: this recording opens the next one. Otherwise another device did,
      -- and the recording joins it.
      IF v_viewing_id = p_after_viewing_id THEN
        v_viewing_id := NULL;
      END IF;
    ELSE
      SELECT cc.room_id INTO v_room_id
      FROM public.collective_cycles cc
      WHERE cc.id = p_catch_up_cycle_id
        AND cc.work_id = p_work_id;

      -- Before any lock of the room: nobody outside can make its members wait.
      IF NOT FOUND OR NOT EXISTS (
        SELECT 1 FROM public.my_active_room_ids() AS a(id) WHERE a.id = v_room_id
      ) THEN
        RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
      END IF;

      PERFORM pg_catalog.pg_advisory_xact_lock(public.cycle_lock_key(v_room_id, p_work_id));

      SELECT r.archived_at INTO v_archived_at
      FROM public.rooms r
      WHERE r.id = v_room_id
      FOR SHARE;

      SELECT cc.closed_at INTO v_closed_at
      FROM public.collective_cycles cc
      WHERE cc.id = p_catch_up_cycle_id
      FOR SHARE;

      SELECT m.id INTO v_membership_id
      FROM public.memberships m
      WHERE m.room_id = v_room_id
        AND m.member_id = v_actor_id
        AND m.ended_at IS NULL
      FOR SHARE;

      IF NOT FOUND THEN
        RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
      END IF;
      IF v_archived_at IS NOT NULL THEN
        RAISE EXCEPTION 'room_archived: room % is archived', v_room_id
          USING ERRCODE = 'check_violation';
      END IF;
      IF v_closed_at IS NOT NULL THEN
        RAISE EXCEPTION 'cycle_closed: cycle % is closed', p_catch_up_cycle_id
          USING ERRCODE = 'check_violation';
      END IF;

      INSERT INTO public.viewings (kind, member_id, work_id, room_id, cycle_id, membership_id)
      VALUES ('room', v_actor_id, p_work_id, v_room_id, p_catch_up_cycle_id, v_membership_id)
      ON CONFLICT (membership_id, cycle_id) WHERE kind = 'room'
      DO NOTHING;

      SELECT v.id INTO v_target_id
      FROM public.viewings v
      WHERE v.kind = 'room'
        AND v.membership_id = v_membership_id
        AND v.cycle_id = p_catch_up_cycle_id;
    END IF;

    IF v_viewing_id IS NULL THEN
      INSERT INTO public.viewings (kind, member_id, work_id, catch_up_target_viewing_id)
      VALUES ('solo', v_actor_id, p_work_id, v_target_id)
      RETURNING id INTO v_viewing_id;
    END IF;

    WITH added AS (
      INSERT INTO public.viewing_episode_coverage (viewing_id, work_id, episode_id, source)
      SELECT v_viewing_id, p_work_id, w.id, 'solo'
      FROM pg_catalog.unnest(v_wanted) AS w(id)
      ON CONFLICT (viewing_id, episode_id) DO NOTHING
      RETURNING episode_id
    )
    SELECT COALESCE(pg_catalog.array_agg(e.id ORDER BY e.ordinal NULLS LAST, e.id), '{}')
    INTO v_added
    FROM added
    JOIN public.episodes e ON e.id = added.episode_id;

    INSERT INTO public.solo_recordings
      (member_id, request_key, request_payload_hash, viewing_id, work_id, added_episode_ids)
    VALUES (v_actor_id, p_request_key, v_hash, v_viewing_id, p_work_id, v_added);
  END IF;

  RETURN QUERY SELECT
    v_viewing_id,
    ARRAY(
      SELECT e.id
      FROM public.viewing_episode_coverage c
      JOIN public.episodes e ON e.id = c.episode_id
      WHERE c.viewing_id = v_viewing_id
      ORDER BY e.ordinal NULLS LAST, e.id
    ),
    v_added,
    v_replay;
END;
$$;

GRANT EXECUTE ON FUNCTION public.record_solo_viewing(uuid, uuid[], text, uuid, uuid) TO authenticated;

-- The person who runs the room closes this viewing of it and opens the next, when nothing is
-- left to watch: everyone's gap on the earlier one leaves, and its sessions can no longer be
-- corrected. There is no way back, so the state is read under the locks that a session, a
-- correction and a deletion take. Sent again, returns the same next viewing.
-- Lock order: room/work, room, membership.
CREATE FUNCTION public.start_room_rewatch(p_room_id uuid, p_cycle_id uuid)
RETURNS TABLE (cycle_id uuid, cycle_number integer, started_at timestamptz, already_started boolean)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
#variable_conflict use_column
DECLARE
  v_cycle public.collective_cycles;
  v_next public.collective_cycles;
  v_next_id uuid;
  v_replay boolean;
BEGIN
  -- Before any lock: nobody else can make the members wait.
  PERFORM public.require_room_creator(p_room_id);

  SELECT * INTO v_cycle
  FROM public.collective_cycles cc
  WHERE cc.id = p_cycle_id AND cc.room_id = p_room_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  PERFORM pg_catalog.pg_advisory_xact_lock(public.cycle_lock_key(p_room_id, v_cycle.work_id));
  PERFORM public.lock_room_as_creator(p_room_id);

  SELECT * INTO v_next
  FROM public.collective_cycles cc
  WHERE cc.room_id = p_room_id
    AND cc.work_id = v_cycle.work_id
    AND cc.cycle_number = v_cycle.cycle_number + 1;
  v_replay := FOUND;

  IF NOT v_replay THEN
    IF public.room_title_state(p_room_id, v_cycle.work_id) = 'watching' THEN
      RAISE EXCEPTION 'episodes_left' USING ERRCODE = 'check_violation';
    END IF;

    v_next_id := public.start_next_cycle(p_room_id, v_cycle.work_id, public.require_actor_id());
    SELECT * INTO v_next FROM public.collective_cycles cc WHERE cc.id = v_next_id;
  END IF;

  RETURN QUERY SELECT v_next.id, v_next.cycle_number, v_next.started_at, v_replay;
END;
$$;
GRANT EXECUTE ON FUNCTION public.start_room_rewatch(uuid, uuid) TO authenticated;

-- The caller's own viewings of a title, latest first. A catch-up is part of the viewing of
-- the room that it serves. A viewing that a correction or a deletion left empty is not one.
-- room_id and room_name are empty for a room the caller is no longer in. missed_episode_ids
-- is empty (null) unless the caller can still catch up in that viewing.
CREATE FUNCTION public.list_viewings(p_work_id uuid)
RETURNS TABLE (
  viewing_id uuid,
  viewing_number integer,
  kind text,
  room_id uuid,
  room_name text,
  cycle_number integer,
  first_recorded_at timestamptz,
  last_recorded_at timestamptz,
  episode_ids uuid[],
  missed_episode_ids uuid[]
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
#variable_conflict use_column
DECLARE
  v_actor_id uuid := public.require_actor_id();
BEGIN
  RETURN QUERY
  WITH mine AS (
    SELECT v.id, v.kind, v.room_id, v.cycle_id, v.membership_id, v.created_at,
      pg_catalog.min(c.recorded_at) AS first_at,
      pg_catalog.max(c.recorded_at) AS last_at,
      pg_catalog.array_agg(c.episode_id) AS covered
    FROM public.viewings part
    JOIN public.viewings v ON v.id = COALESCE(part.catch_up_target_viewing_id, part.id)
    JOIN public.viewing_episode_coverage c ON c.viewing_id = part.id
    WHERE part.member_id = v_actor_id
      AND part.work_id = p_work_id
    GROUP BY v.id
  )
  SELECT mine.id,
    (pg_catalog.row_number() OVER (ORDER BY mine.first_at, mine.created_at, mine.id))::integer,
    mine.kind, r.id, r.name, cc.cycle_number, mine.first_at, mine.last_at,
    ARRAY(
      SELECT e.id FROM public.episodes e
      WHERE e.id = ANY (mine.covered)
      ORDER BY e.ordinal NULLS LAST, e.id
    ),
    CASE WHEN r.archived_at IS NULL AND cc.closed_at IS NULL AND m.ended_at IS NULL AND m.id IS NOT NULL
      THEN public.get_membership_catch_up_episode_ids(cc.id, m.id) END
  FROM mine
  LEFT JOIN public.collective_cycles cc ON cc.id = mine.cycle_id
  LEFT JOIN public.memberships m ON m.id = mine.membership_id
  LEFT JOIN public.rooms r
    ON r.id = mine.room_id AND r.id IN (SELECT public.my_active_room_ids())
  ORDER BY 2 DESC;
END;
$$;
GRANT EXECUTE ON FUNCTION public.list_viewings(uuid) TO authenticated;
