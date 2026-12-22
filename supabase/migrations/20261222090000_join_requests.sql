-- #17: a link lets a signed-in person ask to join; the room's creator answers.
--
-- Same rules as 20261222070000_room_permissions.sql: the caller comes from Auth
-- and is checked first. `invitation_unavailable` is the one answer about a link
-- that cannot be used, whatever the reason; `room_unavailable` the one about a
-- room or a request that is not the caller's to manage.
-- Lock order: room, link, request, membership. Every operation here that writes
-- locks the room first, and only for someone who already passed the check.

-- ---------------------------------------------------------------------------
-- 1. Requests
-- ---------------------------------------------------------------------------

-- No name is stored: the creator reads the current one.
CREATE TABLE public.join_requests (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.rooms (id) ON DELETE RESTRICT,
  member_id uuid NOT NULL REFERENCES public.profiles (id) ON DELETE RESTRICT,
  invitation_id uuid NOT NULL,
  requested_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  closed_at timestamptz,
  -- `closed`: ended without an answer, which is not a refusal.
  outcome text CHECK (outcome IN ('accepted', 'refused', 'closed')),
  CONSTRAINT join_requests_invitation_same_room_fk
    FOREIGN KEY (invitation_id, room_id)
    REFERENCES public.invitations (id, room_id)
    ON DELETE RESTRICT,
  CONSTRAINT join_requests_outcome_matches_chk CHECK ((closed_at IS NULL) = (outcome IS NULL))
);

CREATE UNIQUE INDEX join_requests_one_unanswered_uidx
  ON public.join_requests (room_id, member_id)
  WHERE closed_at IS NULL;
CREATE INDEX join_requests_member_idx ON public.join_requests (member_id);
CREATE INDEX join_requests_invitation_idx ON public.join_requests (invitation_id);

-- Nobody reads or writes it directly: no grant and no policy.
ALTER TABLE public.join_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.join_requests FROM PUBLIC, anon, authenticated;

-- A request waits 7 days. Computed from its date, without a scheduled job.
CREATE FUNCTION public.join_request_is_open(p_requested_at timestamptz, p_closed_at timestamptz)
RETURNS boolean
LANGUAGE sql
VOLATILE
SET search_path = ''
AS $$
  SELECT p_closed_at IS NULL
    AND p_requested_at > pg_catalog.clock_timestamp() - interval '7 days';
$$;

-- However a link ends (revoked, replaced, member removed), its requests end in the
-- same transaction. An expiry alone leaves them open.
CREATE FUNCTION public.close_requests_of_ended_link()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  UPDATE public.join_requests q
  SET closed_at = pg_catalog.clock_timestamp(), outcome = 'closed'
  WHERE q.invitation_id = NEW.id
    AND q.closed_at IS NULL;
  RETURN NULL;
END;
$$;

CREATE TRIGGER invitations_close_requests_trg
  AFTER UPDATE OF revoked_at ON public.invitations
  FOR EACH ROW
  WHEN (OLD.revoked_at IS NULL AND NEW.revoked_at IS NOT NULL)
  EXECUTE FUNCTION public.close_requests_of_ended_link();

CREATE FUNCTION public.close_requests_of_archived_room()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  UPDATE public.join_requests q
  SET closed_at = pg_catalog.clock_timestamp(), outcome = 'closed'
  WHERE q.room_id = NEW.id
    AND q.closed_at IS NULL;
  RETURN NULL;
END;
$$;

CREATE TRIGGER rooms_close_requests_trg
  AFTER UPDATE OF archived_at ON public.rooms
  FOR EACH ROW
  WHEN (OLD.archived_at IS NULL AND NEW.archived_at IS NOT NULL)
  EXECUTE FUNCTION public.close_requests_of_archived_room();

-- ---------------------------------------------------------------------------
-- 2. The person with a link
-- ---------------------------------------------------------------------------

-- The link behind a token, if the caller may use it. Every other case gets the
-- same answer. Someone removed or refused needs a link created after that.
CREATE FUNCTION public.require_usable_invitation(p_token text)
RETURNS public.invitations
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
  v_invitation public.invitations;
BEGIN
  SELECT i.* INTO v_invitation
  FROM public.invitations i
  JOIN public.rooms r ON r.id = i.room_id
  WHERE i.token_hash = pg_catalog.encode(
      pg_catalog.sha256(pg_catalog.convert_to(p_token, 'UTF8')), 'hex'
    )
    AND i.revoked_at IS NULL
    AND i.expires_at > pg_catalog.clock_timestamp()
    AND r.archived_at IS NULL
    AND NOT EXISTS (
      SELECT 1 FROM public.memberships m
      WHERE m.room_id = i.room_id
        AND m.member_id = v_actor_id
        AND m.end_reason = 'removed'
        AND m.ended_at >= i.created_at
    )
    AND NOT EXISTS (
      SELECT 1 FROM public.join_requests q
      WHERE q.room_id = i.room_id
        AND q.member_id = v_actor_id
        AND q.outcome = 'refused'
        AND q.closed_at >= i.created_at
    );

  IF NOT FOUND THEN
    RAISE EXCEPTION 'invitation_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;
  RETURN v_invitation;
END;
$$;

-- What someone needs to decide. The room's ID only for a member, who can read it.
CREATE FUNCTION public.preview_invitation(p_token text)
RETURNS TABLE (
  room_name text,
  inviter_name text,
  expires_at timestamptz,
  state text,
  room_id uuid
)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
  v_invitation public.invitations := public.require_usable_invitation(p_token);
  v_is_member boolean := EXISTS (
    SELECT 1 FROM public.my_active_room_ids() AS a(id) WHERE a.id = v_invitation.room_id
  );
BEGIN
  RETURN QUERY
  SELECT
    r.name,
    p.display_name,
    v_invitation.expires_at,
    CASE
      WHEN v_is_member THEN 'member'
      WHEN EXISTS (
        SELECT 1 FROM public.join_requests q
        WHERE q.room_id = r.id
          AND q.member_id = v_actor_id
          AND public.join_request_is_open(q.requested_at, q.closed_at)
      ) THEN 'waiting'
      ELSE 'none'
    END,
    CASE WHEN v_is_member THEN r.id END
  FROM public.rooms r
  JOIN public.profiles p ON p.id = v_invitation.issuer_id
  WHERE r.id = v_invitation.room_id;
END;
$$;

-- Creates the request, or returns the open one.
CREATE FUNCTION public.request_to_join(p_token text)
RETURNS TABLE (state text, room_id uuid, request_id uuid, requested_at timestamptz)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
  v_invitation public.invitations := public.require_usable_invitation(p_token);
BEGIN
  PERFORM 1 FROM public.rooms r WHERE r.id = v_invitation.room_id FOR UPDATE;
  -- Again under the lock: the link, the room or the person may have changed.
  v_invitation := public.require_usable_invitation(p_token);

  IF EXISTS (
    SELECT 1 FROM public.my_active_room_ids() AS a(id) WHERE a.id = v_invitation.room_id
  ) THEN
    RETURN QUERY SELECT 'member', v_invitation.room_id, NULL::uuid, NULL::timestamptz;
    RETURN;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.profiles p WHERE p.id = v_actor_id AND p.display_name IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'display_name_required' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  -- One that waited too long makes room for the new one.
  UPDATE public.join_requests q
  SET closed_at = pg_catalog.clock_timestamp(), outcome = 'closed'
  WHERE q.room_id = v_invitation.room_id
    AND q.member_id = v_actor_id
    AND q.closed_at IS NULL
    AND NOT public.join_request_is_open(q.requested_at, q.closed_at);

  INSERT INTO public.join_requests AS q (room_id, member_id, invitation_id)
  VALUES (v_invitation.room_id, v_actor_id, v_invitation.id)
  ON CONFLICT DO NOTHING;

  RETURN QUERY
  SELECT 'waiting', NULL::uuid, q.id, q.requested_at
  FROM public.join_requests q
  WHERE q.room_id = v_invitation.room_id
    AND q.member_id = v_actor_id
    AND q.closed_at IS NULL;
END;
$$;

CREATE FUNCTION public.my_join_requests()
RETURNS TABLE (id uuid, room_name text, requested_at timestamptz)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
BEGIN
  RETURN QUERY
  SELECT q.id, r.name, q.requested_at
  FROM public.join_requests q
  JOIN public.rooms r ON r.id = q.room_id
  WHERE q.member_id = v_actor_id
    AND public.join_request_is_open(q.requested_at, q.closed_at)
  ORDER BY q.requested_at DESC, q.id;
END;
$$;

-- ---------------------------------------------------------------------------
-- 3. The room's creator
-- ---------------------------------------------------------------------------

CREATE FUNCTION public.list_join_requests(p_room_id uuid)
RETURNS TABLE (id uuid, display_name text, requested_at timestamptz)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  PERFORM public.require_room_creator(p_room_id);

  RETURN QUERY
  SELECT q.id, p.display_name, q.requested_at
  FROM public.join_requests q
  JOIN public.profiles p ON p.id = q.member_id
  WHERE q.room_id = p_room_id
    AND public.join_request_is_open(q.requested_at, q.closed_at)
  ORDER BY q.requested_at, q.id;
END;
$$;

-- Accepting closes the request and creates the membership, which starts now. The
-- same answer sent again returns the same row.
CREATE FUNCTION public.answer_join_request(p_request_id uuid, p_accept boolean, p_name_seen text)
RETURNS TABLE (id uuid, outcome text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_room_id uuid;
  v_request public.join_requests;
  v_outcome text := CASE WHEN p_accept THEN 'accepted' ELSE 'refused' END;
  v_name text;
  v_now timestamptz;
BEGIN
  -- Without a lock: the room has to be locked before the request. An unknown
  -- request leaves NULL here, and is refused as an unknown room is.
  SELECT q.room_id INTO v_room_id FROM public.join_requests q WHERE q.id = p_request_id;

  PERFORM public.lock_room_as_creator(v_room_id);

  IF p_accept IS NULL THEN
    RAISE EXCEPTION 'answer_required' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  SELECT q.* INTO v_request FROM public.join_requests q WHERE q.id = p_request_id FOR UPDATE;

  IF v_request.outcome IS DISTINCT FROM v_outcome THEN
    IF NOT public.join_request_is_open(v_request.requested_at, v_request.closed_at) THEN
      RAISE EXCEPTION 'join_request_closed' USING ERRCODE = 'check_violation';
    END IF;

    v_now := pg_catalog.clock_timestamp();

    IF p_accept THEN
      SELECT p.display_name INTO v_name
      FROM public.profiles p
      WHERE p.id = v_request.member_id;

      IF v_name IS DISTINCT FROM p_name_seen THEN
        RAISE EXCEPTION 'display_name_changed' USING ERRCODE = 'check_violation';
      END IF;
    END IF;

    UPDATE public.join_requests q
    SET closed_at = v_now, outcome = v_outcome
    WHERE q.id = p_request_id;

    IF p_accept THEN
      INSERT INTO public.memberships (
        room_id, member_id, role, invitation_id, display_name_snapshot, started_at
      )
      VALUES (v_room_id, v_request.member_id, 'member', v_request.invitation_id, v_name, v_now);
    END IF;
  END IF;

  RETURN QUERY SELECT p_request_id, v_outcome;
END;
$$;

GRANT EXECUTE ON FUNCTION
  public.preview_invitation(text),
  public.request_to_join(text),
  public.my_join_requests(),
  public.list_join_requests(uuid),
  public.answer_join_request(uuid, boolean, text)
TO authenticated;
