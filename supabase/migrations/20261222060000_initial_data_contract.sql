-- #72: Initial data contract schema, integrity constraints, RLS lockdown,
-- profile provisioning/backfill, and controlled transactional operations.
--
-- Scope:
-- - Closed by default: RLS enabled on every table in `public`; all table and
--   function privileges revoked from PUBLIC, anon and authenticated, including
--   default privileges for the migration owner.
-- - Detailed per-role policies and client grants belong to #73.
-- - Regional availability tables belong to #35.
-- - Ratings tables belong to #53/#55.
-- - Anonymisation/erasure workflow belongs to #67.

-- ---------------------------------------------------------------------------
-- 1. Default privilege lockdown for objects created by this migration owner
-- ---------------------------------------------------------------------------

ALTER DEFAULT PRIVILEGES IN SCHEMA public
  REVOKE ALL ON TABLES FROM PUBLIC, anon, authenticated;

ALTER DEFAULT PRIVILEGES IN SCHEMA public
  REVOKE ALL ON SEQUENCES FROM PUBLIC, anon, authenticated;

ALTER DEFAULT PRIVILEGES IN SCHEMA public
  REVOKE EXECUTE ON FUNCTIONS FROM anon, authenticated;

-- PostgreSQL grants EXECUTE to PUBLIC globally: a per-schema revoke cannot take
-- it back, so this one has no IN SCHEMA.
ALTER DEFAULT PRIVILEGES
  REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;

-- ---------------------------------------------------------------------------
-- 2. Shared helpers
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  NEW.updated_at := clock_timestamp();
  RETURN NEW;
END;
$$;

-- A name as it is stored: blanks and line breaks collapsed to one space, no blank
-- or invisible character at either end, NULL when nothing visible is left.
-- Joiners inside a name are kept: emoji and some scripts need them.
CREATE OR REPLACE FUNCTION public.clean_name(p_name text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT NULLIF(
    pg_catalog.regexp_replace(
      pg_catalog.regexp_replace(p_name, '[\s\u0001-\u001F\u007F-\u00A0\u2028\u2029]+', ' ', 'g'),
      '^[ \u00AD\u034F\u061C\u115F\u1160\u1680\u180E\u2000-\u200F\u202A-\u202F\u205F-\u206F\u2800\u3000\u3164\uFEFF\uFFA0]+'
      '|[ \u00AD\u034F\u061C\u115F\u1160\u1680\u180E\u2000-\u200F\u202A-\u202F\u205F-\u206F\u2800\u3000\u3164\uFEFF\uFFA0]+$',
      '', 'g'
    ),
    ''
  );
$$;

CREATE OR REPLACE FUNCTION public.canonical_uuid_array_hash(
  p_prefix text,
  p_first uuid[],
  p_second uuid[] DEFAULT ARRAY[]::uuid[]
)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  WITH first_sorted AS (
    SELECT DISTINCT id::text AS val
    FROM unnest(COALESCE(p_first, ARRAY[]::uuid[])) AS t(id)
    WHERE id IS NOT NULL
    ORDER BY val
  ),
  second_sorted AS (
    SELECT DISTINCT id::text AS val
    FROM unnest(COALESCE(p_second, ARRAY[]::uuid[])) AS t(id)
    WHERE id IS NOT NULL
    ORDER BY val
  )
  SELECT pg_catalog.encode(
    pg_catalog.sha256(
      pg_catalog.convert_to(
        COALESCE(p_prefix, '') || '|' ||
        COALESCE((SELECT pg_catalog.string_agg(val, ',') FROM first_sorted), '') || '|' ||
        COALESCE((SELECT pg_catalog.string_agg(val, ',') FROM second_sorted), ''),
        'UTF8'
      )
    ),
    'hex'
  );
$$;

CREATE OR REPLACE FUNCTION public.cycle_lock_key(p_room_id uuid, p_work_id uuid)
RETURNS bigint
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT pg_catalog.hashtextextended(p_room_id::text || ':' || p_work_id::text, 0);
$$;

-- ---------------------------------------------------------------------------
-- 3. Profiles
-- ---------------------------------------------------------------------------

CREATE TABLE public.profiles (
  id uuid PRIMARY KEY REFERENCES auth.users (id) ON DELETE RESTRICT,
  display_name text CHECK (
    display_name IS NOT DISTINCT FROM public.clean_name(display_name)
    AND pg_catalog.char_length(display_name) <= 80
  ),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE TRIGGER profiles_set_updated_at
  BEFORE UPDATE ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.set_updated_at();

CREATE OR REPLACE FUNCTION public.extract_safe_display_name(p_meta jsonb)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
BEGIN
  IF p_meta IS NULL OR pg_catalog.jsonb_typeof(p_meta) <> 'object' THEN
    RETURN NULL;
  END IF;

  IF NOT (p_meta ? 'display_name') THEN
    RETURN NULL;
  END IF;

  IF pg_catalog.jsonb_typeof(p_meta -> 'display_name') <> 'string' THEN
    RETURN NULL;
  END IF;

  -- Cleaned again after the cut, which can leave a blank at the end.
  RETURN public.clean_name(
    pg_catalog.left(public.clean_name(p_meta ->> 'display_name'), 80)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.provision_profile_for_user(
  p_user_id uuid,
  p_raw_user_meta_data jsonb
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_display_name text;
BEGIN
  -- Never derive display_name from email; missing or odd metadata stays NULL.
  v_display_name := public.extract_safe_display_name(p_raw_user_meta_data);

  INSERT INTO public.profiles (id, display_name)
  VALUES (p_user_id, v_display_name)
  ON CONFLICT (id) DO NOTHING;
END;
$$;

CREATE OR REPLACE FUNCTION public.handle_new_auth_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  PERFORM public.provision_profile_for_user(NEW.id, NEW.raw_user_meta_data);
  RETURN NEW;
END;
$$;

CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_new_auth_user();

CREATE OR REPLACE FUNCTION public.backfill_profiles()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_inserted integer := 0;
BEGIN
  WITH inserted_profiles AS (
    INSERT INTO public.profiles (id, display_name)
    SELECT u.id, public.extract_safe_display_name(u.raw_user_meta_data)
    FROM auth.users u
    ON CONFLICT (id) DO NOTHING
    RETURNING id
  )
  SELECT pg_catalog.count(*)::integer INTO v_inserted FROM inserted_profiles;

  RETURN v_inserted;
END;
$$;

-- Idempotent backfill for any Auth accounts that already existed.
SELECT public.backfill_profiles();

-- ---------------------------------------------------------------------------
-- 4. Catalog entities (Tied-owned IDs independent of providers)
-- ---------------------------------------------------------------------------

CREATE TABLE public.works (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  kind text NOT NULL CHECK (kind IN ('series', 'film')),
  title text NOT NULL CHECK (pg_catalog.char_length(pg_catalog.btrim(title)) > 0),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (id, kind)
);

CREATE TRIGGER works_set_updated_at
  BEFORE UPDATE ON public.works
  FOR EACH ROW
  EXECUTE FUNCTION public.set_updated_at();

CREATE TABLE public.segments (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  work_id uuid NOT NULL REFERENCES public.works (id) ON DELETE RESTRICT,
  season_number integer NOT NULL CHECK (season_number >= 0),
  part_number integer CHECK (part_number IS NULL OR part_number >= 1),
  is_specials boolean GENERATED ALWAYS AS (season_number = 0) STORED,
  title text,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (id, work_id),
  CONSTRAINT segments_work_season_part_uidx
    UNIQUE NULLS NOT DISTINCT (work_id, season_number, part_number)
);

CREATE OR REPLACE FUNCTION public.check_segment_partition_consistency()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_has_null_part boolean;
  v_has_numbered_part boolean;
BEGIN
  SELECT
    pg_catalog.bool_or(part_number IS NULL),
    pg_catalog.bool_or(part_number IS NOT NULL)
  INTO v_has_null_part, v_has_numbered_part
  FROM public.segments
  WHERE work_id = NEW.work_id
    AND season_number = NEW.season_number;

  IF COALESCE(v_has_null_part, false) AND COALESCE(v_has_numbered_part, false) THEN
    RAISE EXCEPTION 'segment_partition_conflict: season % of work % cannot mix unpartitioned and parted segments',
      NEW.season_number, NEW.work_id
      USING ERRCODE = 'check_violation';
  END IF;

  RETURN NEW;
END;
$$;

CREATE CONSTRAINT TRIGGER segments_partition_consistency_trg
  AFTER INSERT OR UPDATE ON public.segments
  DEFERRABLE INITIALLY IMMEDIATE
  FOR EACH ROW
  EXECUTE FUNCTION public.check_segment_partition_consistency();

CREATE TABLE public.episodes (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  work_id uuid NOT NULL REFERENCES public.works (id) ON DELETE RESTRICT,
  segment_id uuid,
  kind text NOT NULL CHECK (kind IN ('regular', 'special', 'film')),
  season_number integer CHECK (season_number IS NULL OR season_number >= 0),
  episode_number integer CHECK (episode_number IS NULL OR episode_number >= 1),
  ordinal integer CHECK (ordinal IS NULL OR ordinal >= 1),
  title text,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (id, work_id),
  CONSTRAINT episodes_segment_same_work_fk
    FOREIGN KEY (segment_id, work_id)
    REFERENCES public.segments (id, work_id)
    ON DELETE RESTRICT,
  CONSTRAINT episodes_ordinal_matches_kind_chk CHECK (
    (kind = 'special' AND ordinal IS NULL)
    OR (kind IN ('regular', 'film') AND ordinal IS NOT NULL)
  ),
  CONSTRAINT episodes_film_ordinal_one_chk CHECK (
    kind <> 'film' OR ordinal = 1
  ),
  CONSTRAINT episodes_regular_has_number_chk CHECK (
    kind <> 'regular' OR (season_number IS NOT NULL AND episode_number IS NOT NULL)
  ),
  CONSTRAINT episodes_work_ordinal_uidx UNIQUE (work_id, ordinal)
);

CREATE UNIQUE INDEX episodes_work_season_number_uidx
  ON public.episodes (work_id, season_number, episode_number)
  WHERE kind = 'regular';

CREATE OR REPLACE FUNCTION public.check_episode_work_rules()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_work_kind text;
  v_seg_season integer;
BEGIN
  SELECT kind INTO v_work_kind
  FROM public.works
  WHERE id = NEW.work_id;

  IF v_work_kind = 'series' AND NEW.kind = 'film' THEN
    RAISE EXCEPTION 'series_cannot_have_film_episode: work % is a series', NEW.work_id
      USING ERRCODE = 'check_violation';
  END IF;

  IF v_work_kind = 'film' AND NEW.kind = 'regular' THEN
    RAISE EXCEPTION 'film_cannot_have_regular_episode: work % is a film', NEW.work_id
      USING ERRCODE = 'check_violation';
  END IF;

  IF NEW.segment_id IS NOT NULL AND NEW.kind = 'regular' THEN
    SELECT season_number INTO v_seg_season
    FROM public.segments
    WHERE id = NEW.segment_id;

    IF v_seg_season IS DISTINCT FROM NEW.season_number THEN
      RAISE EXCEPTION 'episode_segment_season_mismatch: episode season % != segment season %',
        NEW.season_number, v_seg_season
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER episodes_work_rules_trg
  BEFORE INSERT OR UPDATE ON public.episodes
  FOR EACH ROW
  EXECUTE FUNCTION public.check_episode_work_rules();

-- A film has exactly one film unit and no regular episode; a series has no film
-- unit. Checked at commit, whichever of the two tables changed.
CREATE OR REPLACE FUNCTION public.check_work_units()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_work_ids uuid[];
  v_work_id uuid;
  v_work_kind text;
  v_film_count integer;
  v_regular_count integer;
BEGIN
  IF TG_TABLE_NAME = 'works' THEN
    v_work_ids := ARRAY[NEW.id];
  ELSIF TG_OP = 'INSERT' THEN
    v_work_ids := ARRAY[NEW.work_id];
  ELSIF TG_OP = 'DELETE' THEN
    v_work_ids := ARRAY[OLD.work_id];
  ELSE
    v_work_ids := ARRAY[OLD.work_id, NEW.work_id];
  END IF;

  FOREACH v_work_id IN ARRAY v_work_ids LOOP
    SELECT kind INTO v_work_kind
    FROM public.works
    WHERE id = v_work_id;

    SELECT
      pg_catalog.count(*) FILTER (WHERE kind = 'film'),
      pg_catalog.count(*) FILTER (WHERE kind = 'regular')
    INTO v_film_count, v_regular_count
    FROM public.episodes
    WHERE work_id = v_work_id;

    IF v_work_kind = 'film' AND (v_film_count <> 1 OR v_regular_count <> 0) THEN
      RAISE EXCEPTION 'film_must_have_exactly_one_unit: work % has % film unit(s) and % regular episode(s)',
        v_work_id, v_film_count, v_regular_count
        USING ERRCODE = 'check_violation';
    END IF;

    IF v_work_kind = 'series' AND v_film_count <> 0 THEN
      RAISE EXCEPTION 'series_cannot_have_film_unit: work % has % film unit(s)',
        v_work_id, v_film_count
        USING ERRCODE = 'check_violation';
    END IF;
  END LOOP;

  RETURN NULL;
END;
$$;

CREATE CONSTRAINT TRIGGER works_units_trg
  AFTER INSERT OR UPDATE ON public.works
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW
  EXECUTE FUNCTION public.check_work_units();

CREATE CONSTRAINT TRIGGER episodes_units_trg
  AFTER INSERT OR UPDATE OR DELETE ON public.episodes
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW
  EXECUTE FUNCTION public.check_work_units();

CREATE TABLE public.external_mappings (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  entity_type text NOT NULL CHECK (entity_type IN ('work', 'segment', 'episode')),
  work_id uuid REFERENCES public.works (id) ON DELETE RESTRICT,
  segment_id uuid REFERENCES public.segments (id) ON DELETE RESTRICT,
  episode_id uuid REFERENCES public.episodes (id) ON DELETE RESTRICT,
  provider text NOT NULL CHECK (provider IN ('tmdb', 'wikidata', 'mal')),
  external_kind text NOT NULL CHECK (external_kind IN ('tv', 'movie', 'season', 'episode', 'item')),
  external_id text NOT NULL CHECK (pg_catalog.char_length(pg_catalog.btrim(external_id)) > 0),
  source text NOT NULL CHECK (pg_catalog.char_length(pg_catalog.btrim(source)) > 0),
  fetched_at timestamptz NOT NULL,
  refresh_due_at timestamptz,
  CONSTRAINT external_mappings_entity_target_chk CHECK (
    (entity_type = 'work' AND work_id IS NOT NULL AND segment_id IS NULL AND episode_id IS NULL)
    OR (entity_type = 'segment' AND work_id IS NULL AND segment_id IS NOT NULL AND episode_id IS NULL)
    OR (entity_type = 'episode' AND work_id IS NULL AND segment_id IS NULL AND episode_id IS NOT NULL)
  ),
  CONSTRAINT external_mappings_tmdb_refresh_chk CHECK (
    provider <> 'tmdb'
    OR (refresh_due_at IS NOT NULL AND refresh_due_at <= fetched_at + interval '6 months')
  ),
  CONSTRAINT external_mappings_provider_external_uidx
    UNIQUE (provider, external_kind, external_id)
);

CREATE UNIQUE INDEX external_mappings_work_provider_uidx
  ON public.external_mappings (work_id, provider, external_kind)
  WHERE work_id IS NOT NULL;

CREATE UNIQUE INDEX external_mappings_segment_provider_uidx
  ON public.external_mappings (segment_id, provider, external_kind)
  WHERE segment_id IS NOT NULL;

CREATE UNIQUE INDEX external_mappings_episode_provider_uidx
  ON public.external_mappings (episode_id, provider, external_kind)
  WHERE episode_id IS NOT NULL;

CREATE TABLE public.editorial_relations (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  from_work_id uuid NOT NULL REFERENCES public.works (id) ON DELETE RESTRICT,
  to_work_id uuid NOT NULL REFERENCES public.works (id) ON DELETE RESTRICT,
  relation_type text NOT NULL CHECK (
    relation_type IN ('sequel', 'side_story', 'recap_film', 'alternative_version', 'spin_off')
  ),
  verified_at timestamptz NOT NULL,
  evidence text,
  CONSTRAINT editorial_relations_distinct_works_chk CHECK (from_work_id <> to_work_id),
  CONSTRAINT editorial_relations_directed_uidx UNIQUE (from_work_id, to_work_id, relation_type)
);

CREATE OR REPLACE FUNCTION public.check_editorial_sequel_acyclic()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_has_cycle boolean;
BEGIN
  IF NEW.relation_type <> 'sequel' THEN
    RETURN NEW;
  END IF;

  -- Serialize sequel graph updates to prevent concurrent cycle creation.
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('tied:editorial_sequel_graph', 0));

  WITH RECURSIVE reachable(work_id) AS (
    SELECT NEW.to_work_id
    UNION
    SELECT er.to_work_id
    FROM public.editorial_relations er
    JOIN reachable r ON er.from_work_id = r.work_id
    WHERE er.relation_type = 'sequel'
  )
  SELECT EXISTS (
    SELECT 1 FROM reachable WHERE work_id = NEW.from_work_id
  ) INTO v_has_cycle;

  IF v_has_cycle THEN
    RAISE EXCEPTION 'sequel_cycle_detected: adding sequel % -> % creates a cycle',
      NEW.from_work_id, NEW.to_work_id
      USING ERRCODE = 'check_violation';
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER editorial_relations_sequel_acyclic_trg
  BEFORE INSERT OR UPDATE ON public.editorial_relations
  FOR EACH ROW
  EXECUTE FUNCTION public.check_editorial_sequel_acyclic();

-- ---------------------------------------------------------------------------
-- 5. Rooms, memberships, invitations, playlist entries
-- ---------------------------------------------------------------------------

CREATE TABLE public.rooms (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  name text NOT NULL CHECK (
    name IS NOT DISTINCT FROM public.clean_name(name)
    AND pg_catalog.char_length(name) <= 120
  ),
  creator_id uuid NOT NULL REFERENCES public.profiles (id) ON DELETE RESTRICT,
  archived_at timestamptz,
  create_request_key text CHECK (
    create_request_key IS NULL OR pg_catalog.char_length(pg_catalog.btrim(create_request_key)) > 0
  ),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (creator_id, create_request_key)
);

CREATE TRIGGER rooms_set_updated_at
  BEFORE UPDATE ON public.rooms
  FOR EACH ROW
  EXECUTE FUNCTION public.set_updated_at();

-- A room's link. Several people can use it until it expires or is revoked, so it
-- records no acceptance: its state is derived from the dates, and a membership
-- records the link it came from.
CREATE TABLE public.invitations (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.rooms (id) ON DELETE RESTRICT,
  issuer_id uuid NOT NULL REFERENCES public.profiles (id) ON DELETE RESTRICT,
  token_hash text NOT NULL UNIQUE CHECK (token_hash ~ '^[0-9a-f]{64}$'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz,
  UNIQUE (id, room_id),
  CONSTRAINT invitations_expires_after_created_chk CHECK (expires_at > created_at)
);

-- An expired link still counts here: the operation that replaces it revokes it.
CREATE UNIQUE INDEX invitations_one_unrevoked_per_room_uidx
  ON public.invitations (room_id)
  WHERE revoked_at IS NULL;

CREATE TABLE public.memberships (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.rooms (id) ON DELETE RESTRICT,
  member_id uuid NOT NULL REFERENCES public.profiles (id) ON DELETE RESTRICT,
  role text NOT NULL DEFAULT 'member' CHECK (role IN ('creator', 'member')),
  -- The link this admission came from; NULL for the person who created the room.
  invitation_id uuid,
  display_name_snapshot text NOT NULL CHECK (
    display_name_snapshot IS NOT DISTINCT FROM public.clean_name(display_name_snapshot)
    AND pg_catalog.char_length(display_name_snapshot) <= 80
  ),
  started_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  ended_at timestamptz,
  end_reason text CHECK (end_reason IS NULL OR end_reason IN ('left', 'removed', 'succession')),
  UNIQUE (id, room_id),
  UNIQUE (id, room_id, member_id),
  CONSTRAINT memberships_invitation_same_room_fk
    FOREIGN KEY (invitation_id, room_id)
    REFERENCES public.invitations (id, room_id)
    ON DELETE RESTRICT,
  CONSTRAINT memberships_end_after_start_chk CHECK (ended_at IS NULL OR ended_at > started_at),
  CONSTRAINT memberships_end_reason_matches_chk CHECK ((ended_at IS NULL) = (end_reason IS NULL))
);

CREATE UNIQUE INDEX memberships_one_open_per_room_member_uidx
  ON public.memberships (room_id, member_id)
  WHERE ended_at IS NULL;

CREATE UNIQUE INDEX memberships_one_open_creator_per_room_uidx
  ON public.memberships (room_id)
  WHERE role = 'creator' AND ended_at IS NULL;

CREATE TABLE public.playlist_entries (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.rooms (id) ON DELETE RESTRICT,
  work_id uuid NOT NULL REFERENCES public.works (id) ON DELETE RESTRICT,
  proposer_id uuid NOT NULL REFERENCES public.profiles (id) ON DELETE RESTRICT,
  proposer_display_name_snapshot text NOT NULL CHECK (
    proposer_display_name_snapshot IS NOT DISTINCT FROM public.clean_name(proposer_display_name_snapshot)
    AND pg_catalog.char_length(proposer_display_name_snapshot) <= 80
  ),
  position integer NOT NULL CHECK (position >= 1),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT playlist_entries_room_position_uidx
    UNIQUE (room_id, position) DEFERRABLE INITIALLY DEFERRED
);

-- ---------------------------------------------------------------------------
-- 6. Collective cycles, watch sessions, attendance
-- ---------------------------------------------------------------------------

CREATE TABLE public.collective_cycles (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.rooms (id) ON DELETE RESTRICT,
  work_id uuid NOT NULL REFERENCES public.works (id) ON DELETE RESTRICT,
  cycle_number integer NOT NULL CHECK (cycle_number >= 1),
  started_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  closed_at timestamptz,
  UNIQUE (id, room_id, work_id),
  UNIQUE (room_id, work_id, cycle_number),
  CONSTRAINT collective_cycles_closed_after_start_chk CHECK (closed_at IS NULL OR closed_at >= started_at)
);

CREATE UNIQUE INDEX collective_cycles_one_active_uidx
  ON public.collective_cycles (room_id, work_id)
  WHERE closed_at IS NULL;

CREATE TABLE public.watch_sessions (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  cycle_id uuid NOT NULL,
  room_id uuid NOT NULL,
  work_id uuid NOT NULL,
  confirmed_by_membership_id uuid NOT NULL,
  confirmed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  confirmation_key text NOT NULL CHECK (pg_catalog.char_length(pg_catalog.btrim(confirmation_key)) > 0),
  request_payload_hash text NOT NULL CHECK (request_payload_hash ~ '^[0-9a-f]{64}$'),
  CONSTRAINT watch_sessions_cycle_fk
    FOREIGN KEY (cycle_id, room_id, work_id)
    REFERENCES public.collective_cycles (id, room_id, work_id)
    ON DELETE RESTRICT,
  CONSTRAINT watch_sessions_confirmer_fk
    FOREIGN KEY (confirmed_by_membership_id, room_id)
    REFERENCES public.memberships (id, room_id)
    ON DELETE RESTRICT,
  UNIQUE (id, work_id),
  UNIQUE (id, room_id),
  CONSTRAINT watch_sessions_room_confirmation_key_uidx UNIQUE (room_id, confirmation_key)
);

CREATE TABLE public.watch_session_episodes (
  session_id uuid NOT NULL,
  work_id uuid NOT NULL,
  episode_id uuid NOT NULL,
  PRIMARY KEY (session_id, episode_id),
  CONSTRAINT watch_session_episodes_session_fk
    FOREIGN KEY (session_id, work_id)
    REFERENCES public.watch_sessions (id, work_id)
    ON DELETE RESTRICT,
  CONSTRAINT watch_session_episodes_episode_fk
    FOREIGN KEY (episode_id, work_id)
    REFERENCES public.episodes (id, work_id)
    ON DELETE RESTRICT
);

CREATE OR REPLACE FUNCTION public.check_watch_session_episode_not_special()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_kind text;
BEGIN
  SELECT kind INTO v_kind
  FROM public.episodes
  WHERE id = NEW.episode_id;

  IF v_kind = 'special' THEN
    RAISE EXCEPTION 'special_episode_not_allowed_in_session: episode % is a special', NEW.episode_id
      USING ERRCODE = 'check_violation';
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER watch_session_episodes_not_special_trg
  BEFORE INSERT OR UPDATE ON public.watch_session_episodes
  FOR EACH ROW
  EXECUTE FUNCTION public.check_watch_session_episode_not_special();

CREATE TABLE public.watch_session_attendees (
  session_id uuid NOT NULL,
  room_id uuid NOT NULL,
  membership_id uuid NOT NULL,
  display_name_snapshot text NOT NULL CHECK (
    display_name_snapshot IS NOT DISTINCT FROM public.clean_name(display_name_snapshot)
    AND pg_catalog.char_length(display_name_snapshot) <= 80
  ),
  PRIMARY KEY (session_id, membership_id),
  CONSTRAINT watch_session_attendees_session_fk
    FOREIGN KEY (session_id, room_id)
    REFERENCES public.watch_sessions (id, room_id)
    ON DELETE RESTRICT,
  CONSTRAINT watch_session_attendees_membership_fk
    FOREIGN KEY (membership_id, room_id)
    REFERENCES public.memberships (id, room_id)
    ON DELETE RESTRICT
);

-- ---------------------------------------------------------------------------
-- 7. Viewings and episode coverage (S1-S7, cycle isolation, solo catch-up)
-- ---------------------------------------------------------------------------

CREATE TABLE public.viewings (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  kind text NOT NULL CHECK (kind IN ('room', 'solo')),
  member_id uuid NOT NULL REFERENCES public.profiles (id) ON DELETE RESTRICT,
  work_id uuid NOT NULL REFERENCES public.works (id) ON DELETE RESTRICT,
  room_id uuid,
  cycle_id uuid,
  membership_id uuid,
  catch_up_target_viewing_id uuid,
  expected_target_kind text GENERATED ALWAYS AS (
    CASE WHEN catch_up_target_viewing_id IS NOT NULL THEN 'room' END
  ) STORED,
  request_key text CHECK (
    request_key IS NULL OR pg_catalog.char_length(pg_catalog.btrim(request_key)) > 0
  ),
  request_payload_hash text CHECK (
    request_payload_hash IS NULL OR request_payload_hash ~ '^[0-9a-f]{64}$'
  ),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (id, work_id),
  UNIQUE (id, member_id, work_id, kind),
  CONSTRAINT viewings_room_fields_chk CHECK (
    (
      kind = 'room'
      AND room_id IS NOT NULL
      AND cycle_id IS NOT NULL
      AND membership_id IS NOT NULL
      AND catch_up_target_viewing_id IS NULL
      AND request_key IS NULL
    )
    OR (
      kind = 'solo'
      AND room_id IS NULL
      AND cycle_id IS NULL
      AND membership_id IS NULL
    )
  ),
  CONSTRAINT viewings_no_self_link_chk CHECK (
    catch_up_target_viewing_id IS NULL OR catch_up_target_viewing_id <> id
  ),
  CONSTRAINT viewings_cycle_fk
    FOREIGN KEY (cycle_id, room_id, work_id)
    REFERENCES public.collective_cycles (id, room_id, work_id)
    ON DELETE RESTRICT,
  CONSTRAINT viewings_membership_fk
    FOREIGN KEY (membership_id, room_id, member_id)
    REFERENCES public.memberships (id, room_id, member_id)
    ON DELETE RESTRICT,
  CONSTRAINT viewings_catch_up_target_fk
    FOREIGN KEY (catch_up_target_viewing_id, member_id, work_id, expected_target_kind)
    REFERENCES public.viewings (id, member_id, work_id, kind)
    ON DELETE RESTRICT
);

CREATE UNIQUE INDEX viewings_room_membership_cycle_uidx
  ON public.viewings (membership_id, cycle_id)
  WHERE kind = 'room';

CREATE UNIQUE INDEX viewings_solo_actor_request_key_uidx
  ON public.viewings (member_id, request_key)
  WHERE kind = 'solo' AND request_key IS NOT NULL;

CREATE OR REPLACE FUNCTION public.check_viewing_catch_up_link()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_target_cycle_id uuid;
  v_target_room_id uuid;
  v_target_membership_id uuid;
  v_cycle_closed_at timestamptz;
  v_room_archived_at timestamptz;
  v_membership_ended_at timestamptz;
BEGIN
  IF TG_OP = 'UPDATE'
     AND NEW.catch_up_target_viewing_id IS DISTINCT FROM OLD.catch_up_target_viewing_id THEN
    RAISE EXCEPTION 'catch_up_link_immutable: catch_up_target_viewing_id cannot be retargeted'
      USING ERRCODE = 'check_violation';
  END IF;

  IF NEW.catch_up_target_viewing_id IS NULL THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    SELECT v.cycle_id, v.room_id, v.membership_id
    INTO v_target_cycle_id, v_target_room_id, v_target_membership_id
    FROM public.viewings v
    WHERE v.id = NEW.catch_up_target_viewing_id;

    -- Serialize with cycle closure and room archival.
    PERFORM pg_catalog.pg_advisory_xact_lock(
      public.cycle_lock_key(v_target_room_id, NEW.work_id)
    );

    SELECT cc.closed_at INTO v_cycle_closed_at
    FROM public.collective_cycles cc
    WHERE cc.id = v_target_cycle_id
    FOR SHARE;

    IF v_cycle_closed_at IS NOT NULL THEN
      RAISE EXCEPTION 'catch_up_target_cycle_closed: cannot attach catch-up to closed cycle %',
        v_target_cycle_id
        USING ERRCODE = 'check_violation';
    END IF;

    SELECT r.archived_at INTO v_room_archived_at
    FROM public.rooms r
    WHERE r.id = v_target_room_id
    FOR SHARE;

    IF v_room_archived_at IS NOT NULL THEN
      RAISE EXCEPTION 'room_archived: cannot attach catch-up to archived room %',
        v_target_room_id
        USING ERRCODE = 'check_violation';
    END IF;

    SELECT m.ended_at INTO v_membership_ended_at
    FROM public.memberships m
    WHERE m.id = v_target_membership_id
    FOR SHARE;

    IF v_membership_ended_at IS NOT NULL THEN
      RAISE EXCEPTION 'catch_up_target_membership_closed: membership % is no longer active',
        v_target_membership_id
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER viewings_catch_up_link_trg
  BEFORE INSERT OR UPDATE ON public.viewings
  FOR EACH ROW
  EXECUTE FUNCTION public.check_viewing_catch_up_link();

CREATE TABLE public.viewing_episode_coverage (
  viewing_id uuid NOT NULL,
  work_id uuid NOT NULL,
  episode_id uuid NOT NULL,
  source text NOT NULL CHECK (source IN ('session', 'solo')),
  source_session_id uuid,
  recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (viewing_id, episode_id),
  CONSTRAINT viewing_coverage_viewing_fk
    FOREIGN KEY (viewing_id, work_id)
    REFERENCES public.viewings (id, work_id)
    ON DELETE RESTRICT,
  CONSTRAINT viewing_coverage_episode_fk
    FOREIGN KEY (episode_id, work_id)
    REFERENCES public.episodes (id, work_id)
    ON DELETE RESTRICT,
  CONSTRAINT viewing_coverage_session_fk
    FOREIGN KEY (source_session_id, work_id)
    REFERENCES public.watch_sessions (id, work_id)
    ON DELETE RESTRICT,
  CONSTRAINT viewing_coverage_source_session_chk CHECK (
    (source = 'session' AND source_session_id IS NOT NULL)
    OR (source = 'solo' AND source_session_id IS NULL)
  )
);

-- ---------------------------------------------------------------------------
-- 8. Controlled transactional operations (server-side only until #73)
--
-- They take the caller's ID as a parameter, so they are never granted to a
-- client role: #73 grants wrappers that read the caller from Auth.
-- The caller is checked before anything else is answered, and an unknown room, an
-- unknown cycle and a room the caller may not act on give one answer:
-- `room_unavailable`.
-- Lock order: request key, room/work (advisory, covers the cycle), room,
-- membership. #16, #17 and #58 insert link then request before membership.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.start_next_cycle(
  p_room_id uuid,
  p_work_id uuid,
  p_actor_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_room_archived_at timestamptz;
  v_actor_role text;
  v_next_number integer;
  v_new_cycle_id uuid;
BEGIN
  PERFORM pg_catalog.pg_advisory_xact_lock(public.cycle_lock_key(p_room_id, p_work_id));

  SELECT r.archived_at INTO v_room_archived_at
  FROM public.rooms r
  WHERE r.id = p_room_id
  FOR SHARE;

  SELECT m.role INTO v_actor_role
  FROM public.memberships m
  WHERE m.room_id = p_room_id
    AND m.member_id = p_actor_id
    AND m.ended_at IS NULL
  FOR SHARE;

  IF v_actor_role IS DISTINCT FROM 'creator' THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  IF v_room_archived_at IS NOT NULL THEN
    RAISE EXCEPTION 'room_archived: room % is archived', p_room_id
      USING ERRCODE = 'check_violation';
  END IF;

  UPDATE public.collective_cycles
  SET closed_at = clock_timestamp()
  WHERE room_id = p_room_id
    AND work_id = p_work_id
    AND closed_at IS NULL;

  SELECT COALESCE(pg_catalog.max(cc.cycle_number), 0) + 1
  INTO v_next_number
  FROM public.collective_cycles cc
  WHERE cc.room_id = p_room_id
    AND cc.work_id = p_work_id;

  INSERT INTO public.collective_cycles (room_id, work_id, cycle_number, started_at)
  VALUES (p_room_id, p_work_id, v_next_number, clock_timestamp())
  RETURNING id INTO v_new_cycle_id;

  RETURN v_new_cycle_id;
END;
$$;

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
    SELECT DISTINCT m.id, m.member_id, m.display_name_snapshot
    FROM public.memberships m
    WHERE m.id = ANY(p_attendee_membership_ids)
      AND m.room_id = p_room_id
      AND m.ended_at IS NULL
    ORDER BY m.id
  LOOP
    INSERT INTO public.watch_session_attendees (
      session_id, room_id, membership_id, display_name_snapshot
    )
    VALUES (
      v_session_id, p_room_id, v_attendee.id, v_attendee.display_name_snapshot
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

-- With a cycle, the solo viewing is a catch-up: it is linked to the caller's own
-- room viewing for that cycle and their open admission, created here when absent
-- because someone who never attended can catch up too.
CREATE OR REPLACE FUNCTION public.record_solo_viewing(
  p_actor_id uuid,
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
  v_payload_hash text;
  v_existing_id uuid;
  v_existing_hash text;
  v_viewing_id uuid;
  v_episode_count integer;
  v_valid_episode_count integer;
  v_room_id uuid;
  v_room_archived_at timestamptz;
  v_cycle_closed_at timestamptz;
  v_membership_id uuid;
  v_target_viewing_id uuid;
BEGIN
  IF p_request_key IS NULL OR pg_catalog.char_length(pg_catalog.btrim(p_request_key)) = 0 THEN
    RAISE EXCEPTION 'request_key_required' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  v_payload_hash := public.canonical_uuid_array_hash(
    p_work_id::text || ':' || COALESCE(p_catch_up_cycle_id::text, ''),
    p_episode_ids
  );

  -- Two identical requests at once: the second waits, then returns the first's.
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('solo:' || p_actor_id::text || ':' || p_request_key, 0)
  );

  SELECT v.id, v.request_payload_hash
  INTO v_existing_id, v_existing_hash
  FROM public.viewings v
  WHERE v.kind = 'solo'
    AND v.member_id = p_actor_id
    AND v.request_key = p_request_key;

  IF FOUND THEN
    IF v_existing_hash = v_payload_hash THEN
      RETURN v_existing_id;
    END IF;
    RAISE EXCEPTION 'request_key_conflict: key % already used with different payload', p_request_key
      USING ERRCODE = 'unique_violation';
  END IF;

  SELECT pg_catalog.count(DISTINCT ep_id)::integer INTO v_episode_count
  FROM unnest(COALESCE(p_episode_ids, ARRAY[]::uuid[])) AS t(ep_id)
  WHERE ep_id IS NOT NULL;

  IF v_episode_count > 0 THEN
    SELECT pg_catalog.count(*)::integer INTO v_valid_episode_count
    FROM public.episodes e
    WHERE e.id = ANY(p_episode_ids)
      AND e.work_id = p_work_id;

    IF v_valid_episode_count <> v_episode_count THEN
      RAISE EXCEPTION 'invalid_solo_episodes: episodes must belong to work %', p_work_id
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  IF p_catch_up_cycle_id IS NOT NULL THEN
    SELECT cc.room_id INTO v_room_id
    FROM public.collective_cycles cc
    WHERE cc.id = p_catch_up_cycle_id
      AND cc.work_id = p_work_id;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
    END IF;

    PERFORM pg_catalog.pg_advisory_xact_lock(public.cycle_lock_key(v_room_id, p_work_id));

    SELECT r.archived_at INTO v_room_archived_at
    FROM public.rooms r
    WHERE r.id = v_room_id
    FOR SHARE;

    SELECT cc.closed_at INTO v_cycle_closed_at
    FROM public.collective_cycles cc
    WHERE cc.id = p_catch_up_cycle_id
    FOR SHARE;

    SELECT m.id INTO v_membership_id
    FROM public.memberships m
    WHERE m.room_id = v_room_id
      AND m.member_id = p_actor_id
      AND m.ended_at IS NULL
    FOR SHARE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF v_room_archived_at IS NOT NULL THEN
      RAISE EXCEPTION 'room_archived: room % is archived', v_room_id
        USING ERRCODE = 'check_violation';
    END IF;

    IF v_cycle_closed_at IS NOT NULL THEN
      RAISE EXCEPTION 'cycle_closed: cycle % is closed', p_catch_up_cycle_id
        USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO public.viewings (kind, member_id, work_id, room_id, cycle_id, membership_id)
    VALUES ('room', p_actor_id, p_work_id, v_room_id, p_catch_up_cycle_id, v_membership_id)
    ON CONFLICT (membership_id, cycle_id) WHERE kind = 'room'
    DO NOTHING;

    SELECT v.id INTO v_target_viewing_id
    FROM public.viewings v
    WHERE v.kind = 'room'
      AND v.membership_id = v_membership_id
      AND v.cycle_id = p_catch_up_cycle_id;
  END IF;

  INSERT INTO public.viewings (
    kind,
    member_id,
    work_id,
    catch_up_target_viewing_id,
    request_key,
    request_payload_hash
  )
  VALUES (
    'solo',
    p_actor_id,
    p_work_id,
    v_target_viewing_id,
    p_request_key,
    v_payload_hash
  )
  RETURNING id INTO v_viewing_id;

  IF v_episode_count > 0 THEN
    INSERT INTO public.viewing_episode_coverage (viewing_id, work_id, episode_id, source)
    SELECT DISTINCT v_viewing_id, p_work_id, ep_id, 'solo'
    FROM unnest(p_episode_ids) AS t(ep_id)
    WHERE ep_id IS NOT NULL
    ON CONFLICT (viewing_id, episode_id) DO NOTHING;
  END IF;

  RETURN v_viewing_id;
END;
$$;

-- ---------------------------------------------------------------------------
-- 9. Derived progress helpers (no stored counters)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_cycle_resume_ordinal(p_cycle_id uuid)
RETURNS integer
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  WITH cycle_info AS (
    SELECT cc.id, cc.work_id
    FROM public.collective_cycles cc
    WHERE cc.id = p_cycle_id
  ),
  max_confirmed AS (
    SELECT pg_catalog.max(e.ordinal) AS max_ord
    FROM public.watch_sessions ws
    JOIN public.watch_session_episodes wse ON wse.session_id = ws.id
    JOIN public.episodes e ON e.id = wse.episode_id
    WHERE ws.cycle_id = p_cycle_id
      AND e.kind <> 'special'
      AND e.ordinal IS NOT NULL
  )
  SELECT CASE
    WHEN (SELECT max_ord FROM max_confirmed) IS NULL THEN (
      SELECT pg_catalog.min(e.ordinal)
      FROM public.episodes e
      JOIN cycle_info ci ON ci.work_id = e.work_id
      WHERE e.kind <> 'special' AND e.ordinal IS NOT NULL
    )
    ELSE (
      SELECT pg_catalog.min(e.ordinal)
      FROM public.episodes e
      JOIN cycle_info ci ON ci.work_id = e.work_id
      CROSS JOIN max_confirmed mc
      WHERE e.kind <> 'special'
        AND e.ordinal IS NOT NULL
        AND e.ordinal > mc.max_ord
    )
  END;
$$;

CREATE OR REPLACE FUNCTION public.get_membership_catch_up_episode_ids(
  p_cycle_id uuid,
  p_membership_id uuid
)
RETURNS uuid[]
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  WITH target_membership AS (
    SELECT m.id, m.room_id, m.member_id, m.started_at
    FROM public.memberships m
    WHERE m.id = p_membership_id
  ),
  eligible AS (
    SELECT DISTINCT e.id AS episode_id, e.ordinal
    FROM public.watch_sessions ws
    JOIN public.watch_session_episodes wse ON wse.session_id = ws.id
    JOIN public.episodes e ON e.id = wse.episode_id
    JOIN target_membership tm ON tm.room_id = ws.room_id
    WHERE ws.cycle_id = p_cycle_id
      AND ws.confirmed_at >= tm.started_at
      AND e.kind <> 'special'
      AND e.ordinal IS NOT NULL
  ),
  covered AS (
    SELECT DISTINCT vec.episode_id
    FROM public.viewings rv
    JOIN public.viewing_episode_coverage vec
      ON vec.viewing_id = rv.id
    WHERE rv.kind = 'room'
      AND rv.cycle_id = p_cycle_id
      AND rv.membership_id = p_membership_id
    UNION
    SELECT DISTINCT vec.episode_id
    FROM public.viewings rv
    JOIN public.viewings sv
      ON sv.kind = 'solo'
     AND sv.catch_up_target_viewing_id = rv.id
    JOIN public.viewing_episode_coverage vec
      ON vec.viewing_id = sv.id
    WHERE rv.kind = 'room'
      AND rv.cycle_id = p_cycle_id
      AND rv.membership_id = p_membership_id
  )
  SELECT COALESCE(
    (
      SELECT pg_catalog.array_agg(el.episode_id ORDER BY el.ordinal)
      FROM eligible el
      WHERE NOT EXISTS (
        SELECT 1 FROM covered c WHERE c.episode_id = el.episode_id
      )
    ),
    ARRAY[]::uuid[]
  );
$$;

-- ---------------------------------------------------------------------------
-- 10. Enable RLS on every table and explicitly revoke privileges
-- ---------------------------------------------------------------------------

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.works ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.segments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.episodes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.external_mappings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.editorial_relations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.rooms ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.memberships ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invitations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.playlist_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.collective_cycles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.watch_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.watch_session_episodes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.watch_session_attendees ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.viewings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.viewing_episode_coverage ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC, anon, authenticated;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC, anon, authenticated;
