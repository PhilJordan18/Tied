-- #60: a shared room is archived only when another member agrees; someone alone archives at
-- once and keeps reading it (Philippe, 2026-12-28).
--
-- An archive is final: nothing here reopens a room.
-- Lock order, as everywhere: room, link and join request (by the trigger of #17), membership,
-- archive request, notification.
-- To undo by hand: delete the notifications of the three new kinds and put the first check
-- back, drop the trigger, the functions and the table. Archived rooms stay archived; who asked
-- and who agreed is lost.

-- Names as they were that day. A refusal keeps the admission, to answer the same call sent
-- again, and never the name: nobody reads who refused.
CREATE TABLE public.archive_requests (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  room_id uuid NOT NULL,
  requested_by_membership_id uuid NOT NULL,
  requested_by_name text NOT NULL,
  requested_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  request_key text NOT NULL,
  closed_at timestamptz,
  outcome text CHECK (outcome IN ('agreed', 'refused', 'cancelled')),
  answered_by_membership_id uuid,
  agreed_by_name text,
  UNIQUE (requested_by_membership_id, request_key),
  FOREIGN KEY (requested_by_membership_id, room_id) REFERENCES public.memberships (id, room_id) ON DELETE RESTRICT,
  FOREIGN KEY (answered_by_membership_id, room_id) REFERENCES public.memberships (id, room_id) ON DELETE RESTRICT,
  CONSTRAINT archive_requests_outcome_matches_chk CHECK (
    (closed_at IS NULL) = (outcome IS NULL)
    AND (answered_by_membership_id IS NOT NULL) = COALESCE(outcome IN ('agreed', 'refused'), false)
    AND (agreed_by_name IS NOT NULL) = COALESCE(outcome = 'agreed', false)
    AND answered_by_membership_id IS DISTINCT FROM requested_by_membership_id
  )
);
CREATE UNIQUE INDEX archive_requests_one_open_uidx ON public.archive_requests (room_id) WHERE closed_at IS NULL;
CREATE INDEX archive_requests_room_idx ON public.archive_requests (room_id, requested_at);
CREATE INDEX archive_requests_answered_by_idx ON public.archive_requests (answered_by_membership_id);

-- Closed to everyone: get_archive_request() is the way to read it.
ALTER TABLE public.archive_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.archive_requests FROM PUBLIC, anon, authenticated;

ALTER TABLE public.notifications
  DROP CONSTRAINT notifications_kind_check,
  ADD CONSTRAINT notifications_kind_check CHECK (
    kind IN ('removed_from_room', 'became_creator', 'archive_requested', 'room_archived', 'archive_refused')
  );

-- Internal. The caller's open admission to a room, which is then locked. Archived or not: the
-- same call sent again is answered in an archive too.
CREATE FUNCTION public.lock_own_room(p_room_id uuid)
RETURNS public.memberships
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_membership public.memberships;
BEGIN
  PERFORM public.require_actor_id();

  -- Before the lock too: nobody outside waits for a room.
  IF NOT EXISTS (
    SELECT 1 FROM public.my_active_room_ids() AS a(id) WHERE a.id = p_room_id
  ) THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  PERFORM 1 FROM public.rooms r WHERE r.id = p_room_id FOR UPDATE;

  SELECT m.* INTO v_membership
  FROM public.memberships m
  WHERE m.room_id = p_room_id
    AND m.member_id = public.current_actor_id()
    AND m.ended_at IS NULL;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  RETURN v_membership;
END;
$$;

-- Internal. Tells the people in the room now, but one, or only one.
CREATE FUNCTION public.notify_room(p_room_id uuid, p_kind text, p_except uuid, p_only uuid)
RETURNS void
LANGUAGE sql
SET search_path = ''
AS $$
  INSERT INTO public.notifications (membership_id, kind, room_name)
  SELECT m.id, p_kind, r.name
  FROM public.memberships m
  JOIN public.rooms r ON r.id = m.room_id
  WHERE m.room_id = p_room_id
    AND m.ended_at IS NULL
    AND m.id IS DISTINCT FROM p_except
    AND (p_only IS NULL OR m.id = p_only)
  ORDER BY m.id;

  -- As for any other notification: receiving one erases the person's old ones.
  SELECT public.erase_old_notifications(m.member_id)
  FROM public.memberships m
  WHERE m.room_id = p_room_id
    AND m.ended_at IS NULL
    AND m.id IS DISTINCT FROM p_except
    AND (p_only IS NULL OR m.id = p_only);
$$;

-- Internal. A request is over: nobody keeps a notification that cannot be answered any more.
CREATE FUNCTION public.close_archive_request(p_request_id uuid, p_outcome text, p_at timestamptz, p_answered_by public.memberships)
RETURNS void
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  UPDATE public.archive_requests q
  SET closed_at = p_at,
    outcome = p_outcome,
    answered_by_membership_id = p_answered_by.id,
    agreed_by_name = CASE WHEN p_outcome = 'agreed' THEN (
      SELECT COALESCE(p.display_name, p_answered_by.display_name_snapshot) FROM public.profiles p WHERE p.id = p_answered_by.member_id
    ) END
  WHERE q.id = p_request_id;

  DELETE FROM public.notifications n
  USING public.memberships m, public.archive_requests q
  WHERE q.id = p_request_id
    AND m.room_id = q.room_id
    AND n.membership_id = m.id
    AND n.kind = 'archive_requested';
END;
$$;

-- While a request waits: whoever asked is gone, or nobody is left to answer. Runs inside every
-- operation that ends an admission, under the lock of the room.
CREATE FUNCTION public.cancel_archive_request_on_departure()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  PERFORM public.close_archive_request(q.id, 'cancelled', pg_catalog.clock_timestamp(), NULL)
  FROM public.archive_requests q
  WHERE q.room_id = NEW.room_id
    AND q.closed_at IS NULL
    AND (q.requested_by_membership_id = NEW.id OR NOT EXISTS (
      SELECT 1 FROM public.memberships m
      WHERE m.room_id = q.room_id
        AND m.ended_at IS NULL
        AND m.id <> q.requested_by_membership_id
    ));
  RETURN NULL;
END;
$$;

CREATE TRIGGER memberships_cancel_archive_request_trg
  AFTER UPDATE OF ended_at ON public.memberships
  FOR EACH ROW
  WHEN (OLD.ended_at IS NULL AND NEW.ended_at IS NOT NULL)
  EXECUTE FUNCTION public.cancel_archive_request_on_departure();

-- By the person who runs the room today. One key is one request, whatever became of it.
CREATE FUNCTION public.request_archive(p_room_id uuid, p_membership_id uuid, p_request_key text)
RETURNS TABLE (request_id uuid, state text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_me public.memberships := public.lock_own_room(p_room_id);
  v_request_id uuid;
BEGIN
  IF v_me.id IS DISTINCT FROM p_membership_id OR v_me.role <> 'creator' THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;
  IF p_request_key IS NULL OR pg_catalog.char_length(pg_catalog.btrim(p_request_key)) = 0 THEN
    RAISE EXCEPTION 'request_key_required' USING ERRCODE = 'invalid_parameter_value';
  END IF;
  IF pg_catalog.char_length(p_request_key) > 200 THEN
    RAISE EXCEPTION 'request_key_too_long' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  RETURN QUERY
  SELECT q.id, COALESCE(q.outcome, 'waiting')
  FROM public.archive_requests q
  WHERE q.requested_by_membership_id = v_me.id
    AND q.request_key = p_request_key;
  IF FOUND THEN
    RETURN;
  END IF;

  IF EXISTS (SELECT 1 FROM public.rooms r WHERE r.id = p_room_id AND r.archived_at IS NOT NULL) THEN
    RAISE EXCEPTION 'room_archived' USING ERRCODE = 'check_violation';
  END IF;
  IF EXISTS (SELECT 1 FROM public.archive_requests q WHERE q.room_id = p_room_id AND q.closed_at IS NULL) THEN
    RAISE EXCEPTION 'archive_request_open' USING ERRCODE = 'check_violation';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.memberships m
    WHERE m.room_id = p_room_id
      AND m.ended_at IS NULL
      AND m.id <> v_me.id
      AND public.is_active_account(m.member_id)
  ) THEN
    RAISE EXCEPTION 'no_member_to_answer' USING ERRCODE = 'check_violation';
  END IF;

  INSERT INTO public.archive_requests (room_id, requested_by_membership_id, requested_by_name, request_key)
  SELECT p_room_id, v_me.id, COALESCE(p.display_name, v_me.display_name_snapshot), p_request_key
  FROM public.profiles p
  WHERE p.id = v_me.member_id
  RETURNING id INTO v_request_id;

  PERFORM public.notify_room(p_room_id, 'archive_requested', v_me.id, NULL);

  RETURN QUERY SELECT v_request_id, 'waiting';
END;
$$;

-- By anyone else in the room now. The first answer decides. It names the request, so a yes to
-- one that is over never agrees to the next.
CREATE FUNCTION public.answer_archive_request(p_request_id uuid, p_accept boolean)
RETURNS TABLE (request_id uuid, state text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  -- An unknown request is refused as the room of someone else.
  v_me public.memberships := public.lock_own_room(
    (SELECT q.room_id FROM public.archive_requests q WHERE q.id = p_request_id)
  );
  v_request public.archive_requests;
  v_outcome text := CASE WHEN p_accept THEN 'agreed' ELSE 'refused' END;
  v_now timestamptz := pg_catalog.clock_timestamp();
BEGIN
  SELECT q.* INTO v_request FROM public.archive_requests q WHERE q.id = p_request_id;

  -- Nobody answers their own.
  IF v_request.requested_by_membership_id = v_me.id THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;
  IF p_accept IS NULL THEN
    RAISE EXCEPTION 'answer_required' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  IF v_request.closed_at IS NOT NULL THEN
    -- The same answer, sent again by the same person, even let in again since.
    IF v_request.outcome = v_outcome AND EXISTS (
      SELECT 1 FROM public.memberships m
      WHERE m.id = v_request.answered_by_membership_id AND m.member_id = v_me.member_id
    ) THEN
      RETURN QUERY SELECT v_request.id, v_outcome;
      RETURN;
    END IF;
    RAISE EXCEPTION 'archive_request_closed' USING ERRCODE = 'check_violation';
  END IF;

  IF p_accept THEN
    -- Someone blocked cannot stop their request any more: it can only be refused.
    IF NOT EXISTS (
      SELECT 1 FROM public.memberships m
      WHERE m.id = v_request.requested_by_membership_id AND public.is_active_account(m.member_id)
    ) THEN
      RAISE EXCEPTION 'member_unavailable' USING ERRCODE = 'invalid_parameter_value';
    END IF;

    UPDATE public.rooms r SET archived_at = v_now WHERE r.id = v_me.room_id;
  END IF;

  PERFORM public.close_archive_request(v_request.id, v_outcome, v_now, v_me);

  IF p_accept THEN
    PERFORM public.notify_room(v_me.room_id, 'room_archived', v_me.id, NULL);
  ELSE
    PERFORM public.notify_room(v_me.room_id, 'archive_refused', NULL, v_request.requested_by_membership_id);
  END IF;

  RETURN QUERY SELECT v_request.id, v_outcome;
END;
$$;

-- By the person who asked. Cancelled already, by them or by a departure: the same answer.
CREATE FUNCTION public.cancel_archive_request(p_request_id uuid)
RETURNS TABLE (request_id uuid, state text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_me public.memberships := public.lock_own_room(
    (SELECT q.room_id FROM public.archive_requests q WHERE q.id = p_request_id)
  );
  v_request public.archive_requests;
BEGIN
  SELECT q.* INTO v_request FROM public.archive_requests q WHERE q.id = p_request_id;

  IF v_request.requested_by_membership_id <> v_me.id THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  IF v_request.closed_at IS NULL THEN
    PERFORM public.close_archive_request(v_request.id, 'cancelled', pg_catalog.clock_timestamp(), NULL);
  ELSIF v_request.outcome <> 'cancelled' THEN
    RAISE EXCEPTION 'archive_request_closed' USING ERRCODE = 'check_violation';
  END IF;

  RETURN QUERY SELECT v_request.id, 'cancelled';
END;
$$;

-- For someone alone, who stays and keeps reading. Alone as in close_room (#64): someone
-- blocked counts, or the room would be archived without them.
CREATE FUNCTION public.archive_room(p_room_id uuid, p_membership_id uuid)
RETURNS TABLE (room_id uuid, archived_at timestamptz)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_me public.memberships := public.lock_own_room(p_room_id);
  v_archived_at timestamptz;
BEGIN
  IF v_me.id IS DISTINCT FROM p_membership_id OR v_me.role <> 'creator' THEN
    RAISE EXCEPTION 'room_unavailable' USING ERRCODE = 'insufficient_privilege';
  END IF;

  SELECT r.archived_at INTO v_archived_at FROM public.rooms r WHERE r.id = p_room_id;

  -- Already an archive: that is what was asked, and the date does not move.
  IF v_archived_at IS NULL THEN
    IF EXISTS (
      SELECT 1 FROM public.memberships m
      WHERE m.room_id = p_room_id AND m.ended_at IS NULL AND m.id <> v_me.id
    ) THEN
      RAISE EXCEPTION 'members_remain' USING ERRCODE = 'check_violation';
    END IF;

    v_archived_at := pg_catalog.clock_timestamp();
    UPDATE public.rooms r SET archived_at = v_archived_at WHERE r.id = p_room_id;
  END IF;

  RETURN QUERY SELECT p_room_id, v_archived_at;
END;
$$;

-- The latest request, for the people in the room now, archive included. It never says who
-- refused.
CREATE FUNCTION public.get_archive_request(p_room_id uuid)
RETURNS TABLE (
  request_id uuid,
  state text,
  requested_at timestamptz,
  requested_by_name text,
  requested_by_me boolean,
  closed_at timestamptz,
  agreed_by_name text,
  agreed_by_me boolean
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
  SELECT q.id, COALESCE(q.outcome, 'waiting'), q.requested_at, q.requested_by_name,
    asker.member_id = v_actor_id, q.closed_at, q.agreed_by_name,
    q.agreed_by_name IS NOT NULL AND answerer.member_id = v_actor_id
  FROM public.archive_requests q
  JOIN public.memberships asker ON asker.id = q.requested_by_membership_id
  LEFT JOIN public.memberships answerer ON answerer.id = q.answered_by_membership_id
  WHERE q.room_id = p_room_id
  ORDER BY q.requested_at DESC, q.id
  LIMIT 1;
END;
$$;

GRANT EXECUTE ON FUNCTION public.request_archive(uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.answer_archive_request(uuid, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.cancel_archive_request(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.archive_room(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_archive_request(uuid) TO authenticated;
