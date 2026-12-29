-- #256: a confirmed session entered by mistake is deleted, by the people who may correct it
-- (Philippe, 2026-12-28).
--
-- The row stays, emptied and marked: the viewings of people who left refer to it and never
-- change, and its confirmation key must stay taken, or an evening kept on a phone would come
-- back. What it was goes to the trace of the corrections, as its last row.
-- To undo by hand: only while no session is deleted, or it would show as an evening without
-- episodes. Then create the functions and the policy as they were, and drop what is new.
ALTER TABLE public.watch_sessions ADD COLUMN deleted_at timestamptz;

-- A deletion has no key and leaves nothing; a correction has one and leaves something. The
-- revision comes last: a deleted session is corrected no more.
ALTER TABLE public.watch_session_corrections
  ALTER COLUMN correction_key DROP NOT NULL,
  ALTER COLUMN request_payload_hash DROP NOT NULL,
  ADD CONSTRAINT watch_session_corrections_deletion_chk CHECK (
    (correction_key IS NULL) = (request_payload_hash IS NULL)
    AND (correction_key IS NULL) = (pg_catalog.cardinality(episode_ids_after) = 0)
    AND (correction_key IS NULL) = (pg_catalog.cardinality(attendee_membership_ids_after) = 0)
  );
CREATE UNIQUE INDEX watch_session_corrections_one_deletion_uidx
  ON public.watch_session_corrections (session_id)
  WHERE correction_key IS NULL;

-- The app reads this table too.
ALTER POLICY active_member ON public.watch_sessions
  USING (deleted_at IS NULL AND room_id IN (SELECT public.my_active_room_ids()));

-- Internal. Whether the caller may change this session now, in the order of the refusals.
CREATE FUNCTION public.require_session_change(p_session public.watch_sessions, p_expected_revision integer)
RETURNS void
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
BEGIN
  IF NOT public.may_correct_session(p_session.id, p_session.room_id, public.current_actor_id()) THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.rooms r WHERE r.id = p_session.room_id AND r.archived_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'room_archived' USING ERRCODE = 'check_violation';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.collective_cycles cc
    WHERE cc.id = p_session.cycle_id AND cc.closed_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'cycle_closed' USING ERRCODE = 'check_violation';
  END IF;
  IF p_session.revision IS DISTINCT FROM p_expected_revision THEN
    RAISE EXCEPTION 'session_changed' USING ERRCODE = 'check_violation';
  END IF;
END;
$$;

-- Internal. The session becomes these episodes and these people, those who left included, and
-- everyone's progress follows. Returns its new revision. Without a key it is a deletion: no
-- episode and nobody. The caller holds the locks and has made the checks.
CREATE FUNCTION public.rewrite_session(
  p_session public.watch_sessions,
  p_episodes uuid[],
  p_people uuid[],
  p_key text,
  p_hash text
)
RETURNS integer
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_before public.watch_session_corrections;
  v_revision integer;
BEGIN
  v_before.episode_ids_before := public.session_episode_ids(p_session.id);
  SELECT s.ids, s.names INTO v_before.attendee_membership_ids_before, v_before.attendee_names_before
  FROM public.session_attendees(p_session.id) s;

  DELETE FROM public.watch_session_episodes se
  WHERE se.session_id = p_session.id AND se.episode_id <> ALL (p_episodes);
  INSERT INTO public.watch_session_episodes (session_id, work_id, episode_id)
  SELECT p_session.id, p_session.work_id, e.id
  FROM pg_catalog.unnest(p_episodes) AS e(id)
  ON CONFLICT DO NOTHING;

  DELETE FROM public.watch_session_attendees a
  WHERE a.session_id = p_session.id AND a.membership_id <> ALL (p_people);
  -- Someone already there keeps the name of that evening.
  INSERT INTO public.watch_session_attendees (session_id, room_id, membership_id, display_name_snapshot)
  SELECT p_session.id, m.room_id, m.id, COALESCE(p.display_name, m.display_name_snapshot)
  FROM public.memberships m
  JOIN public.profiles p ON p.id = m.member_id
  WHERE m.id = ANY (p_people)
  ON CONFLICT DO NOTHING;

  INSERT INTO public.viewings (kind, member_id, work_id, room_id, cycle_id, membership_id)
  SELECT 'room', m.member_id, p_session.work_id, m.room_id, p_session.cycle_id, m.id
  FROM public.memberships m
  WHERE m.id = ANY (p_people) AND m.ended_at IS NULL
  ON CONFLICT (membership_id, cycle_id) WHERE kind = 'room' DO NOTHING;

  -- Only what this session brought, and only to people in the room now. A viewing left
  -- empty stays: a catch-up can be attached to it.
  DELETE FROM public.viewing_episode_coverage c
  USING public.viewings v, public.memberships m
  WHERE v.id = c.viewing_id
    AND m.id = v.membership_id
    AND m.ended_at IS NULL
    AND v.kind = 'room'
    AND v.cycle_id = p_session.cycle_id
    AND c.source_session_id = p_session.id
    AND (v.membership_id <> ALL (p_people) OR c.episode_id <> ALL (p_episodes));

  -- What this session brings now, and what another evening of the same admission had also
  -- shown: the oldest one gives it back.
  INSERT INTO public.viewing_episode_coverage (
    viewing_id, work_id, episode_id, source, source_session_id, recorded_at
  )
  SELECT DISTINCT ON (v.id, se.episode_id)
    v.id, v.work_id, se.episode_id, 'session', s.id, s.confirmed_at
  FROM public.viewings v
  JOIN public.memberships m ON m.id = v.membership_id AND m.ended_at IS NULL
  JOIN public.watch_session_attendees a ON a.membership_id = m.id
  JOIN public.watch_sessions s ON s.id = a.session_id AND s.cycle_id = v.cycle_id
  JOIN public.watch_session_episodes se ON se.session_id = s.id
  WHERE v.kind = 'room'
    AND v.cycle_id = p_session.cycle_id
  ORDER BY v.id, se.episode_id, s.confirmed_at, s.id
  ON CONFLICT (viewing_id, episode_id) DO NOTHING;

  UPDATE public.watch_sessions s
  SET revision = s.revision + 1,
    deleted_at = CASE WHEN p_key IS NULL THEN v_now END
  WHERE s.id = p_session.id
  RETURNING s.revision INTO v_revision;

  INSERT INTO public.watch_session_corrections (
    session_id, room_id, revision, corrected_by_membership_id, corrected_by_name, corrected_at,
    episode_ids_before, episode_ids_after,
    attendee_membership_ids_before, attendee_names_before,
    attendee_membership_ids_after, attendee_names_after,
    correction_key, request_payload_hash
  )
  SELECT p_session.id, p_session.room_id, v_revision,
    m.id, COALESCE(p.display_name, m.display_name_snapshot), v_now,
    v_before.episode_ids_before, public.session_episode_ids(p_session.id),
    v_before.attendee_membership_ids_before, v_before.attendee_names_before,
    now_there.ids, now_there.names,
    p_key, p_hash
  FROM public.memberships m
  JOIN public.profiles p ON p.id = m.member_id
  CROSS JOIN public.session_attendees(p_session.id) now_there
  WHERE m.room_id = p_session.room_id
    AND m.member_id = public.current_actor_id()
    AND m.ended_at IS NULL;

  -- Blocked since the check: nothing changes without its trace.
  IF NOT FOUND THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  RETURN v_revision;
END;
$$;

-- As in 20261228233000_correct_session.sql. What it shares with a deletion moved to the two
-- functions above, and a deleted session is refused.
CREATE OR REPLACE FUNCTION public.correct_watch_session(
  p_session_id uuid,
  p_episode_ids uuid[],
  p_attendee_membership_ids uuid[],
  p_expected_revision integer,
  p_correction_key text
)
RETURNS TABLE (
  session_id uuid,
  revision integer,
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
  v_session public.watch_sessions := public.lock_session_as_member(p_session_id);
  v_correction public.watch_session_corrections;
  v_hash text;
  v_replay boolean;
  v_episodes uuid[];
  v_people uuid[];
  v_gone uuid[];
  v_found integer;
BEGIN
  -- Before the key: a correction already made is gone too.
  IF v_session.deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'session_deleted' USING ERRCODE = 'check_violation';
  END IF;

  IF p_correction_key IS NULL OR pg_catalog.char_length(pg_catalog.btrim(p_correction_key)) = 0 THEN
    RAISE EXCEPTION 'correction_key_required' USING ERRCODE = 'invalid_parameter_value';
  END IF;
  IF pg_catalog.char_length(p_correction_key) > 200 THEN
    RAISE EXCEPTION 'correction_key_too_long' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  v_hash := public.canonical_uuid_array_hash(
    COALESCE(p_expected_revision::text, ''), p_episode_ids, p_attendee_membership_ids
  );

  SELECT * INTO v_correction
  FROM public.watch_session_corrections c
  WHERE c.session_id = p_session_id
    AND c.correction_key = p_correction_key;
  v_replay := FOUND;

  -- Before everything else that can have changed since: the right to correct (they may have
  -- taken themselves out), the archive, the viewing and the revision.
  IF v_replay THEN
    IF v_correction.request_payload_hash <> v_hash OR NOT EXISTS (
      SELECT 1 FROM public.memberships m
      WHERE m.id = v_correction.corrected_by_membership_id AND m.member_id = v_actor_id
    ) THEN
      RAISE EXCEPTION 'correction_key_conflict' USING ERRCODE = 'unique_violation';
    END IF;
  ELSE
    PERFORM public.require_session_change(v_session, p_expected_revision);

    v_episodes := ARRAY(
      SELECT DISTINCT t.id FROM pg_catalog.unnest(p_episode_ids) AS t(id) WHERE t.id IS NOT NULL
    );
    v_people := ARRAY(
      SELECT DISTINCT t.id FROM pg_catalog.unnest(p_attendee_membership_ids) AS t(id) WHERE t.id IS NOT NULL
    );

    IF pg_catalog.cardinality(v_episodes) = 0 THEN
      RAISE EXCEPTION 'episodes_required' USING ERRCODE = 'check_violation';
    END IF;
    IF (
      SELECT pg_catalog.count(*) FROM public.episodes e
      WHERE e.id = ANY (v_episodes) AND e.work_id = v_session.work_id AND e.kind <> 'special'
    ) <> pg_catalog.cardinality(v_episodes) THEN
      RAISE EXCEPTION 'invalid_session_episodes' USING ERRCODE = 'check_violation';
    END IF;

    -- Locked in ID order through commit, those taken out too, so that nobody leaves halfway.
    PERFORM 1
    FROM public.memberships m
    WHERE m.room_id = v_session.room_id
      AND (m.id = ANY (v_people) OR EXISTS (
        SELECT 1 FROM public.watch_session_attendees a
        WHERE a.session_id = v_session.id AND a.membership_id = m.id
      ))
    ORDER BY m.id
    FOR SHARE;

    -- In the room now, and already there that evening: the limit of a gap.
    SELECT pg_catalog.count(*) INTO v_found
    FROM public.memberships m
    WHERE m.id = ANY (v_people)
      AND m.room_id = v_session.room_id
      AND m.ended_at IS NULL
      AND (m.started_at <= v_session.confirmed_at OR EXISTS (
        SELECT 1 FROM public.watch_session_attendees a
        WHERE a.session_id = v_session.id AND a.membership_id = m.id
      ));
    IF v_found <> pg_catalog.cardinality(v_people) THEN
      RAISE EXCEPTION 'invalid_attendee_admission' USING ERRCODE = 'check_violation';
    END IF;

    v_gone := ARRAY(
      SELECT a.membership_id
      FROM public.watch_session_attendees a
      JOIN public.memberships m ON m.id = a.membership_id
      WHERE a.session_id = v_session.id AND m.ended_at IS NOT NULL
    );
    v_people := v_people || v_gone;
    IF pg_catalog.cardinality(v_people) = 0 THEN
      RAISE EXCEPTION 'attendees_required' USING ERRCODE = 'check_violation';
    END IF;

    v_correction.episode_ids_before := public.session_episode_ids(v_session.id);
    SELECT s.ids, s.names INTO v_correction.attendee_membership_ids_before, v_correction.attendee_names_before
    FROM public.session_attendees(v_session.id) s;

    -- Nothing changed: no trace and no revision.
    IF NOT (v_episodes @> v_correction.episode_ids_before AND v_episodes <@ v_correction.episode_ids_before
      AND v_people @> v_correction.attendee_membership_ids_before
      AND v_people <@ v_correction.attendee_membership_ids_before) THEN
      v_session.revision := public.rewrite_session(v_session, v_episodes, v_people, p_correction_key, v_hash);
    END IF;
  END IF;

  RETURN QUERY
  SELECT v_session.id, v_session.revision, public.session_episode_ids(v_session.id),
    (SELECT s.names FROM public.session_attendees(v_session.id) s),
    public.get_cycle_resume_ordinal(v_session.cycle_id), v_replay;
END;
$$;

-- Internal. The ordinals of the episodes of one list of IDs that are not in the other.
CREATE FUNCTION public.ordinals_only_in(p_ids jsonb, p_others jsonb)
RETURNS integer[]
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT ARRAY(
    SELECT e.ordinal
    FROM pg_catalog.jsonb_array_elements_text(p_ids) AS i(id)
    JOIN public.episodes e ON e.id = i.id::uuid
    WHERE NOT p_others @> pg_catalog.to_jsonb(i.id)
    ORDER BY e.ordinal
  );
$$;

-- Same people as a correction. No key: a session is deleted once, and whoever asks again gets
-- the same answer. Nothing brings it back (Philippe, 2026-12-28).
-- Lock order: that of lock_session_as_member. The lock of the room keeps everyone in it.
CREATE FUNCTION public.delete_watch_session(p_session_id uuid, p_expected_revision integer)
RETURNS TABLE (session_id uuid, resume_ordinal integer, already_deleted boolean)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_session public.watch_sessions := public.lock_session_as_member(p_session_id);
BEGIN
  IF v_session.deleted_at IS NULL THEN
    PERFORM public.require_session_change(v_session, p_expected_revision);
    PERFORM public.rewrite_session(v_session, '{}', '{}', NULL, NULL);
  END IF;

  RETURN QUERY
  SELECT v_session.id, public.get_cycle_resume_ordinal(v_session.cycle_id), v_session.deleted_at IS NOT NULL;
END;
$$;

-- What the deletion would change, by making it and taking it back: the two cannot disagree.
-- Same refusals, and session_deleted. One row per person whose progress changes, or a single
-- row without a person. It says no more than get_cycle_progress and get_current_title.
--   removed_ordinals: no longer seen with this room.
--   entering_ordinals, leaving_ordinals: what enters and leaves what they have to catch up.
CREATE FUNCTION public.preview_session_deletion(p_session_id uuid, p_expected_revision integer)
RETURNS TABLE (
  resume_before integer,
  resume_after integer,
  state_before text,
  state_after text,
  is_current_title boolean,
  was_only_session boolean,
  membership_id uuid,
  display_name text,
  removed_ordinals integer[],
  entering_ordinals integer[],
  leaving_ordinals integer[]
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
#variable_conflict use_column
DECLARE
  -- Held until the end: nothing is confirmed between the two readings.
  v_session public.watch_sessions := public.lock_session_as_member(p_session_id);
  v_before jsonb;
  v_after jsonb;
  v_resume_before integer := public.get_cycle_resume_ordinal(v_session.cycle_id);
  v_resume_after integer;
  v_state_before text := public.room_title_state(v_session.room_id, v_session.work_id);
  v_state_after text;
BEGIN
  IF v_session.deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'session_deleted' USING ERRCODE = 'check_violation';
  END IF;

  SELECT pg_catalog.jsonb_object_agg(p.membership_id, pg_catalog.to_jsonb(p)) INTO v_before
  FROM public.get_cycle_progress(v_session.cycle_id) p;
  BEGIN
    SELECT d.resume_ordinal INTO v_resume_after
    FROM public.delete_watch_session(p_session_id, p_expected_revision) d;
    v_state_after := public.room_title_state(v_session.room_id, v_session.work_id);
    SELECT pg_catalog.jsonb_object_agg(p.membership_id, pg_catalog.to_jsonb(p)) INTO v_after
    FROM public.get_cycle_progress(v_session.cycle_id) p;
    -- Takes back every write above. The variables keep their values.
    RAISE EXCEPTION USING ERRCODE = 'TI051';
  EXCEPTION WHEN SQLSTATE 'TI051' THEN NULL;
  END;

  RETURN QUERY
  SELECT v_resume_before, v_resume_after, v_state_before, v_state_after,
    EXISTS (
      SELECT 1 FROM public.playlist_entries e
      WHERE e.room_id = v_session.room_id AND e.work_id = v_session.work_id
        AND e.started_at IS NOT NULL AND e.ended_at IS NULL
    ),
    NOT EXISTS (
      SELECT 1 FROM public.watch_sessions s
      WHERE s.cycle_id = v_session.cycle_id AND s.id <> v_session.id AND s.deleted_at IS NULL
    ),
    x.id, x.name, x.removed, x.entering, x.leaving
  FROM (SELECT 1) one
  LEFT JOIN (
    SELECT m.id, m.started_at, b.value ->> 'display_name' AS name,
      public.ordinals_only_in(b.value -> 'covered_episode_ids', a.value -> 'covered_episode_ids') AS removed,
      public.ordinals_only_in(a.value -> 'outstanding_episode_ids', b.value -> 'outstanding_episode_ids') AS entering,
      public.ordinals_only_in(b.value -> 'outstanding_episode_ids', a.value -> 'outstanding_episode_ids') AS leaving
    FROM pg_catalog.jsonb_each(v_before) b
    JOIN pg_catalog.jsonb_each(v_after) a ON a.key = b.key
    JOIN public.memberships m ON m.id = b.key::uuid
    WHERE a.value - 'display_name' <> b.value - 'display_name'
  ) x ON true
  ORDER BY x.started_at, x.id;
END;
$$;

-- The deleted sessions of a room, latest deletion first, for everyone in the room now
-- (Philippe, 2026-12-28): who, when, and what it was. Names are those of the time.
-- Apart from list_room_sessions, which an app that knows nothing of this reads.
-- revision: its earlier corrections, if any, are in list_session_corrections.
CREATE FUNCTION public.list_deleted_sessions(p_room_id uuid)
RETURNS TABLE (
  session_id uuid,
  work_id uuid,
  cycle_number integer,
  confirmed_at timestamptz,
  deleted_by_name text,
  deleted_at timestamptz,
  episode_ordinals integer[],
  attended boolean,
  other_attendee_names text[],
  former_attendee_names text[],
  revision integer
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.my_active_room_ids() AS a(id) WHERE a.id = p_room_id
  ) THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  RETURN QUERY
  SELECT s.id, s.work_id, cc.cycle_number, s.confirmed_at, c.corrected_by_name, s.deleted_at,
    ARRAY(SELECT e.ordinal FROM public.episodes e WHERE e.id = ANY (c.episode_ids_before) ORDER BY e.ordinal),
    b.attended, b.other_names,
    ARRAY(
      SELECT t.name
      FROM unnest(c.attendee_membership_ids_before, c.attendee_names_before) AS t(id, name)
      JOIN public.memberships m ON m.id = t.id
      WHERE m.ended_at IS NOT NULL
      ORDER BY t.name
    ),
    s.revision
  FROM public.watch_sessions s
  JOIN public.collective_cycles cc ON cc.id = s.cycle_id
  JOIN public.watch_session_corrections c ON c.session_id = s.id AND c.revision = s.revision
  CROSS JOIN LATERAL public.split_attendees(c.attendee_membership_ids_before, c.attendee_names_before, v_actor_id) b
  WHERE s.room_id = p_room_id
    AND s.deleted_at IS NOT NULL
  ORDER BY s.deleted_at DESC, s.id;
END;
$$;

-- ---------------------------------------------------------------------------
-- What reads a session, as before but without the deleted ones
-- ---------------------------------------------------------------------------

-- As in 20261223180000_confirm_session.sql: a deleted evening sent again by a phone (#50) is
-- not saved again in silence.
CREATE OR REPLACE FUNCTION public.confirm_watch_session(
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
    IF v_session.deleted_at IS NOT NULL THEN
      RAISE EXCEPTION 'session_deleted' USING ERRCODE = 'check_violation';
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

-- As in 20261226130000_get_confirmation.sql: only its author learns that it was deleted.
CREATE OR REPLACE FUNCTION public.get_confirmation(p_room_id uuid, p_key text)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
  v_session_id uuid;
  v_deleted_at timestamptz;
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
  SELECT ws.id, ws.deleted_at INTO v_session_id, v_deleted_at
  FROM public.watch_sessions ws
  JOIN public.memberships m ON m.id = ws.confirmed_by_membership_id
  WHERE ws.room_id = p_room_id
    AND ws.confirmation_key = p_key
    AND m.member_id = v_actor_id;

  IF v_deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'session_deleted' USING ERRCODE = 'check_violation';
  END IF;

  RETURN v_session_id;
END;
$$;

-- As in 20261223180000_confirm_session.sql.
CREATE OR REPLACE FUNCTION public.get_last_attendees(p_room_id uuid)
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
      AND ws.deleted_at IS NULL
    ORDER BY ws.confirmed_at DESC, ws.id
    LIMIT 1
  )
  ORDER BY now_in.started_at, now_in.id;
END;
$$;

-- The two as in 20261224234500_current_title.sql.
CREATE OR REPLACE FUNCTION public.playlist_entry_started(p_entry public.playlist_entries)
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT p_entry.started_at IS NOT NULL OR EXISTS (
    SELECT 1 FROM public.watch_sessions ws
    WHERE ws.room_id = p_entry.room_id
      AND ws.work_id = p_entry.work_id
      AND ws.confirmed_at >= p_entry.created_at
      AND ws.deleted_at IS NULL
  );
$$;

CREATE OR REPLACE FUNCTION public.stop_title(p_room_id uuid, p_entry_id uuid, p_in_progress boolean)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_entry public.playlist_entries;
  v_state text;
BEGIN
  PERFORM public.lock_room_as_member(p_room_id);

  SELECT * INTO v_entry
  FROM public.playlist_entries e
  WHERE e.id = p_entry_id
    AND e.room_id = p_room_id
    AND e.ended_at IS NULL;

  IF NOT FOUND OR (v_entry.started_at IS NOT NULL) IS DISTINCT FROM p_in_progress THEN
    RETURN false;
  END IF;

  IF NOT public.playlist_entry_started(v_entry) THEN
    RAISE EXCEPTION 'title_not_started' USING ERRCODE = 'check_violation';
  END IF;

  v_state := public.room_title_state(p_room_id, v_entry.work_id);

  IF p_in_progress AND v_state <> 'finished' AND NOT EXISTS (
    SELECT 1 FROM public.watch_sessions ws
    WHERE ws.room_id = p_room_id
      AND ws.work_id = v_entry.work_id
      AND ws.confirmed_at >= v_entry.started_at
      AND ws.deleted_at IS NULL
  ) THEN
    PERFORM public.send_title_to_front(v_entry);
    RETURN true;
  END IF;

  UPDATE public.playlist_entries e
  SET position = NULL,
    ended_at = pg_catalog.clock_timestamp(),
    outcome = CASE v_state WHEN 'finished' THEN 'finished' ELSE 'stopped' END
  WHERE e.id = p_entry_id;
  RETURN true;
END;
$$;

-- As in 20261228233000_correct_session.sql. A page still starts after a session deleted since.
CREATE OR REPLACE FUNCTION public.list_room_sessions(p_room_id uuid, p_before_session_id uuid)
RETURNS TABLE (
  session_id uuid,
  work_id uuid,
  cycle_id uuid,
  cycle_number integer,
  confirmed_at timestamptz,
  episode_ordinals integer[],
  attended boolean,
  other_attendee_names text[],
  revision integer,
  corrected_by_name text,
  corrected_at timestamptz,
  attendee_membership_ids uuid[],
  can_correct boolean,
  former_attendee_names text[],
  previous_episode_ordinals integer[],
  previous_attended boolean,
  previous_other_attendee_names text[]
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
    ),
    s.revision, last.corrected_by_name, last.corrected_at,
    ARRAY(
      SELECT m.id
      FROM public.watch_session_attendees a
      JOIN public.memberships m ON m.id = a.membership_id
      WHERE a.session_id = s.id AND m.ended_at IS NULL
      ORDER BY m.started_at, m.id
    ),
    r.archived_at IS NULL AND cc.closed_at IS NULL
      AND public.may_correct_session(s.id, s.room_id, v_actor_id),
    ARRAY(
      SELECT a.display_name_snapshot
      FROM public.watch_session_attendees a
      JOIN public.memberships m ON m.id = a.membership_id
      WHERE a.session_id = s.id AND m.ended_at IS NOT NULL
      ORDER BY a.display_name_snapshot
    ),
    -- Only what the last correction changed; the caller apart from the others, by person.
    CASE WHEN last.episode_ids_before <> last.episode_ids_after THEN ARRAY(
      SELECT e.ordinal FROM public.episodes e WHERE e.id = ANY (last.episode_ids_before) ORDER BY e.ordinal
    ) END,
    before.attended, before.other_names
  FROM public.watch_sessions s
  JOIN public.rooms r ON r.id = s.room_id
  JOIN public.collective_cycles cc ON cc.id = s.cycle_id
  LEFT JOIN public.watch_session_corrections last
    ON last.session_id = s.id AND last.revision = s.revision
  LEFT JOIN LATERAL public.split_attendees(last.attendee_membership_ids_before, last.attendee_names_before, v_actor_id) before
    ON last.attendee_membership_ids_before <> last.attendee_membership_ids_after
  WHERE s.room_id = p_room_id
    AND s.deleted_at IS NULL
    AND (p_before_session_id IS NULL OR (s.confirmed_at, s.id) < (v_before_at, p_before_session_id))
  ORDER BY s.confirmed_at DESC, s.id DESC
  LIMIT 50;
END;
$$;

-- As in 20261226190000_list_catch_ups.sql.
CREATE OR REPLACE FUNCTION public.list_catch_ups()
RETURNS TABLE (
  room_id uuid,
  work_id uuid,
  cycle_id uuid,
  episode_ids uuid[],
  episode_ordinals integer[]
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
BEGIN
  RETURN QUERY
  -- Materialized: the gap is computed once per viewing, not once per use.
  WITH gaps AS MATERIALIZED (
    SELECT cc.room_id, cc.work_id, cc.id AS cycle_id,
      public.get_membership_catch_up_episode_ids(cc.id, m.id) AS episode_ids
    FROM public.memberships m
    JOIN public.rooms r ON r.id = m.room_id
    JOIN public.collective_cycles cc ON cc.room_id = m.room_id
    WHERE m.member_id = v_actor_id
      AND m.ended_at IS NULL
      AND r.archived_at IS NULL
      AND cc.closed_at IS NULL
  ),
  -- The numbers of every gap in one pass: one lookup per gap is a third slower. Both lists
  -- follow the ordinal, which is unique within a work. An empty gap has no row here.
  numbers AS (
    SELECT g.cycle_id, pg_catalog.array_agg(e.ordinal ORDER BY e.ordinal) AS ordinals
    FROM gaps g
    CROSS JOIN LATERAL pg_catalog.unnest(g.episode_ids) AS missed(id)
    JOIN public.episodes e ON e.id = missed.id
    GROUP BY g.cycle_id
  )
  SELECT g.room_id, g.work_id, g.cycle_id, g.episode_ids, n.ordinals
  FROM gaps g
  JOIN numbers n ON n.cycle_id = g.cycle_id
  ORDER BY (
    SELECT pg_catalog.max(ws.confirmed_at) FROM public.watch_sessions ws
    WHERE ws.cycle_id = g.cycle_id AND ws.deleted_at IS NULL
  ) DESC, g.room_id, g.work_id;
END;
$$;

-- As in 20261229010000_home_signals.sql: the dates go back to the session before.
CREATE OR REPLACE FUNCTION public.list_resumes()
RETURNS TABLE (
  room_id uuid,
  room_name text,
  member_count integer,
  work_id uuid,
  cycle_id uuid,
  state text,
  resume_ordinal integer,
  missed_ordinals integer[],
  next_entry_id uuid,
  next_work_id uuid,
  last_activity_at timestamptz,
  signal text,
  new_episode_count integer,
  title_activity_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
  v_today date := (pg_catalog.now() AT TIME ZONE 'UTC')::date;
BEGIN
  RETURN QUERY
  WITH room_cards AS (
    SELECT r.id AS room_id, r.name, m.started_at AS joined_at,
      (
        SELECT pg_catalog.count(*)::integer FROM public.memberships o
        WHERE o.room_id = r.id AND o.ended_at IS NULL
      ) AS member_count,
      t.work_id, t.cycle_id, t.state, t.resume_ordinal,
      ARRAY(
        SELECT e.ordinal
        FROM public.collective_cycles cc
        CROSS JOIN LATERAL pg_catalog.unnest(
          public.get_membership_catch_up_episode_ids(cc.id, m.id)
        ) AS missed(id)
        JOIN public.episodes e ON e.id = missed.id
        WHERE cc.id = t.cycle_id AND cc.closed_at IS NULL
        ORDER BY e.ordinal
      ) AS missed_ordinals,
      n.entry_id AS next_entry_id, n.work_id AS next_work_id,
      (
        SELECT pg_catalog.max(ws.confirmed_at) FROM public.watch_sessions ws
        WHERE ws.room_id = r.id AND ws.deleted_at IS NULL
      ) AS last_activity_at,
      (
        SELECT pg_catalog.max(ws.confirmed_at) FROM public.watch_sessions ws
        WHERE ws.cycle_id = t.cycle_id AND ws.deleted_at IS NULL
      ) AS title_activity_at
    FROM public.memberships m
    JOIN public.rooms r ON r.id = m.room_id
    LEFT JOIN LATERAL public.get_current_title(r.id) t ON true
    LEFT JOIN LATERAL (
      SELECT p.entry_id, p.work_id
      FROM public.list_playlist(r.id) WITH ORDINALITY AS p(
        entry_id, work_id, proposer, created_at, mine, can_withdraw, can_stop, state, place
      )
      WHERE p.state = 'ready' AND t.state IS DISTINCT FROM 'watching'
      ORDER BY p.place
      LIMIT 1
    ) n ON true
    WHERE m.member_id = v_actor_id
      AND m.ended_at IS NULL
      AND r.archived_at IS NULL
  ),
  latest AS (
    SELECT DISTINCT ON (v.work_id) v.id, v.work_id
    FROM public.viewings v
    WHERE v.member_id = v_actor_id
      AND v.kind = 'solo'
      AND v.catch_up_target_viewing_id IS NULL
    ORDER BY v.work_id, v.created_at DESC, v.id DESC
  ),
  seen AS (
    SELECT l.work_id, pg_catalog.max(c.recorded_at) AS last_activity_at,
      COALESCE(pg_catalog.max(e.ordinal), 0) AS last_ordinal
    FROM latest l
    JOIN public.viewing_episode_coverage c ON c.viewing_id = l.id
    JOIN public.episodes e ON e.id = c.episode_id
    GROUP BY l.work_id
  ),
  solo_cards AS (
    SELECT s.work_id, s.last_activity_at, x.ordinal
    FROM seen s
    CROSS JOIN LATERAL (
      SELECT pg_catalog.min(e.ordinal) AS ordinal
      FROM public.episodes e
      WHERE e.work_id = s.work_id AND e.ordinal > s.last_ordinal
    ) x
    WHERE x.ordinal IS NOT NULL
    ORDER BY s.last_activity_at DESC, s.work_id
    LIMIT 50
  ),
  cards AS (
    SELECT * FROM room_cards
    UNION ALL
    SELECT NULL, NULL, NULL, NULL, s.work_id, NULL, 'watching', s.ordinal, '{}',
      NULL, NULL, s.last_activity_at, s.last_activity_at
    FROM solo_cards s
  )
  SELECT c.room_id, c.name, c.member_count, c.work_id, c.cycle_id, c.state,
    c.resume_ordinal, c.missed_ordinals, c.next_entry_id, c.next_work_id,
    c.last_activity_at, g.signal,
    CASE WHEN g.signal = 'new_episodes' THEN f.episode_count END,
    c.title_activity_at
  FROM cards c
  LEFT JOIN public.library_entries l ON l.member_id = v_actor_id AND l.work_id = c.work_id
  CROSS JOIN LATERAL (
    SELECT pg_catalog.count(*)::integer AS episode_count, pg_catalog.max(e.air_date) AS latest,
      pg_catalog.bool_or(e.ordinal = c.resume_ordinal) AS resume_is_new
    FROM public.episodes e
    WHERE e.work_id = c.work_id
      AND e.ordinal >= c.resume_ordinal
      AND e.air_date > (c.title_activity_at AT TIME ZONE 'UTC')::date
      AND e.air_date <= v_today
  ) f
  CROSS JOIN LATERAL (
    SELECT CASE
      WHEN c.resume_ordinal IS NULL OR l.status = 'dropped' THEN NULL
      WHEN f.resume_is_new AND f.latest + 21 > v_today THEN 'new_episodes'
      WHEN l.status = 'on_hold' THEN NULL
      WHEN c.title_activity_at <= pg_catalog.now() - interval '21 days' THEN 'inactive'
    END AS signal
  ) g
  ORDER BY c.last_activity_at DESC NULLS LAST, c.room_id IS NULL, c.joined_at DESC,
    c.room_id, c.work_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.delete_watch_session(uuid, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.preview_session_deletion(uuid, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.list_deleted_sessions(uuid) TO authenticated;
