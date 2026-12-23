-- #46: confirm a watch session in one action that can be sent again.
--
-- Replaces the versions of 20261222070000_room_permissions.sql. The first evening
-- of a title opens its first cycle, for any member; a confirmation made on an
-- outdated screen is refused; the answer says what the screens need.
-- To undo by hand: drop both functions below, then run again the two versions of
-- confirm_watch_session of 20261222070000 and the grant of the second one. A key
-- recorded by one side of this migration is a conflict for the other.

DROP FUNCTION public.confirm_watch_session(uuid, uuid, text, uuid[], uuid[]);
DROP FUNCTION public.confirm_watch_session(uuid, uuid, uuid, text, uuid[], uuid[]);

-- p_cycle_id: NULL when the screen knew no cycle for this title. It cannot mean a
-- re-watch: the resume point is back at the start there, and would not tell.
-- p_resume_ordinal: the resume point the screen showed: the first ordinal when
-- nothing was watched, 0 when the title was finished. It is how a second person
-- confirming the same evening is told that it is saved already.
-- Lock order: key, room/work (advisory, covers the cycle), room, membership.
CREATE FUNCTION public.confirm_watch_session(
  p_room_id uuid,
  p_work_id uuid,
  p_cycle_id uuid,
  p_confirmation_key text,
  p_episode_ids uuid[],
  p_attendee_membership_ids uuid[],
  p_resume_ordinal integer
)
RETURNS TABLE (
  session_id uuid,
  cycle_id uuid,
  confirmed_at timestamptz,
  episode_ids uuid[],
  attendee_names text[],
  resume_ordinal integer,
  already_recorded boolean
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
#variable_conflict use_column
DECLARE
  v_actor_id uuid := public.require_actor_id();
  v_actor_membership_id uuid;
  v_archived_at timestamptz;
  v_hash text;
  v_session public.watch_sessions;
  v_replay boolean;
  v_cycle_id uuid;
  v_closed_at timestamptz;
  v_cycle_number integer;
  v_expected integer;
  v_found integer;
BEGIN
  -- Before any lock: nobody outside the room can make its members wait.
  IF NOT EXISTS (
    SELECT 1 FROM public.my_active_room_ids() AS a(id) WHERE a.id = p_room_id
  ) THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  IF p_confirmation_key IS NULL OR pg_catalog.char_length(pg_catalog.btrim(p_confirmation_key)) = 0 THEN
    RAISE EXCEPTION 'confirmation_key_required' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  -- Before the index refuses it with a raw error.
  IF pg_catalog.char_length(p_confirmation_key) > 200 THEN
    RAISE EXCEPTION 'confirmation_key_too_long' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  IF p_resume_ordinal IS NULL THEN
    RAISE EXCEPTION 'resume_point_required' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.works w WHERE w.id = p_work_id) THEN
    RAISE EXCEPTION 'work_unavailable' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  IF p_cycle_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.collective_cycles cc
    WHERE cc.id = p_cycle_id AND cc.room_id = p_room_id AND cc.work_id = p_work_id
  ) THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  -- One key for two titles at once: the second waits, then is a conflict.
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('session:' || p_room_id::text || ':' || p_confirmation_key, 0)
  );
  PERFORM pg_catalog.pg_advisory_xact_lock(public.cycle_lock_key(p_room_id, p_work_id));

  SELECT r.archived_at INTO v_archived_at
  FROM public.rooms r
  WHERE r.id = p_room_id
  FOR SHARE;

  -- Again under the lock, and before the key lookup: a replay must not answer
  -- someone removed meanwhile.
  SELECT m.id INTO v_actor_membership_id
  FROM public.memberships m
  WHERE m.room_id = p_room_id
    AND m.member_id = v_actor_id
    AND m.ended_at IS NULL
  FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  -- Without the cycle: a first evening is sent again with or without it.
  v_hash := public.canonical_uuid_array_hash(
    p_work_id::text, p_episode_ids, p_attendee_membership_ids
  );

  SELECT * INTO v_session
  FROM public.watch_sessions ws
  WHERE ws.room_id = p_room_id
    AND ws.confirmation_key = p_confirmation_key;
  v_replay := FOUND;

  IF v_replay THEN
    IF v_session.request_payload_hash <> v_hash OR v_session.cycle_id <> p_cycle_id THEN
      RAISE EXCEPTION 'confirmation_key_conflict'
        USING ERRCODE = 'unique_violation', DETAIL = v_session.id::text;
    END IF;
  ELSE
    IF v_archived_at IS NOT NULL THEN
      RAISE EXCEPTION 'room_archived' USING ERRCODE = 'check_violation';
    END IF;

    -- The cycle sent, or else the latest one of the title.
    SELECT cc.id, cc.closed_at, cc.cycle_number INTO v_cycle_id, v_closed_at, v_cycle_number
    FROM public.collective_cycles cc
    WHERE cc.room_id = p_room_id
      AND cc.work_id = p_work_id
      AND (p_cycle_id IS NULL OR cc.id = p_cycle_id)
    ORDER BY cc.cycle_number DESC
    LIMIT 1
    FOR SHARE;

    IF NOT FOUND THEN
      INSERT INTO public.collective_cycles (room_id, work_id, cycle_number)
      VALUES (p_room_id, p_work_id, 1)
      RETURNING id INTO v_cycle_id;
    ELSIF v_closed_at IS NOT NULL THEN
      RAISE EXCEPTION 'cycle_closed' USING ERRCODE = 'check_violation';
    ELSIF p_cycle_id IS NULL AND v_cycle_number > 1 THEN
      RAISE EXCEPTION 'room_progress_changed' USING ERRCODE = 'check_violation';
    END IF;

    IF COALESCE(public.get_cycle_resume_ordinal(v_cycle_id), 0) <> p_resume_ordinal THEN
      RAISE EXCEPTION 'room_progress_changed' USING ERRCODE = 'check_violation';
    END IF;

    SELECT pg_catalog.count(DISTINCT t.id) INTO v_expected
    FROM pg_catalog.unnest(p_episode_ids) AS t(id);

    IF v_expected = 0 THEN
      RAISE EXCEPTION 'episodes_required' USING ERRCODE = 'check_violation';
    END IF;

    SELECT pg_catalog.count(*) INTO v_found
    FROM public.episodes e
    WHERE e.id = ANY (p_episode_ids)
      AND e.work_id = p_work_id
      AND e.kind <> 'special';

    IF v_found <> v_expected THEN
      RAISE EXCEPTION 'invalid_session_episodes' USING ERRCODE = 'check_violation';
    END IF;

    SELECT pg_catalog.count(DISTINCT t.id) INTO v_expected
    FROM pg_catalog.unnest(p_attendee_membership_ids) AS t(id);

    IF v_expected = 0 THEN
      RAISE EXCEPTION 'attendees_required' USING ERRCODE = 'check_violation';
    END IF;

    -- Locked in ID order through commit, so that nobody removed is recorded.
    SELECT pg_catalog.count(*) INTO v_found
    FROM (
      SELECT m.id
      FROM public.memberships m
      WHERE m.id = ANY (p_attendee_membership_ids)
        AND m.room_id = p_room_id
        AND m.ended_at IS NULL
      ORDER BY m.id
      FOR SHARE
    ) locked;

    IF v_found <> v_expected THEN
      RAISE EXCEPTION 'invalid_attendee_admission' USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO public.watch_sessions (
      cycle_id, room_id, work_id, confirmed_by_membership_id,
      confirmed_at, confirmation_key, request_payload_hash
    )
    VALUES (
      v_cycle_id, p_room_id, p_work_id, v_actor_membership_id,
      pg_catalog.clock_timestamp(), p_confirmation_key, v_hash
    )
    RETURNING * INTO v_session;

    INSERT INTO public.watch_session_episodes (session_id, work_id, episode_id)
    SELECT v_session.id, e.work_id, e.id
    FROM public.episodes e
    WHERE e.id = ANY (p_episode_ids);

    -- The name of today: people can have renamed themselves since they joined.
    INSERT INTO public.watch_session_attendees (
      session_id, room_id, membership_id, display_name_snapshot
    )
    SELECT v_session.id, m.room_id, m.id, COALESCE(p.display_name, m.display_name_snapshot)
    FROM public.memberships m
    JOIN public.profiles p ON p.id = m.member_id
    WHERE m.id = ANY (p_attendee_membership_ids);

    INSERT INTO public.viewings (kind, member_id, work_id, room_id, cycle_id, membership_id)
    SELECT 'room', m.member_id, p_work_id, m.room_id, v_cycle_id, m.id
    FROM public.memberships m
    WHERE m.id = ANY (p_attendee_membership_ids)
    ON CONFLICT (membership_id, cycle_id) WHERE kind = 'room' DO NOTHING;

    INSERT INTO public.viewing_episode_coverage (
      viewing_id, work_id, episode_id, source, source_session_id, recorded_at
    )
    SELECT v.id, e.work_id, e.episode_id, 'session', v_session.id, v_session.confirmed_at
    FROM public.viewings v
    CROSS JOIN public.watch_session_episodes e
    WHERE v.kind = 'room'
      AND v.cycle_id = v_cycle_id
      AND v.membership_id = ANY (p_attendee_membership_ids)
      AND e.session_id = v_session.id
    ON CONFLICT (viewing_id, episode_id) DO NOTHING;
  END IF;

  RETURN QUERY
  SELECT
    v_session.id,
    v_session.cycle_id,
    v_session.confirmed_at,
    ARRAY(
      SELECT e.id
      FROM public.watch_session_episodes se
      JOIN public.episodes e ON e.id = se.episode_id
      WHERE se.session_id = v_session.id
      ORDER BY e.ordinal
    ),
    ARRAY(
      SELECT a.display_name_snapshot
      FROM public.watch_session_attendees a
      WHERE a.session_id = v_session.id
      ORDER BY a.display_name_snapshot, a.membership_id
    ),
    public.get_cycle_resume_ordinal(v_session.cycle_id),
    v_replay;
END;
$$;

-- Who to tick by default: the people of the room's latest session, any title, who
-- are in the room now. Past attendance is otherwise readable by name only.
CREATE FUNCTION public.get_last_attendees(p_room_id uuid)
RETURNS TABLE (membership_id uuid)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  PERFORM public.require_actor_id();

  IF NOT EXISTS (
    SELECT 1 FROM public.my_active_room_ids() AS r(id) WHERE r.id = p_room_id
  ) THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  -- By person: someone removed then back has another admission.
  RETURN QUERY
  SELECT now_in.id
  FROM public.watch_session_attendees a
  JOIN public.memberships then_in ON then_in.id = a.membership_id
  JOIN public.memberships now_in
    ON now_in.room_id = p_room_id
    AND now_in.member_id = then_in.member_id
    AND now_in.ended_at IS NULL
  WHERE a.session_id = (
    SELECT ws.id
    FROM public.watch_sessions ws
    WHERE ws.room_id = p_room_id
    ORDER BY ws.confirmed_at DESC, ws.id
    LIMIT 1
  )
  ORDER BY now_in.started_at, now_in.id;
END;
$$;

GRANT EXECUTE ON FUNCTION
  public.confirm_watch_session(uuid, uuid, uuid, text, uuid[], uuid[], integer),
  public.get_last_attendees(uuid)
TO authenticated;
