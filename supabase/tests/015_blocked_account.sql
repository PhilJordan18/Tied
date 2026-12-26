-- #183: a blocked account loses everything at its next call, with its session still valid.
-- Synthetic records only; runs inside a rolled-back transaction.
--
-- The tables and the functions come from the database itself, so one added later is
-- checked too: a table must have a row for Noah below.

BEGIN;

SELECT plan(15);

-- Lina created room A, where Noah is a member. Noah created room B.
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('00000000-0000-4000-8000-0000000000f1', 'f1-block@example.test', '{"display_name":"Lina"}'),
  ('00000000-0000-4000-8000-0000000000f2', 'f2-block@example.test', '{"display_name":"Noah"}');
INSERT INTO public.works (id, kind, title) VALUES
  ('10000000-0000-4000-8000-0000000000f1', 'series', 'One'), ('10000000-0000-4000-8000-0000000000f2', 'series', 'Two');
INSERT INTO public.segments (work_id, season_number) VALUES ('10000000-0000-4000-8000-0000000000f1', 1);
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
SELECT ('20000000-0000-4000-8000-0000000000f' || n)::uuid, '10000000-0000-4000-8000-0000000000f1', 'regular', 1, n, n FROM generate_series(1, 3) n;
INSERT INTO public.editorial_relations (from_work_id, to_work_id, relation_type, verified_at)
VALUES ('10000000-0000-4000-8000-0000000000f1', '10000000-0000-4000-8000-0000000000f2', 'spin_off', now());
INSERT INTO public.rooms (id, name, creator_id) VALUES
  ('40000000-0000-4000-8000-0000000000f1', 'A', '00000000-0000-4000-8000-0000000000f1'),
  ('40000000-0000-4000-8000-0000000000f2', 'B', '00000000-0000-4000-8000-0000000000f2');
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at) VALUES
  ('50000000-0000-4000-8000-0000000000f1', '40000000-0000-4000-8000-0000000000f1', '00000000-0000-4000-8000-0000000000f1', 'creator', 'Lina', '2026-01-01'),
  ('50000000-0000-4000-8000-0000000000f2', '40000000-0000-4000-8000-0000000000f1', '00000000-0000-4000-8000-0000000000f2', 'member', 'Noah', '2026-01-01'),
  ('50000000-0000-4000-8000-0000000000f3', '40000000-0000-4000-8000-0000000000f2', '00000000-0000-4000-8000-0000000000f2', 'creator', 'Noah', '2026-01-01');

-- One statement as the person with these last two digits. Returns the rows, or the message
-- of the refusal.
CREATE FUNCTION pg_temp.as_(p_who text, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  v_rows text;
BEGIN
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', '00000000-0000-4000-8000-0000000000' || p_who, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-0000000000' || p_who, true);
  PERFORM set_config('role', 'authenticated', true);
  EXECUTE 'SELECT COALESCE(jsonb_agg(to_jsonb(q)), ''[]'') FROM (' || p_sql || ') q' INTO v_rows;
  PERFORM set_config('role', 'none', true);
  RETURN v_rows;
EXCEPTION WHEN OTHERS THEN
  RETURN SQLERRM;
END;
$$;
-- The tables a client can read, split by whether this person gets a row.
CREATE FUNCTION pg_temp.tables(p_who text, p_filled boolean) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(relname, ' ' ORDER BY relname) FROM (
    SELECT c.relname, pg_temp.as_(p_who, format('SELECT count(*) AS n FROM public.%I', c.relname)) AS n
    FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p', 'v')
      AND has_any_column_privilege('authenticated', c.oid, 'SELECT')
  ) t WHERE (n <> '[{"n": 0}]') = p_filled
$$;
-- The operations a client can call, called with nulls, split by whether the answer is
-- "you are not signed in". The two helpers of the policies answer with nothing instead.
CREATE FUNCTION pg_temp.operations(p_who text, p_refused boolean) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(proname, ' ' ORDER BY proname) FROM (
    SELECT p.proname, pg_temp.as_(p_who, format('SELECT * FROM public.%I(%s)', p.proname,
      (SELECT string_agg('NULL::' || format_type(t, NULL), ', ' ORDER BY n) FROM unnest(p.proargtypes::oid[]) WITH ORDINALITY a(t, n)))) AS answer
    FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND has_function_privilege('authenticated', p.oid, 'EXECUTE')
      AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e')
      AND p.proname NOT IN ('current_actor_id', 'my_active_room_ids')
  ) f WHERE (answer = 'not_authenticated') = p_refused
$$;
CREATE FUNCTION pg_temp.caller(p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.as_(p_who, 'SELECT right(public.current_actor_id()::text, 2) AS me, (SELECT count(*) FROM public.my_active_room_ids()) AS rooms')
$$;

SELECT pg_temp.as_('f1', $q$ SELECT * FROM public.propose_title('40000000-0000-4000-8000-0000000000f1', '10000000-0000-4000-8000-0000000000f1') $q$);
SELECT pg_temp.as_('f1', $q$ SELECT * FROM public.confirm_watch_session('40000000-0000-4000-8000-0000000000f1', '10000000-0000-4000-8000-0000000000f1', NULL, 'k',
  '{20000000-0000-4000-8000-0000000000f1}', '{50000000-0000-4000-8000-0000000000f1,50000000-0000-4000-8000-0000000000f2}', 1) $q$);

-- ---------------------------------------------------------------------------
-- 1. Before
-- ---------------------------------------------------------------------------

SELECT is(pg_temp.tables('f2', false), NULL, 'before: every table a client can read has a row for Noah');
SELECT is(pg_temp.operations('f2', true), NULL, 'before: no operation takes him for someone signed out');
SELECT is(pg_temp.caller('f2'), '[{"me": "f2", "rooms": 2}]', 'before: he is the caller, in two rooms');
CREATE TEMP TABLE lina AS SELECT pg_temp.tables('f1', true) AS filled, pg_temp.operations('f1', false) AS open;

-- ---------------------------------------------------------------------------
-- 2. Blocked, with the same session
-- ---------------------------------------------------------------------------

UPDATE auth.users SET banned_until = now() + interval '1000 years' WHERE id = '00000000-0000-4000-8000-0000000000f2';
SELECT is(pg_temp.tables('f2', true), NULL, 'blocked: no table gives a row, titles included');
SELECT is(pg_temp.operations('f2', false), NULL, 'blocked: every operation is refused, those of the room he created included');
SELECT is(pg_temp.caller('f2'), '[{"me": null, "rooms": 0}]', 'blocked: he is nobody, in no room');
SELECT is(
  ARRAY[pg_temp.as_('f2', $q$ SELECT * FROM public.set_my_display_name('Other') $q$), (SELECT display_name FROM public.profiles WHERE id = '00000000-0000-4000-8000-0000000000f2')],
  ARRAY['not_authenticated', 'Noah'], 'blocked: a correct write changes nothing'
);
SELECT is(
  (SELECT ROW (pg_temp.tables('f1', true), pg_temp.operations('f1', false)) = ROW (l.filled, l.open) FROM lina l), true, 'Lina keeps everything'
);

-- ---------------------------------------------------------------------------
-- 3. Unblocked, deleted, unknown
-- ---------------------------------------------------------------------------

UPDATE auth.users SET banned_until = 'infinity' WHERE id = '00000000-0000-4000-8000-0000000000f2';
SELECT is(pg_temp.caller('f2'), '[{"me": null, "rooms": 0}]', 'a block without an end');
UPDATE auth.users SET banned_until = NULL WHERE id = '00000000-0000-4000-8000-0000000000f2';
SELECT is(
  ARRAY[pg_temp.caller('f2'), pg_temp.tables('f2', false), pg_temp.operations('f2', true)], ARRAY['[{"me": "f2", "rooms": 2}]', NULL, NULL], 'unblocked: everything is back at once'
);
UPDATE auth.users SET banned_until = now() - interval '1 second' WHERE id = '00000000-0000-4000-8000-0000000000f2';
SELECT is(pg_temp.caller('f2'), '[{"me": "f2", "rooms": 2}]', 'a block that has ended by itself');
UPDATE auth.users SET banned_until = NULL, deleted_at = now() WHERE id = '00000000-0000-4000-8000-0000000000f2';
SELECT is(
  ARRAY[pg_temp.tables('f2', true), pg_temp.operations('f2', false), pg_temp.caller('f2')], ARRAY[NULL, NULL, '[{"me": null, "rooms": 0}]'], 'a deleted account has nothing'
);
SELECT is(
  ARRAY[pg_temp.tables('ff', true), pg_temp.operations('ff', false), pg_temp.caller('ff')], ARRAY[NULL, NULL, '[{"me": null, "rooms": 0}]'], 'a session without an account has nothing'
);

-- ---------------------------------------------------------------------------
-- 4. The question the server can ask about anyone
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY(SELECT public.is_active_account(i::uuid) FROM unnest(ARRAY['00000000-0000-4000-8000-0000000000f1', '00000000-0000-4000-8000-0000000000f2', '00000000-0000-4000-8000-0000000000ff', NULL]) i),
  ARRAY[true, false, false, false], 'active, deleted, unknown, nobody'
);
SELECT is(
  ARRAY(SELECT has_function_privilege(r, 'public.is_active_account(uuid)', 'EXECUTE') FROM unnest(ARRAY['anon', 'authenticated', 'service_role']) r),
  ARRAY[false, false, true], 'only the server asks'
);

SELECT * FROM finish();

ROLLBACK;
