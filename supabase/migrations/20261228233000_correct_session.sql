-- #51: a confirmed session is corrected, by someone who was there or by the person who runs
-- the room (Philippe, 2026-12-28).
-- To undo by hand: drop the functions, the table and the column, and create list_room_sessions
-- of 20261225080000 again. Corrected sessions stay as corrected; who changed what is lost.

-- 1 as confirmed, one more for each correction.
ALTER TABLE public.watch_sessions
  ADD COLUMN revision integer NOT NULL DEFAULT 1 CHECK (revision >= 1);

-- Who changed what, for good. One row per correction, holding both sides: the episodes, and
-- the attendees with their name at that time. The two attendee lists of a side have the same
-- order, so that an erasure (#67) finds the name of a person.
CREATE TABLE public.watch_session_corrections (
  session_id uuid NOT NULL,
  room_id uuid NOT NULL,
  -- The revision it made.
  revision integer NOT NULL CHECK (revision >= 2),
  corrected_by_membership_id uuid NOT NULL,
  corrected_by_name text NOT NULL,
  corrected_at timestamptz NOT NULL,
  episode_ids_before uuid[] NOT NULL,
  episode_ids_after uuid[] NOT NULL,
  attendee_membership_ids_before uuid[] NOT NULL,
  attendee_names_before text[] NOT NULL,
  attendee_membership_ids_after uuid[] NOT NULL,
  attendee_names_after text[] NOT NULL,
  correction_key text NOT NULL,
  request_payload_hash text NOT NULL,
  CHECK (pg_catalog.cardinality(attendee_membership_ids_before) = pg_catalog.cardinality(attendee_names_before)),
  CHECK (pg_catalog.cardinality(attendee_membership_ids_after) = pg_catalog.cardinality(attendee_names_after)),
  PRIMARY KEY (session_id, revision),
  UNIQUE (session_id, correction_key),
  FOREIGN KEY (session_id, room_id) REFERENCES public.watch_sessions (id, room_id) ON DELETE RESTRICT,
  FOREIGN KEY (corrected_by_membership_id, room_id) REFERENCES public.memberships (id, room_id) ON DELETE RESTRICT
);

-- Closed to everyone. list_room_sessions gives the last correction of a session, and
-- list_session_corrections all of them.
ALTER TABLE public.watch_session_corrections ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.watch_session_corrections FROM PUBLIC, anon, authenticated;

-- Internal. By person: someone removed then back keeps the right given by their old
-- admission. The admission of today has to be open.
CREATE FUNCTION public.may_correct_session(p_session_id uuid, p_room_id uuid, p_member_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.memberships m
    WHERE m.room_id = p_room_id
      AND m.member_id = p_member_id
      AND m.ended_at IS NULL
      AND (m.role = 'creator' OR EXISTS (
        SELECT 1
        FROM public.watch_session_attendees a
        JOIN public.memberships then_in ON then_in.id = a.membership_id
        WHERE a.session_id = p_session_id AND then_in.member_id = p_member_id
      ))
  );
$$;

-- Internal. The session, with the locks of confirm_watch_session: room/work (advisory, covers
-- the cycle), room, membership. Only for someone in the room now.
CREATE FUNCTION public.lock_session_as_member(p_session_id uuid)
RETURNS public.watch_sessions
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_session public.watch_sessions;
BEGIN
  PERFORM public.require_actor_id();

  -- Before any lock: nobody outside the room can make its members wait.
  SELECT * INTO v_session
  FROM public.watch_sessions s
  WHERE s.id = p_session_id
    AND s.room_id IN (SELECT a.id FROM public.my_active_room_ids() AS a(id));

  IF NOT FOUND THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  PERFORM pg_catalog.pg_advisory_xact_lock(
    public.cycle_lock_key(v_session.room_id, v_session.work_id)
  );
  PERFORM 1 FROM public.rooms r WHERE r.id = v_session.room_id FOR SHARE;

  -- Again under the lock: removed or blocked meanwhile.
  PERFORM 1
  FROM public.memberships m
  WHERE m.room_id = v_session.room_id
    AND m.member_id = public.current_actor_id()
    AND m.ended_at IS NULL
  FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  SELECT * INTO v_session FROM public.watch_sessions s WHERE s.id = p_session_id;
  RETURN v_session;
END;
$$;

-- Internal. The episodes of a session, in order.
CREATE FUNCTION public.session_episode_ids(p_session_id uuid)
RETURNS uuid[]
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT ARRAY(
    SELECT e.id
    FROM public.watch_session_episodes se
    JOIN public.episodes e ON e.id = se.episode_id
    WHERE se.session_id = p_session_id
    ORDER BY e.ordinal
  );
$$;

-- Internal. The people of a session and their names of that evening, in one order.
CREATE FUNCTION public.session_attendees(p_session_id uuid, OUT ids uuid[], OUT names text[])
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT COALESCE(pg_catalog.array_agg(a.membership_id ORDER BY a.display_name_snapshot, a.membership_id), '{}'),
    COALESCE(pg_catalog.array_agg(a.display_name_snapshot ORDER BY a.display_name_snapshot, a.membership_id), '{}')
  FROM public.watch_session_attendees a
  WHERE a.session_id = p_session_id;
$$;

-- Internal. One person apart from the others, by person: names change, and two can be the same.
CREATE FUNCTION public.split_attendees(p_ids uuid[], p_names text[], p_member_id uuid, OUT attended boolean, OUT other_names text[])
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT EXISTS (
      SELECT 1 FROM public.memberships m WHERE m.id = ANY (p_ids) AND m.member_id = p_member_id
    ),
    ARRAY(
      SELECT t.name
      FROM unnest(p_ids, p_names) AS t(id, name)
      JOIN public.memberships m ON m.id = t.id
      WHERE m.member_id <> p_member_id
      ORDER BY t.name
    );
$$;

-- Internal. The gap of each person in the room now, as ordinals, by membership.
CREATE FUNCTION public.cycle_gaps(p_cycle_id uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT pg_catalog.jsonb_object_agg(m.id, pg_catalog.to_jsonb(ARRAY(
    SELECT e.ordinal
    FROM pg_catalog.unnest(public.get_membership_catch_up_episode_ids(p_cycle_id, m.id)) AS missed(id)
    JOIN public.episodes e ON e.id = missed.id
    ORDER BY e.ordinal
  )))
  FROM public.collective_cycles cc
  JOIN public.memberships m ON m.room_id = cc.room_id
  WHERE cc.id = p_cycle_id
    AND m.ended_at IS NULL;
$$;

-- p_attendee_membership_ids: people in the room now. Those who left stay in the session by
-- themselves, and nothing of their own history changes.
-- The confirmation keeps its key, its payload, its date and its author: sent again by a
-- phone, it is still recognised.
-- Lock order: that of lock_session_as_member, then the attendees.
CREATE FUNCTION public.correct_watch_session(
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
    IF NOT public.may_correct_session(v_session.id, v_session.room_id, v_actor_id) THEN
      RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF EXISTS (
      SELECT 1 FROM public.rooms r WHERE r.id = v_session.room_id AND r.archived_at IS NOT NULL
    ) THEN
      RAISE EXCEPTION 'room_archived' USING ERRCODE = 'check_violation';
    END IF;
    IF EXISTS (
      SELECT 1 FROM public.collective_cycles cc
      WHERE cc.id = v_session.cycle_id AND cc.closed_at IS NOT NULL
    ) THEN
      RAISE EXCEPTION 'cycle_closed' USING ERRCODE = 'check_violation';
    END IF;
    IF v_session.revision IS DISTINCT FROM p_expected_revision THEN
      RAISE EXCEPTION 'session_changed' USING ERRCODE = 'check_violation';
    END IF;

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

      DELETE FROM public.watch_session_episodes se
      WHERE se.session_id = v_session.id AND se.episode_id <> ALL (v_episodes);
      INSERT INTO public.watch_session_episodes (session_id, work_id, episode_id)
      SELECT v_session.id, v_session.work_id, e.id
      FROM pg_catalog.unnest(v_episodes) AS e(id)
      ON CONFLICT DO NOTHING;

      DELETE FROM public.watch_session_attendees a
      WHERE a.session_id = v_session.id AND a.membership_id <> ALL (v_people);
      -- Someone already there keeps the name of that evening.
      INSERT INTO public.watch_session_attendees (session_id, room_id, membership_id, display_name_snapshot)
      SELECT v_session.id, m.room_id, m.id, COALESCE(p.display_name, m.display_name_snapshot)
      FROM public.memberships m
      JOIN public.profiles p ON p.id = m.member_id
      WHERE m.id = ANY (v_people)
      ON CONFLICT DO NOTHING;

      INSERT INTO public.viewings (kind, member_id, work_id, room_id, cycle_id, membership_id)
      SELECT 'room', m.member_id, v_session.work_id, m.room_id, v_session.cycle_id, m.id
      FROM public.memberships m
      WHERE m.id = ANY (v_people) AND m.ended_at IS NULL
      ON CONFLICT (membership_id, cycle_id) WHERE kind = 'room' DO NOTHING;

      -- Only what this session brought, and only to people in the room now. A viewing left
      -- empty stays: a catch-up can be attached to it.
      DELETE FROM public.viewing_episode_coverage c
      USING public.viewings v
      WHERE v.id = c.viewing_id
        AND v.kind = 'room'
        AND v.cycle_id = v_session.cycle_id
        AND c.source_session_id = v_session.id
        AND v.membership_id <> ALL (v_gone)
        AND (v.membership_id <> ALL (v_people) OR c.episode_id <> ALL (v_episodes));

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
        AND v.cycle_id = v_session.cycle_id
      ORDER BY v.id, se.episode_id, s.confirmed_at, s.id
      ON CONFLICT (viewing_id, episode_id) DO NOTHING;

      UPDATE public.watch_sessions s
      SET revision = s.revision + 1
      WHERE s.id = v_session.id
      RETURNING s.revision INTO v_session.revision;

      INSERT INTO public.watch_session_corrections (
        session_id, room_id, revision, corrected_by_membership_id, corrected_by_name, corrected_at,
        episode_ids_before, episode_ids_after,
        attendee_membership_ids_before, attendee_names_before,
        attendee_membership_ids_after, attendee_names_after,
        correction_key, request_payload_hash
      )
      SELECT v_session.id, v_session.room_id, v_session.revision,
        m.id, COALESCE(p.display_name, m.display_name_snapshot), pg_catalog.clock_timestamp(),
        v_correction.episode_ids_before, public.session_episode_ids(v_session.id),
        v_correction.attendee_membership_ids_before, v_correction.attendee_names_before,
        now_there.ids, now_there.names,
        p_correction_key, v_hash
      FROM public.memberships m
      JOIN public.profiles p ON p.id = m.member_id
      CROSS JOIN public.session_attendees(v_session.id) now_there
      WHERE m.room_id = v_session.room_id
        AND m.member_id = v_actor_id
        AND m.ended_at IS NULL;
    END IF;
  END IF;

  RETURN QUERY
  SELECT v_session.id, v_session.revision, public.session_episode_ids(v_session.id),
    (SELECT s.names FROM public.session_attendees(v_session.id) s),
    public.get_cycle_resume_ordinal(v_session.cycle_id), v_replay;
END;
$$;

-- What the correction would change, by making it and taking it back: the two cannot
-- disagree. Same refusals. One row per person in the room whose gap changes, or a single row
-- without a person when nobody's does. It says no more than get_cycle_progress.
CREATE FUNCTION public.preview_session_correction(
  p_session_id uuid,
  p_episode_ids uuid[],
  p_attendee_membership_ids uuid[],
  p_expected_revision integer
)
RETURNS TABLE (
  resume_ordinal integer,
  membership_id uuid,
  display_name text,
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
  v_before jsonb := public.cycle_gaps(v_session.cycle_id);
  v_after jsonb;
  v_resume integer;
BEGIN
  BEGIN
    SELECT c.resume_ordinal INTO v_resume
    FROM public.correct_watch_session(
      p_session_id, p_episode_ids, p_attendee_membership_ids, p_expected_revision,
      pg_catalog.gen_random_uuid()::text
    ) c;
    v_after := public.cycle_gaps(v_session.cycle_id);
    -- Takes back every write above. The variables keep their values.
    RAISE EXCEPTION USING ERRCODE = 'TI051';
  EXCEPTION WHEN SQLSTATE 'TI051' THEN NULL;
  END;

  RETURN QUERY
  SELECT v_resume, x.id, x.name, x.entering, x.leaving
  FROM (SELECT 1) one
  LEFT JOIN (
    SELECT m.id, m.started_at, COALESCE(p.display_name, m.display_name_snapshot) AS name,
      ARRAY(
        SELECT a::integer FROM pg_catalog.jsonb_array_elements_text(v_after -> m.id::text) a
        EXCEPT SELECT b::integer FROM pg_catalog.jsonb_array_elements_text(v_before -> m.id::text) b
        ORDER BY 1
      ) AS entering,
      ARRAY(
        SELECT b::integer FROM pg_catalog.jsonb_array_elements_text(v_before -> m.id::text) b
        EXCEPT SELECT a::integer FROM pg_catalog.jsonb_array_elements_text(v_after -> m.id::text) a
        ORDER BY 1
      ) AS leaving
    FROM public.memberships m
    JOIN public.profiles p ON p.id = m.member_id
    WHERE m.room_id = v_session.room_id
      AND v_before -> m.id::text <> v_after -> m.id::text
  ) x ON true
  ORDER BY x.started_at, x.id;
END;
$$;

-- Every correction of one session, latest first, for everyone in the room now (Philippe,
-- 2026-12-28): who, when, and only the side that changed, the caller apart from the others.
-- Names are those of the time.
CREATE FUNCTION public.list_session_corrections(p_session_id uuid)
RETURNS TABLE (
  revision integer,
  corrected_by_name text,
  corrected_at timestamptz,
  episode_ordinals_before integer[],
  episode_ordinals_after integer[],
  attended_before boolean,
  other_attendee_names_before text[],
  attended_after boolean,
  other_attendee_names_after text[]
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
    SELECT 1 FROM public.watch_sessions s
    WHERE s.id = p_session_id
      AND s.room_id IN (SELECT a.id FROM public.my_active_room_ids() AS a(id))
  ) THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  RETURN QUERY
  SELECT c.revision, c.corrected_by_name, c.corrected_at,
    CASE WHEN c.episode_ids_before <> c.episode_ids_after THEN ARRAY(
      SELECT e.ordinal FROM public.episodes e WHERE e.id = ANY (c.episode_ids_before) ORDER BY e.ordinal
    ) END,
    CASE WHEN c.episode_ids_before <> c.episode_ids_after THEN ARRAY(
      SELECT e.ordinal FROM public.episodes e WHERE e.id = ANY (c.episode_ids_after) ORDER BY e.ordinal
    ) END,
    b.attended, b.other_names, a.attended, a.other_names
  FROM public.watch_session_corrections c
  LEFT JOIN LATERAL public.split_attendees(c.attendee_membership_ids_before, c.attendee_names_before, v_actor_id) b
    ON c.attendee_membership_ids_before <> c.attendee_membership_ids_after
  LEFT JOIN LATERAL public.split_attendees(c.attendee_membership_ids_after, c.attendee_names_after, v_actor_id) a
    ON c.attendee_membership_ids_before <> c.attendee_membership_ids_after
  WHERE c.session_id = p_session_id
  ORDER BY c.revision DESC;
END;
$$;

-- The history says the revision, the last correction and what it replaced, who can be sent
-- back as attendee, who stays because they left, and whether to offer the correction.
-- New columns: dropped and created again, the old ones first.
-- Newest first, 50 at a time. p_before_session_id: the last session received, NULL
-- for the first call. An unknown one, or one of another room, is room_unavailable.
DROP FUNCTION public.list_room_sessions(uuid, uuid);
CREATE FUNCTION public.list_room_sessions(p_room_id uuid, p_before_session_id uuid)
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
    AND (p_before_session_id IS NULL OR (s.confirmed_at, s.id) < (v_before_at, p_before_session_id))
  ORDER BY s.confirmed_at DESC, s.id DESC
  LIMIT 50;
END;
$$;

GRANT EXECUTE ON FUNCTION public.list_room_sessions(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.correct_watch_session(uuid, uuid[], uuid[], integer, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.preview_session_correction(uuid, uuid[], uuid[], integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.list_session_corrections(uuid) TO authenticated;
