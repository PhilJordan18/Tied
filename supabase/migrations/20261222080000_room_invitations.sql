-- #16: create a room, and create, list and revoke its link.
--
-- Same rules as 20261222070000_room_permissions.sql: the caller comes from Auth,
-- is checked first, and gets one answer, `room_unavailable`, for a room or a link
-- that is unknown and for one that is not theirs.
-- Lock order: request key, room, link, request, membership. An operation that
-- changes a room's links or ends an admission locks the room first.

CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

-- What was asked with `create_request_key`, to tell a retry from another request
-- once the room can be renamed.
ALTER TABLE public.rooms ADD COLUMN create_request_hash text CHECK (
  create_request_hash IS NULL OR create_request_hash ~ '^[0-9a-f]{64}$'
);

-- ---------------------------------------------------------------------------
-- 1. Room
-- ---------------------------------------------------------------------------

-- The room and its creator's admission, or nothing. The same key and name return
-- the same room.
CREATE FUNCTION public.create_room(p_request_key text, p_name text)
RETURNS TABLE (id uuid, name text, created_at timestamptz)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
  v_name text := public.clean_name(p_name);
  v_hash text;
  v_existing_hash text;
  v_display_name text;
  v_room_id uuid;
BEGIN
  IF p_request_key IS NULL OR pg_catalog.char_length(pg_catalog.btrim(p_request_key)) = 0 THEN
    RAISE EXCEPTION 'request_key_required' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  -- Before the index refuses it with a raw error.
  IF pg_catalog.char_length(p_request_key) > 200 THEN
    RAISE EXCEPTION 'request_key_too_long' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  IF v_name IS NULL OR pg_catalog.char_length(v_name) > 120 THEN
    RAISE EXCEPTION 'room_name_invalid' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  v_hash := pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(v_name, 'UTF8')), 'hex');

  -- Two identical requests at once: the second waits, then returns the first's.
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('room:' || v_actor_id::text || ':' || p_request_key, 0)
  );

  SELECT r.id, r.create_request_hash INTO v_room_id, v_existing_hash
  FROM public.rooms r
  WHERE r.creator_id = v_actor_id
    AND r.create_request_key = p_request_key;

  IF FOUND THEN
    IF v_existing_hash IS DISTINCT FROM v_hash THEN
      RAISE EXCEPTION 'request_key_conflict' USING ERRCODE = 'unique_violation';
    END IF;
    -- Someone who has left the room they created does not read it again this way.
    IF NOT EXISTS (
      SELECT 1 FROM public.my_active_room_ids() AS a(room_id) WHERE a.room_id = v_room_id
    ) THEN
      RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
    END IF;
  ELSE
    SELECT p.display_name INTO v_display_name
    FROM public.profiles p
    WHERE p.id = v_actor_id;

    IF v_display_name IS NULL THEN
      RAISE EXCEPTION 'display_name_required' USING ERRCODE = 'invalid_parameter_value';
    END IF;

    INSERT INTO public.rooms (name, creator_id, create_request_key, create_request_hash)
    VALUES (v_name, v_actor_id, p_request_key, v_hash)
    RETURNING rooms.id INTO v_room_id;

    INSERT INTO public.memberships (room_id, member_id, role, display_name_snapshot)
    VALUES (v_room_id, v_actor_id, 'creator', v_display_name);
  END IF;

  RETURN QUERY
  SELECT r.id, r.name, r.created_at FROM public.rooms r WHERE r.id = v_room_id;
END;
$$;

-- ---------------------------------------------------------------------------
-- 2. The room's link
-- ---------------------------------------------------------------------------

-- Refuses anyone but the room's creator. Called without a lock first, so that
-- someone else can neither hold nor wait for the lock of a room.
CREATE FUNCTION public.require_room_creator(p_room_id uuid)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.memberships m
    WHERE m.room_id = p_room_id
      AND m.member_id = v_actor_id
      AND m.role = 'creator'
      AND m.ended_at IS NULL
  ) THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;
END;
$$;

-- Locks the room for a change to its links. The caller is checked again under the
-- lock: every operation that ends an admission or archives a room takes it first.
CREATE FUNCTION public.lock_room_as_creator(p_room_id uuid)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_archived_at timestamptz;
BEGIN
  PERFORM public.require_room_creator(p_room_id);

  SELECT r.archived_at INTO v_archived_at
  FROM public.rooms r
  WHERE r.id = p_room_id
  FOR UPDATE;

  PERFORM public.require_room_creator(p_room_id);

  IF v_archived_at IS NOT NULL THEN
    RAISE EXCEPTION 'room_archived' USING ERRCODE = 'check_violation';
  END IF;
END;
$$;

-- A link that expired before it was replaced or revoked is shown as expired. One
-- that has been revoked is never live, even if it expired during the call.
CREATE FUNCTION public.invitation_state(p_expires_at timestamptz, p_revoked_at timestamptz)
RETURNS text
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT CASE
    WHEN p_revoked_at < p_expires_at THEN 'revoked'
    WHEN p_revoked_at IS NOT NULL OR p_expires_at <= pg_catalog.now() THEN 'expired'
    ELSE 'live'
  END;
$$;

-- Ends the room's current link and creates the next one. The token is returned
-- here and nowhere else: only the SHA-256 digest of its text is stored.
CREATE FUNCTION public.create_invitation(p_room_id uuid)
RETURNS TABLE (id uuid, token text, created_at timestamptz, expires_at timestamptz)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_token text;
  v_now timestamptz;
BEGIN
  PERFORM public.lock_room_as_creator(p_room_id);

  -- After the lock: a link is created after whatever the lock waited for.
  v_now := pg_catalog.clock_timestamp();

  UPDATE public.invitations i
  SET revoked_at = v_now
  WHERE i.room_id = p_room_id
    AND i.revoked_at IS NULL;

  -- 32 random bytes in base64url, 43 characters.
  v_token := pg_catalog.rtrim(
    pg_catalog.translate(pg_catalog.encode(extensions.gen_random_bytes(32), 'base64'), '+/', '-_'),
    '='
  );

  RETURN QUERY
  INSERT INTO public.invitations AS i (room_id, issuer_id, token_hash, created_at, expires_at)
  VALUES (
    p_room_id,
    public.require_actor_id(),
    pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(v_token, 'UTF8')), 'hex'),
    v_now,
    v_now + interval '7 days'
  )
  RETURNING i.id, v_token, i.created_at, i.expires_at;
END;
$$;

-- Dates and state, never the digest. An archived room still answers.
CREATE FUNCTION public.list_invitations(p_room_id uuid)
RETURNS TABLE (id uuid, created_at timestamptz, expires_at timestamptz, state text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  PERFORM public.require_room_creator(p_room_id);

  RETURN QUERY
  SELECT i.id, i.created_at, i.expires_at, public.invitation_state(i.expires_at, i.revoked_at)
  FROM public.invitations i
  WHERE i.room_id = p_room_id
  ORDER BY i.created_at DESC, i.id;
END;
$$;

-- Repeating it changes nothing. It removes nobody from the room.
CREATE FUNCTION public.revoke_invitation(p_invitation_id uuid)
RETURNS TABLE (id uuid, created_at timestamptz, expires_at timestamptz, state text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_room_id uuid;
BEGIN
  -- Without a lock: the room has to be locked before the link. An unknown link
  -- leaves NULL here, and is refused as an unknown room is.
  SELECT i.room_id INTO v_room_id
  FROM public.invitations i
  WHERE i.id = p_invitation_id;

  PERFORM public.lock_room_as_creator(v_room_id);

  UPDATE public.invitations i
  SET revoked_at = pg_catalog.clock_timestamp()
  WHERE i.id = p_invitation_id
    AND i.revoked_at IS NULL;

  RETURN QUERY
  SELECT i.id, i.created_at, i.expires_at, public.invitation_state(i.expires_at, i.revoked_at)
  FROM public.invitations i
  WHERE i.id = p_invitation_id;
END;
$$;

GRANT EXECUTE ON FUNCTION
  public.create_room(text, text),
  public.create_invitation(uuid),
  public.list_invitations(uuid),
  public.revoke_invitation(uuid)
TO authenticated;
