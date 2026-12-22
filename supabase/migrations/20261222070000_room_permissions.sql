-- #73: what a signed-in person can read and call. Everything else stays closed.
--
-- - Rows by policy, columns by grant: `authenticated` never receives a whole
--   table, so a column added later is closed until someone grants it.
-- - Writes go through functions. No client role writes a table.
-- - Every policy and function reads the caller from current_actor_id(), and
--   looks membership up when it runs: a removal takes effect at the next call,
--   with the session still valid.
-- - #16, #17 and #58 add their own operations and grant them in their migration.

-- ---------------------------------------------------------------------------
-- 1. The caller
-- ---------------------------------------------------------------------------

-- NULL without a person. An anonymous sign-in has the role `authenticated` and a
-- real ID: it is refused here, for every policy and function at once.
CREATE FUNCTION public.current_actor_id()
RETURNS uuid
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT CASE
    WHEN NULLIF(pg_catalog.current_setting('request.jwt.claims', true), '')::jsonb
      ->> 'is_anonymous' = 'true' THEN NULL
    ELSE auth.uid()
  END;
$$;

CREATE FUNCTION public.require_actor_id()
RETURNS uuid
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.current_actor_id();
BEGIN
  IF v_actor_id IS NULL THEN
    RAISE EXCEPTION 'not_authenticated' USING ERRCODE = 'insufficient_privilege';
  END IF;
  RETURN v_actor_id;
END;
$$;

-- Elevated so that the policy on `memberships` does not call itself.
CREATE FUNCTION public.my_active_room_ids()
RETURNS SETOF uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT m.room_id
  FROM public.memberships m
  WHERE m.member_id = public.current_actor_id()
    AND m.ended_at IS NULL;
$$;

CREATE INDEX memberships_member_idx ON public.memberships (member_id);
CREATE INDEX viewings_member_idx ON public.viewings (member_id);

-- ---------------------------------------------------------------------------
-- 2. Names with nothing visible
-- ---------------------------------------------------------------------------

-- As in #72, and a name made only of variation selectors, U+FFFC or tag
-- characters is no name. Beside something visible they are kept: hearts and some
-- flags end with them.
CREATE OR REPLACE FUNCTION public.clean_name(p_name text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT CASE WHEN c.name !~
      '^[ \u00AD\u034F\u061C\u115F\u1160\u1680\u180E\u2000-\u200F\u202A-\u202F\u205F-\u206F\u2800\u3000\u3164\uFEFF\uFFA0\uFE00-\uFE0F\uFFFC\U000E0001\U000E0020-\U000E007F\U000E0100-\U000E01EF]*$'
    THEN c.name END
  FROM (
    SELECT pg_catalog.regexp_replace(
      pg_catalog.regexp_replace(p_name, '[\s\u0001-\u001F\u007F-\u00A0\u2028\u2029]+', ' ', 'g'),
      '^[ \u00AD\u034F\u061C\u115F\u1160\u1680\u180E\u2000-\u200F\u202A-\u202F\u205F-\u206F\u2800\u3000\u3164\uFEFF\uFFA0]+'
      '|[ \u00AD\u034F\u061C\u115F\u1160\u1680\u180E\u2000-\u200F\u202A-\u202F\u205F-\u206F\u2800\u3000\u3164\uFEFF\uFFA0]+$',
      '', 'g'
    ) AS name
  ) c;
$$;

-- ---------------------------------------------------------------------------
-- 3. Tables: columns, then rows
-- ---------------------------------------------------------------------------

GRANT SELECT (id, display_name) ON public.profiles TO authenticated;
GRANT SELECT (id, name, archived_at, created_at) ON public.rooms TO authenticated;
GRANT SELECT (
  id, room_id, member_id, role, display_name_snapshot, started_at, ended_at, end_reason
) ON public.memberships TO authenticated;
GRANT SELECT (id, kind, title) ON public.works TO authenticated;
GRANT SELECT (id, work_id, season_number, part_number, is_specials, title)
  ON public.segments TO authenticated;
GRANT SELECT (
  id, work_id, segment_id, kind, season_number, episode_number, ordinal, title
) ON public.episodes TO authenticated;
GRANT SELECT (from_work_id, to_work_id, relation_type, verified_at)
  ON public.editorial_relations TO authenticated;
-- Not proposer_id: past attribution is the stored name only.
GRANT SELECT (
  id, room_id, work_id, proposer_display_name_snapshot, position, created_at
) ON public.playlist_entries TO authenticated;
GRANT SELECT (id, room_id, work_id, cycle_number, started_at, closed_at)
  ON public.collective_cycles TO authenticated;
GRANT SELECT (id, cycle_id, room_id, work_id, confirmed_at)
  ON public.watch_sessions TO authenticated;
GRANT SELECT (session_id, work_id, episode_id)
  ON public.watch_session_episodes TO authenticated;
-- Not membership_id: a former attendee appears by the stored name only.
GRANT SELECT (session_id, room_id, display_name_snapshot)
  ON public.watch_session_attendees TO authenticated;
GRANT SELECT (
  id, kind, member_id, work_id, room_id, cycle_id, membership_id,
  catch_up_target_viewing_id, created_at
) ON public.viewings TO authenticated;
GRANT SELECT (viewing_id, work_id, episode_id, source, recorded_at)
  ON public.viewing_episode_coverage TO authenticated;

-- A person's own rows.
CREATE POLICY own_profile ON public.profiles
  FOR SELECT TO authenticated
  USING (id = (SELECT public.current_actor_id()));
CREATE POLICY own_admissions ON public.memberships
  FOR SELECT TO authenticated
  USING (member_id = (SELECT public.current_actor_id()));
CREATE POLICY own_viewings ON public.viewings
  FOR SELECT TO authenticated
  USING (member_id = (SELECT public.current_actor_id()));
CREATE POLICY own_coverage ON public.viewing_episode_coverage
  FOR SELECT TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.viewings v
    WHERE v.id = viewing_episode_coverage.viewing_id
      AND v.member_id = (SELECT public.current_actor_id())
  ));

-- The rooms the person is in now.
CREATE POLICY active_member ON public.rooms
  FOR SELECT TO authenticated
  USING (id IN (SELECT public.my_active_room_ids()));
CREATE POLICY active_member ON public.playlist_entries
  FOR SELECT TO authenticated
  USING (room_id IN (SELECT public.my_active_room_ids()));
CREATE POLICY active_member ON public.collective_cycles
  FOR SELECT TO authenticated
  USING (room_id IN (SELECT public.my_active_room_ids()));
CREATE POLICY active_member ON public.watch_sessions
  FOR SELECT TO authenticated
  USING (room_id IN (SELECT public.my_active_room_ids()));
CREATE POLICY active_member ON public.watch_session_attendees
  FOR SELECT TO authenticated
  USING (room_id IN (SELECT public.my_active_room_ids()));
CREATE POLICY active_member ON public.watch_session_episodes
  FOR SELECT TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.watch_sessions s
    WHERE s.id = watch_session_episodes.session_id
      AND s.room_id IN (SELECT public.my_active_room_ids())
  ));

-- The catalog, for anyone signed in. No policy on `invitations` and
-- `external_mappings`: nobody reads them directly.
CREATE POLICY signed_in ON public.works
  FOR SELECT TO authenticated
  USING ((SELECT public.current_actor_id()) IS NOT NULL);
CREATE POLICY signed_in ON public.segments
  FOR SELECT TO authenticated
  USING ((SELECT public.current_actor_id()) IS NOT NULL);
CREATE POLICY signed_in ON public.episodes
  FOR SELECT TO authenticated
  USING ((SELECT public.current_actor_id()) IS NOT NULL);
CREATE POLICY signed_in ON public.editorial_relations
  FOR SELECT TO authenticated
  USING ((SELECT public.current_actor_id()) IS NOT NULL);

-- ---------------------------------------------------------------------------
-- 4. Room reads that need more than the caller's own rows
-- ---------------------------------------------------------------------------

-- The room of a cycle the caller may read, or `room_unavailable`, the same
-- answer for an unknown cycle and for one of another room.
CREATE FUNCTION public.require_cycle_room(p_cycle_id uuid)
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_room_id uuid;
BEGIN
  PERFORM public.require_actor_id();

  SELECT cc.room_id INTO v_room_id
  FROM public.collective_cycles cc
  WHERE cc.id = p_cycle_id
    AND cc.room_id IN (SELECT public.my_active_room_ids());

  IF NOT FOUND THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;
  RETURN v_room_id;
END;
$$;

-- The people in the room now, under their current name.
CREATE FUNCTION public.list_room_members(p_room_id uuid)
RETURNS TABLE (
  membership_id uuid,
  member_id uuid,
  display_name text,
  role text,
  started_at timestamptz
)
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

  RETURN QUERY
  SELECT m.id, m.member_id, COALESCE(p.display_name, m.display_name_snapshot), m.role, m.started_at
  FROM public.memberships m
  JOIN public.profiles p ON p.id = m.member_id
  WHERE m.room_id = p_room_id
    AND m.ended_at IS NULL
  ORDER BY m.started_at, m.id;
END;
$$;

-- Progress of the people in the room now, for one cycle. Linked solo catch-ups
-- are merged, and specials left out: they could only come from a solo viewing.
CREATE FUNCTION public.get_cycle_progress(p_cycle_id uuid)
RETURNS TABLE (
  membership_id uuid,
  member_id uuid,
  display_name text,
  covered_episode_ids uuid[],
  outstanding_episode_ids uuid[]
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_room_id uuid := public.require_cycle_room(p_cycle_id);
BEGIN
  RETURN QUERY
  SELECT
    m.id,
    m.member_id,
    COALESCE(p.display_name, m.display_name_snapshot),
    ARRAY(
      SELECT e.id
      FROM public.episodes e
      WHERE e.ordinal IS NOT NULL
        AND e.id IN (
          SELECT c.episode_id
          FROM public.viewings rv
          JOIN public.viewings v ON v.id = rv.id OR v.catch_up_target_viewing_id = rv.id
          JOIN public.viewing_episode_coverage c ON c.viewing_id = v.id
          WHERE rv.membership_id = m.id
            AND rv.cycle_id = p_cycle_id
        )
      ORDER BY e.ordinal
    ),
    public.get_membership_catch_up_episode_ids(p_cycle_id, m.id)
  FROM public.memberships m
  JOIN public.profiles p ON p.id = m.member_id
  WHERE m.room_id = v_room_id
    AND m.ended_at IS NULL
  ORDER BY m.started_at, m.id;
END;
$$;

-- The next ordinal to watch together; NULL once the last one is confirmed.
CREATE FUNCTION public.get_cycle_resume(p_cycle_id uuid)
RETURNS integer
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  PERFORM public.require_cycle_room(p_cycle_id);
  RETURN public.get_cycle_resume_ordinal(p_cycle_id);
END;
$$;

-- ---------------------------------------------------------------------------
-- 5. Writes
-- ---------------------------------------------------------------------------

-- Returns the row as stored, so the client shows what was kept.
CREATE FUNCTION public.set_my_display_name(p_display_name text)
RETURNS TABLE (id uuid, display_name text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
  v_name text := public.clean_name(p_display_name);
BEGIN
  IF v_name IS NULL OR pg_catalog.char_length(v_name) > 80 THEN
    RAISE EXCEPTION 'display_name_invalid' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  RETURN QUERY
  UPDATE public.profiles p
  SET display_name = v_name
  WHERE p.id = v_actor_id
  RETURNING p.id, p.display_name;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'profile_missing' USING ERRCODE = 'no_data_found';
  END IF;
END;
$$;

-- As in #72, except that attendance stores the name at confirmation. People can
-- rename themselves from now on, so the name stored at admission may be old.
CREATE OR REPLACE FUNCTION public.confirm_watch_session(
  p_room_id uuid,
  p_cycle_id uuid,
  p_actor_id uuid,
  p_confirmation_key text,
  p_episode_ids uuid[],
  p_attendee_membership_ids uuid[]
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_work_id uuid;
  v_closed_at timestamptz;
  v_room_archived_at timestamptz;
  v_actor_membership_id uuid;
  v_payload_hash text;
  v_existing_session_id uuid;
  v_existing_hash text;
  v_session_id uuid;
  v_confirmed_at timestamptz;
  v_episode_count integer;
  v_valid_episode_count integer;
  v_attendee_count integer;
  v_locked_attendee_count integer;
  v_attendee record;
  v_viewing_id uuid;
BEGIN
  IF p_confirmation_key IS NULL OR pg_catalog.char_length(pg_catalog.btrim(p_confirmation_key)) = 0 THEN
    RAISE EXCEPTION 'confirmation_key_required' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  SELECT cc.work_id INTO v_work_id
  FROM public.collective_cycles cc
  WHERE cc.id = p_cycle_id
    AND cc.room_id = p_room_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  -- Serialize confirmation with cycle closure / rewatch start.
  PERFORM pg_catalog.pg_advisory_xact_lock(public.cycle_lock_key(p_room_id, v_work_id));

  SELECT r.archived_at INTO v_room_archived_at
  FROM public.rooms r
  WHERE r.id = p_room_id
  FOR SHARE;

  -- Before the key lookup: a replay must not answer someone who is not a member.
  SELECT m.id INTO v_actor_membership_id
  FROM public.memberships m
  WHERE m.room_id = p_room_id
    AND m.member_id = p_actor_id
    AND m.ended_at IS NULL
  FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  v_payload_hash := public.canonical_uuid_array_hash(
    p_cycle_id::text,
    p_episode_ids,
    p_attendee_membership_ids
  );

  SELECT ws.id, ws.request_payload_hash
  INTO v_existing_session_id, v_existing_hash
  FROM public.watch_sessions ws
  WHERE ws.room_id = p_room_id
    AND ws.confirmation_key = p_confirmation_key;

  IF FOUND THEN
    IF v_existing_hash = v_payload_hash THEN
      RETURN v_existing_session_id;
    END IF;
    RAISE EXCEPTION 'confirmation_key_conflict: key % already used with different payload',
      p_confirmation_key
      USING ERRCODE = 'unique_violation';
  END IF;

  IF v_room_archived_at IS NOT NULL THEN
    RAISE EXCEPTION 'room_archived: room % is archived', p_room_id
      USING ERRCODE = 'check_violation';
  END IF;

  SELECT cc.closed_at INTO v_closed_at
  FROM public.collective_cycles cc
  WHERE cc.id = p_cycle_id
  FOR SHARE;

  IF v_closed_at IS NOT NULL THEN
    RAISE EXCEPTION 'cycle_closed: cycle % is closed', p_cycle_id
      USING ERRCODE = 'check_violation';
  END IF;

  SELECT pg_catalog.count(DISTINCT ep_id)::integer INTO v_episode_count
  FROM unnest(COALESCE(p_episode_ids, ARRAY[]::uuid[])) AS t(ep_id)
  WHERE ep_id IS NOT NULL;

  IF v_episode_count = 0 THEN
    RAISE EXCEPTION 'episodes_required: watch session must include at least one episode'
      USING ERRCODE = 'check_violation';
  END IF;

  SELECT pg_catalog.count(*)::integer INTO v_valid_episode_count
  FROM public.episodes e
  WHERE e.id = ANY(p_episode_ids)
    AND e.work_id = v_work_id
    AND e.kind <> 'special';

  IF v_valid_episode_count <> v_episode_count THEN
    RAISE EXCEPTION 'invalid_session_episodes: episodes must be non-special and belong to work %',
      v_work_id
      USING ERRCODE = 'check_violation';
  END IF;

  SELECT pg_catalog.count(DISTINCT att_id)::integer INTO v_attendee_count
  FROM unnest(COALESCE(p_attendee_membership_ids, ARRAY[]::uuid[])) AS t(att_id)
  WHERE att_id IS NOT NULL;

  IF v_attendee_count = 0 THEN
    RAISE EXCEPTION 'attendees_required: watch session must include at least one attendee'
      USING ERRCODE = 'check_violation';
  END IF;

  -- Lock all attendee admissions in deterministic ID order through commit
  -- so concurrent removal cannot race confirmation.
  SELECT pg_catalog.count(*)::integer INTO v_locked_attendee_count
  FROM (
    SELECT m.id
    FROM public.memberships m
    WHERE m.id = ANY(p_attendee_membership_ids)
      AND m.room_id = p_room_id
      AND m.ended_at IS NULL
    ORDER BY m.id
    FOR SHARE
  ) locked;

  IF v_locked_attendee_count <> v_attendee_count THEN
    RAISE EXCEPTION 'invalid_attendee_admission: every attendee must have an open admission in room %',
      p_room_id
      USING ERRCODE = 'check_violation';
  END IF;

  -- Server-assigned confirmation timestamp at commit time.
  v_confirmed_at := clock_timestamp();

  INSERT INTO public.watch_sessions (
    cycle_id,
    room_id,
    work_id,
    confirmed_by_membership_id,
    confirmed_at,
    confirmation_key,
    request_payload_hash
  )
  VALUES (
    p_cycle_id,
    p_room_id,
    v_work_id,
    v_actor_membership_id,
    v_confirmed_at,
    p_confirmation_key,
    v_payload_hash
  )
  RETURNING id INTO v_session_id;

  INSERT INTO public.watch_session_episodes (session_id, work_id, episode_id)
  SELECT DISTINCT v_session_id, v_work_id, ep_id
  FROM unnest(p_episode_ids) AS t(ep_id)
  WHERE ep_id IS NOT NULL;

  FOR v_attendee IN
    SELECT DISTINCT m.id, m.member_id,
      COALESCE(p.display_name, m.display_name_snapshot) AS current_name
    FROM public.memberships m
    JOIN public.profiles p ON p.id = m.member_id
    WHERE m.id = ANY(p_attendee_membership_ids)
      AND m.room_id = p_room_id
      AND m.ended_at IS NULL
    ORDER BY m.id
  LOOP
    INSERT INTO public.watch_session_attendees (
      session_id, room_id, membership_id, display_name_snapshot
    )
    VALUES (
      v_session_id, p_room_id, v_attendee.id, v_attendee.current_name
    );

    INSERT INTO public.viewings (kind, member_id, work_id, room_id, cycle_id, membership_id)
    VALUES ('room', v_attendee.member_id, v_work_id, p_room_id, p_cycle_id, v_attendee.id)
    ON CONFLICT (membership_id, cycle_id) WHERE kind = 'room'
    DO NOTHING;

    SELECT v.id INTO v_viewing_id
    FROM public.viewings v
    WHERE v.kind = 'room'
      AND v.membership_id = v_attendee.id
      AND v.cycle_id = p_cycle_id;

    INSERT INTO public.viewing_episode_coverage (
      viewing_id, work_id, episode_id, source, source_session_id, recorded_at
    )
    SELECT DISTINCT v_viewing_id, v_work_id, ep_id, 'session', v_session_id, v_confirmed_at
    FROM unnest(p_episode_ids) AS t(ep_id)
    WHERE ep_id IS NOT NULL
    ON CONFLICT (viewing_id, episode_id) DO NOTHING;
  END LOOP;

  RETURN v_session_id;
END;
$$;

-- The operations of #72 with the caller from Auth. The versions that take a
-- caller ID are never granted.
CREATE FUNCTION public.start_next_cycle(p_room_id uuid, p_work_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  RETURN public.start_next_cycle(p_room_id, p_work_id, public.require_actor_id());
EXCEPTION
  -- The room exists by then: only the work can be unknown or missing.
  WHEN foreign_key_violation OR not_null_violation THEN
    RAISE EXCEPTION 'work_unavailable' USING ERRCODE = 'invalid_parameter_value';
END;
$$;

CREATE FUNCTION public.confirm_watch_session(
  p_room_id uuid,
  p_cycle_id uuid,
  p_confirmation_key text,
  p_episode_ids uuid[],
  p_attendee_membership_ids uuid[]
)
RETURNS uuid
LANGUAGE sql
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT public.confirm_watch_session(
    p_room_id, p_cycle_id, public.require_actor_id(), p_confirmation_key,
    p_episode_ids, p_attendee_membership_ids
  );
$$;

CREATE FUNCTION public.record_solo_viewing(
  p_work_id uuid,
  p_episode_ids uuid[],
  p_request_key text,
  p_catch_up_cycle_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
BEGIN
  IF COALESCE(pg_catalog.cardinality(pg_catalog.array_remove(p_episode_ids, NULL)), 0) = 0 THEN
    RAISE EXCEPTION 'episodes_required' USING ERRCODE = 'check_violation';
  END IF;

  RETURN public.record_solo_viewing(
    v_actor_id, p_work_id, p_episode_ids, p_request_key, p_catch_up_cycle_id
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- 6. The only functions a client can call
-- ---------------------------------------------------------------------------

GRANT EXECUTE ON FUNCTION
  public.current_actor_id(),
  public.my_active_room_ids(),
  public.list_room_members(uuid),
  public.get_cycle_progress(uuid),
  public.get_cycle_resume(uuid),
  public.set_my_display_name(text),
  public.start_next_cycle(uuid, uuid),
  public.confirm_watch_session(uuid, uuid, text, uuid[], uuid[]),
  public.record_solo_viewing(uuid, uuid[], text, uuid)
TO authenticated;
