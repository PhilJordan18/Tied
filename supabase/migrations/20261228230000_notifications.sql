-- #62: someone removed from a room, or who now manages one, is told inside Tied.
--
-- Same rules as 20261222070000_room_permissions.sql: the caller comes from Auth and is
-- checked first. No sentence is stored: the app writes it, in French or in English.
-- Lock order: a notification comes last, after the membership.

-- The recipient is the person of the membership. The name of the room is the one it had:
-- someone removed can no longer read the room. No other person is named.
CREATE TABLE public.notifications (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  membership_id uuid NOT NULL REFERENCES public.memberships (id) ON DELETE RESTRICT,
  kind text NOT NULL CHECK (kind IN ('removed_from_room', 'became_creator')),
  room_name text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  read_at timestamptz
);

CREATE INDEX notifications_membership_idx ON public.notifications (membership_id);

-- Nobody reads or writes it directly: no grant and no policy.
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.notifications FROM PUBLIC, anon, authenticated;

-- Kept 90 days, read or not (Philippe, 2026-12-28). Without a scheduled job: one person's
-- old ones are erased when they list theirs, before the answer, or receive one. It never
-- waits: rows held by another call are left to that call, or to the next time.
CREATE FUNCTION public.erase_old_notifications(p_member_id uuid)
RETURNS void
LANGUAGE sql
SECURITY DEFINER
SET search_path = ''
AS $$
  DELETE FROM public.notifications
  WHERE id IN (
    SELECT n.id
    FROM public.notifications n
    JOIN public.memberships m ON m.id = n.membership_id
    WHERE m.member_id = p_member_id
      AND n.created_at <= pg_catalog.clock_timestamp() - interval '90 days'
    FOR UPDATE OF n SKIP LOCKED
  );
$$;

CREATE FUNCTION public.notify_member()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  INSERT INTO public.notifications (membership_id, kind, room_name)
  SELECT NEW.id, CASE WHEN NEW.ended_at IS NULL THEN 'became_creator' ELSE 'removed_from_room' END, r.name
  FROM public.rooms r
  WHERE r.id = NEW.room_id;

  PERFORM public.erase_old_notifications(NEW.member_id);
  RETURN NULL;
END;
$$;

-- The change, not the result: someone who had already left and is then removed loses
-- nothing at that moment.
CREATE TRIGGER memberships_notify_trg
  AFTER UPDATE OF role, ended_at ON public.memberships
  FOR EACH ROW
  WHEN (
    (OLD.ended_at IS NULL AND NEW.end_reason = 'removed')
    OR (OLD.role = 'member' AND NEW.role = 'creator' AND NEW.ended_at IS NULL)
  )
  EXECUTE FUNCTION public.notify_member();

-- The newest 50 of the last 90 days. It writes, so it cannot run in a read-only transaction;
-- it filters too, since a row held by another call is not erased here. Once a membership has ended, only its removal is shown: the rest would
-- keep the name of a room they left.
CREATE FUNCTION public.list_notifications()
RETURNS TABLE (id uuid, kind text, room_name text, room_id uuid, created_at timestamptz, read_at timestamptz)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
BEGIN
  PERFORM public.erase_old_notifications(v_actor_id);

  RETURN QUERY
  SELECT n.id, n.kind, n.room_name, CASE WHEN m.ended_at IS NULL THEN m.room_id END, n.created_at, n.read_at
  FROM public.notifications n
  JOIN public.memberships m ON m.id = n.membership_id
  WHERE m.member_id = v_actor_id
    AND (m.ended_at IS NULL OR n.kind = 'removed_from_room')
    AND n.created_at > pg_catalog.clock_timestamp() - interval '90 days'
  ORDER BY n.created_at DESC, n.id
  LIMIT 50;
END;
$$;

-- By ID, so that the app never marks one it did not show. One that is not the caller's is
-- passed over like an unknown one.
CREATE FUNCTION public.mark_notifications_read(p_notification_ids uuid[])
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
BEGIN
  IF pg_catalog.cardinality(p_notification_ids) > 50 THEN
    RAISE EXCEPTION 'too_many_notifications' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  -- In one order, for two devices at once.
  PERFORM 1
  FROM public.notifications n
  JOIN public.memberships m ON m.id = n.membership_id
  WHERE n.id = ANY (p_notification_ids)
    AND m.member_id = v_actor_id
  ORDER BY n.id
  FOR UPDATE OF n;

  UPDATE public.notifications n
  SET read_at = pg_catalog.clock_timestamp()
  FROM public.memberships m
  WHERE m.id = n.membership_id
    AND n.id = ANY (p_notification_ids)
    AND m.member_id = v_actor_id
    AND n.read_at IS NULL;
END;
$$;

GRANT EXECUTE ON FUNCTION public.list_notifications() TO authenticated;
GRANT EXECUTE ON FUNCTION public.mark_notifications_read(uuid[]) TO authenticated;
