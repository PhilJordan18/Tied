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

-- The operations of #72 with the caller from Auth. The versions that take a
-- caller ID are never granted.
CREATE FUNCTION public.start_next_cycle(p_room_id uuid, p_work_id uuid)
RETURNS uuid
LANGUAGE sql
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT public.start_next_cycle(p_room_id, p_work_id, public.require_actor_id());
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
