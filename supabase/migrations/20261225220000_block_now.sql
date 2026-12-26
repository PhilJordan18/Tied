-- #183: someone Philippe has blocked loses every read and write at their next call,
-- not at the end of their access token (one hour at most).
--
-- Every policy and every operation reads the caller from current_actor_id(): it is
-- what changes, with one comparison in withdraw_title(). It fails closed: only an account
-- that exists, is not deleted and is not banned is a caller. Nothing is stored, so an unban
-- works at once.
--
-- To undo by hand: put current_actor_id() back as in 20261222070000_room_permissions.sql,
-- with SECURITY INVOKER, then drop is_active_account(). If `catalog` already asks it, put
-- `catalog` back first. withdraw_title() can stay. No data is involved.

-- Elevated: no client reads auth.users. For the server only, since it answers about
-- anyone; `catalog` will ask it before each request (second part of #183).
CREATE FUNCTION public.is_active_account(p_account_id uuid)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  RETURN EXISTS (
    SELECT 1
    FROM auth.users u
    WHERE u.id = p_account_id
      AND u.deleted_at IS NULL
      AND (u.banned_until IS NULL OR u.banned_until <= pg_catalog.now())
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.is_active_account(uuid) TO service_role;

-- Elevated to call the function above, about the caller only. NULL without a person, or
-- for an anonymous sign-in, as before. Both in plpgsql, which keeps their plan: in SQL, they
-- were planned again at each call, and Home took 9 ms more with twenty rooms.
CREATE OR REPLACE FUNCTION public.current_actor_id()
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  RETURN CASE
    WHEN NULLIF(pg_catalog.current_setting('request.jwt.claims', true), '')::jsonb
      ->> 'is_anonymous' = 'true' THEN NULL
    WHEN public.is_active_account(auth.uid()) THEN auth.uid()
  END;
END;
$$;

-- As in 20261224234500_current_title.sql, except for the comparison: the caller can now
-- become nobody while this waits for the room, and `<>` would then refuse nothing.
CREATE OR REPLACE FUNCTION public.withdraw_title(p_room_id uuid, p_entry_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_role text := public.lock_room_as_member(p_room_id);
  v_entry public.playlist_entries;
BEGIN
  SELECT * INTO v_entry
  FROM public.playlist_entries e
  WHERE e.id = p_entry_id
    AND e.room_id = p_room_id
    AND e.ended_at IS NULL;

  IF NOT FOUND THEN
    RETURN false;
  END IF;

  IF v_role <> 'creator' AND v_entry.proposer_id IS DISTINCT FROM public.current_actor_id() THEN
    RAISE EXCEPTION 'proposal_not_yours' USING ERRCODE = 'insufficient_privilege';
  END IF;

  IF public.playlist_entry_started(v_entry) THEN
    RAISE EXCEPTION 'title_already_started' USING ERRCODE = 'check_violation';
  END IF;

  DELETE FROM public.playlist_entries e WHERE e.id = p_entry_id;
  RETURN true;
END;
$$;

-- If this project does not let the owner read auth.users, or hides its rows, nobody would
-- get in: stop here and change nothing.
DO $$
BEGIN
  IF pg_catalog.row_security_active('auth.users') THEN
    RAISE EXCEPTION 'the rows of auth.users are hidden from this role';
  END IF;
  IF public.is_active_account(pg_catalog.gen_random_uuid()) THEN
    RAISE EXCEPTION 'an unknown account is active';
  END IF;
END $$;
