-- #183: someone Philippe has blocked loses every read and write at their next call,
-- not at the end of their access token (one hour at most).
--
-- Every policy and every operation reads the caller from current_actor_id(): it is the
-- only thing that changes. It fails closed: only an account that exists, is not deleted
-- and is not banned is a caller. Nothing is stored, so an unban works at once.
--
-- To undo by hand: put current_actor_id() back as in 20261222070000_room_permissions.sql,
-- with SECURITY INVOKER, then drop is_active_account(). No data is involved.

-- Elevated: no client reads auth.users. For the server only, since it answers about
-- anyone; `catalog` asks it before each search (second part of #183).
CREATE FUNCTION public.is_active_account(p_account_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM auth.users u
    WHERE u.id = p_account_id
      AND u.deleted_at IS NULL
      AND (u.banned_until IS NULL OR u.banned_until <= pg_catalog.now())
  );
$$;

GRANT EXECUTE ON FUNCTION public.is_active_account(uuid) TO service_role;

-- Elevated to call the function above, about the caller only. NULL without a person, or
-- for an anonymous sign-in, as before.
CREATE OR REPLACE FUNCTION public.current_actor_id()
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT CASE
    WHEN NULLIF(pg_catalog.current_setting('request.jwt.claims', true), '')::jsonb
      ->> 'is_anonymous' = 'true' THEN NULL
    WHEN public.is_active_account(auth.uid()) THEN auth.uid()
  END;
$$;

-- If this project does not let the owner read auth.users, nobody would get in: stop here
-- and change nothing.
DO $$
BEGIN
  IF public.is_active_account(pg_catalog.gen_random_uuid()) THEN
    RAISE EXCEPTION 'an unknown account is active';
  END IF;
END $$;
