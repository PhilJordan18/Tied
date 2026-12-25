-- #49: watching alone. One solo viewing per person and title, whatever the evenings.
--
-- A viewing is one pass through a title (docs/catalog/model.md), so it can receive
-- several recordings: the key that protects from duplicates leaves the viewing for a
-- table of its own. A catch-up attached to a room keeps one viewing per recording.
-- To undo by hand: drop the function; give viewings its two columns, their checks, the
-- original viewings_room_fields_chk and the unique index back, with one recording per
-- viewing copied into them (the other keys are lost); drop solo_recordings; then run
-- again the two record_solo_viewing of 20261222060000 and 20261222070000, and the grant.

DROP FUNCTION public.record_solo_viewing(uuid, uuid[], text, uuid);
DROP FUNCTION public.record_solo_viewing(uuid, uuid, uuid[], text, uuid);

CREATE TABLE public.solo_recordings (
  member_id uuid NOT NULL,
  request_key text NOT NULL CHECK (pg_catalog.char_length(pg_catalog.btrim(request_key)) > 0),
  request_payload_hash text NOT NULL CHECK (request_payload_hash ~ '^[0-9a-f]{64}$'),
  viewing_id uuid NOT NULL,
  work_id uuid NOT NULL,
  viewing_kind text NOT NULL GENERATED ALWAYS AS ('solo') STORED,
  added_episode_ids uuid[] NOT NULL,
  PRIMARY KEY (member_id, request_key),
  -- The recording belongs to the owner of the viewing, and goes with it (#67).
  CONSTRAINT solo_recordings_viewing_fk
    FOREIGN KEY (viewing_id, member_id, work_id, viewing_kind)
    REFERENCES public.viewings (id, member_id, work_id, kind)
    ON DELETE CASCADE
);
ALTER TABLE public.solo_recordings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.solo_recordings FROM PUBLIC, anon, authenticated;

-- One block, so that no key can be recorded between the copy and the removal.
DO $$
DECLARE
  v_left integer;
BEGIN
  LOCK TABLE public.viewings IN ACCESS EXCLUSIVE MODE;

  INSERT INTO public.solo_recordings
    (member_id, request_key, request_payload_hash, viewing_id, work_id, added_episode_ids)
  SELECT v.member_id, v.request_key, v.request_payload_hash, v.id, v.work_id,
    ARRAY(
      SELECT c.episode_id
      FROM public.viewing_episode_coverage c
      JOIN public.episodes e ON e.id = c.episode_id
      WHERE c.viewing_id = v.id
      ORDER BY e.ordinal NULLS LAST, e.id
    )
  FROM public.viewings v
  WHERE v.request_key IS NOT NULL;

  SELECT pg_catalog.count(*) INTO v_left
  FROM public.viewings v
  WHERE v.request_key IS NOT NULL
    AND NOT EXISTS (
      SELECT 1 FROM public.solo_recordings r
      WHERE r.viewing_id = v.id AND r.request_key = v.request_key
        AND r.request_payload_hash = v.request_payload_hash
    );
  IF v_left > 0 THEN
    RAISE EXCEPTION 'stop: % keys were not copied', v_left;
  END IF;

  -- Dropping request_key would drop this check without a word: it names the column.
  ALTER TABLE public.viewings
    DROP CONSTRAINT viewings_room_fields_chk,
    DROP COLUMN request_key,
    DROP COLUMN request_payload_hash,
    ADD CONSTRAINT viewings_room_fields_chk CHECK (
      (
        kind = 'room'
        AND room_id IS NOT NULL
        AND cycle_id IS NOT NULL
        AND membership_id IS NOT NULL
        AND catch_up_target_viewing_id IS NULL
      )
      OR (
        kind = 'solo'
        AND room_id IS NULL
        AND cycle_id IS NULL
        AND membership_id IS NULL
      )
    );
END;
$$;

-- Without a cycle, the episodes join the caller's latest solo viewing of this title, or
-- open it. With one, the recording is a catch-up: a viewing of its own, linked to the
-- caller's room viewing for that cycle and their open admission, created here when absent
-- because someone who never attended can catch up too.
-- added_episode_ids: what this recording added to its viewing, the same when sent again.
-- Lock order: key, then person/title, or room/work, room and membership for a catch-up.
CREATE FUNCTION public.record_solo_viewing(
  p_work_id uuid,
  p_episode_ids uuid[],
  p_request_key text,
  p_catch_up_cycle_id uuid DEFAULT NULL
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

  -- Unchanged since 20261222060000: a key recorded before still answers.
  v_hash := public.canonical_uuid_array_hash(
    p_work_id::text || ':' || COALESCE(p_catch_up_cycle_id::text, ''),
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

    IF p_catch_up_cycle_id IS NULL THEN
      -- Two first evenings at once open one viewing.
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

GRANT EXECUTE ON FUNCTION public.record_solo_viewing(uuid, uuid[], text, uuid) TO authenticated;
