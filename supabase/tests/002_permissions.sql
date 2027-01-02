-- #73: what each kind of person can read and call.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(73);

-- ---------------------------------------------------------------------------
-- 1. Inventory: the exact list of what client roles hold
-- ---------------------------------------------------------------------------

-- One line per thing a client role can reach in `public`, and one per missing
-- protection. Extension functions (pgTAP may live here) are left out.
CREATE FUNCTION pg_temp.inventory() RETURNS SETOF text LANGUAGE sql AS $$
  WITH rel AS (
    SELECT c.oid, c.relname::text AS name, c.relkind, c.relrowsecurity, c.reloptions
    FROM pg_catalog.pg_class c
    WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p', 'v', 'm', 'f')
  ), fn AS (
    SELECT p.oid, p.oid::regprocedure::text AS name,
      pg_catalog.pg_get_function_result(p.oid) AS result, p.prosecdef, p.proconfig
    FROM pg_catalog.pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace
      AND NOT EXISTS (
        SELECT 1 FROM pg_catalog.pg_depend d
        WHERE d.classid = 'pg_catalog.pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e'
      )
  )
  SELECT 'read ' || rel.name || ': ' || string_agg(a.attname, ' ' ORDER BY a.attname)
  FROM rel JOIN pg_catalog.pg_attribute a ON a.attrelid = rel.oid AND a.attnum > 0 AND NOT a.attisdropped
  WHERE has_column_privilege('authenticated', rel.oid, a.attnum, 'SELECT')
  GROUP BY rel.name
  UNION ALL
  SELECT 'WHOLE TABLE ' || rel.name FROM rel WHERE has_table_privilege('authenticated', rel.oid, 'SELECT')
  UNION ALL
  SELECT 'WRITE ' || rel.name FROM rel
  WHERE has_table_privilege('authenticated', rel.oid, 'INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER,MAINTAIN')
     OR has_any_column_privilege('authenticated', rel.oid, 'INSERT,UPDATE,REFERENCES')
  UNION ALL
  SELECT 'ANON ' || rel.name FROM rel
  WHERE has_table_privilege('anon', rel.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER,MAINTAIN')
     OR has_any_column_privilege('anon', rel.oid, 'SELECT,INSERT,UPDATE,REFERENCES')
  UNION ALL
  SELECT 'NO ROW SECURITY ' || rel.name FROM rel WHERE rel.relkind IN ('r', 'p') AND NOT rel.relrowsecurity
  UNION ALL
  SELECT 'OWNER RIGHTS VIEW ' || rel.name FROM rel
  WHERE rel.relkind = 'v' AND NOT COALESCE(rel.reloptions && ARRAY['security_invoker=true', 'security_invoker=on'], false)
  UNION ALL
  SELECT 'READABLE MATERIALIZED VIEW ' || rel.name FROM rel
  WHERE rel.relkind = 'm' AND has_any_column_privilege('authenticated', rel.oid, 'SELECT')
  UNION ALL
  SELECT 'SEQUENCE ' || c.relname FROM pg_catalog.pg_class c
  WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'S'
    AND (has_sequence_privilege('authenticated', c.oid, 'USAGE,SELECT,UPDATE')
      OR has_sequence_privilege('anon', c.oid, 'USAGE,SELECT,UPDATE'))
  UNION ALL
  SELECT 'call ' || fn.name || ' -> ' || fn.result FROM fn WHERE has_function_privilege('authenticated', fn.oid, 'EXECUTE')
  UNION ALL
  SELECT 'OPEN FUNCTION ' || fn.name FROM fn
  WHERE has_function_privilege('anon', fn.oid, 'EXECUTE') OR has_function_privilege('public', fn.oid, 'EXECUTE')
  UNION ALL
  SELECT 'NO SEARCH PATH ' || fn.name FROM fn
  WHERE fn.prosecdef AND NOT COALESCE(fn.proconfig @> ARRAY['search_path=""'], false)
$$;

-- What the inventory reports in addition once `p_sql` has run; `p_sql` is undone.
CREATE FUNCTION pg_temp.reported_after(p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  v_before text[] := ARRAY(SELECT pg_temp.inventory());
  v_new text;
BEGIN
  EXECUTE p_sql;
  SELECT string_agg(i, ', ' ORDER BY i COLLATE "C") INTO v_new FROM pg_temp.inventory() i WHERE i <> ALL (v_before);
  RAISE EXCEPTION USING ERRCODE = 'P0999', MESSAGE = COALESCE(v_new, 'nothing');
EXCEPTION WHEN SQLSTATE 'P0999' THEN
  RETURN SQLERRM;
END;
$$;

SELECT set_eq(
  $$ SELECT pg_temp.inventory() $$,
  ARRAY[
    'read profiles: display_name id',
    'read rooms: archived_at created_at id name',
    'read memberships: display_name_snapshot end_reason ended_at id member_id role room_id started_at',
    'read works: airing first_date id kind original_title poster_path title title_fr',
    'read segments: id is_specials part_number season_number title work_id',
    'read episodes: air_date episode_number id kind ordinal runtime_minutes season_number segment_id title work_id',
    'read editorial_relations: from_work_id relation_type to_work_id verified_at',
    'read playlist_entries: created_at id position proposer_display_name_snapshot room_id work_id',
    'read collective_cycles: closed_at cycle_number id room_id started_at work_id',
    'read watch_sessions: confirmed_at cycle_id id room_id work_id',
    'read watch_session_episodes: episode_id session_id work_id',
    'read watch_session_attendees: display_name_snapshot room_id session_id',
    'read viewings: catch_up_target_viewing_id created_at cycle_id id kind member_id membership_id room_id work_id',
    'read viewing_episode_coverage: episode_id recorded_at source viewing_id work_id',
    'call current_actor_id() -> uuid',
    'call my_active_room_ids() -> SETOF uuid',
    'call list_room_members(uuid) -> TABLE(membership_id uuid, member_id uuid, display_name text, role text, started_at timestamp with time zone)',
    'call get_cycle_progress(uuid) -> TABLE(membership_id uuid, member_id uuid, display_name text, covered_episode_ids uuid[], outstanding_episode_ids uuid[])',
    'call get_cycle_resume(uuid) -> integer',
    'call create_room(text,text) -> TABLE(id uuid, name text, created_at timestamp with time zone)',
    'call create_invitation(uuid) -> TABLE(id uuid, token text, created_at timestamp with time zone, expires_at timestamp with time zone)',
    'call list_invitations(uuid) -> TABLE(id uuid, created_at timestamp with time zone, expires_at timestamp with time zone, state text)',
    'call revoke_invitation(uuid) -> TABLE(id uuid, created_at timestamp with time zone, expires_at timestamp with time zone, state text)',
    'call preview_invitation(text) -> TABLE(room_name text, inviter_name text, expires_at timestamp with time zone, state text, room_id uuid)',
    'call request_to_join(text) -> TABLE(state text, room_id uuid, request_id uuid, requested_at timestamp with time zone)',
    'call my_join_requests() -> TABLE(id uuid, room_name text, requested_at timestamp with time zone)',
    'call list_join_requests(uuid) -> TABLE(id uuid, display_name text, requested_at timestamp with time zone)',
    'call answer_join_request(uuid,boolean,text) -> TABLE(id uuid, outcome text)',
    'call remove_member(uuid,uuid) -> TABLE(membership_id uuid, ended_at timestamp with time zone)',
    'call leave_room(uuid,uuid) -> TABLE(membership_id uuid, ended_at timestamp with time zone)',
    'call hand_over_room(uuid,uuid,uuid) -> TABLE(membership_id uuid, ended_at timestamp with time zone)',
    'call close_room(uuid,uuid) -> TABLE(membership_id uuid, ended_at timestamp with time zone)',
    'call request_archive(uuid,uuid,text) -> TABLE(request_id uuid, state text)',
    'call answer_archive_request(uuid,boolean) -> TABLE(request_id uuid, state text)',
    'call cancel_archive_request(uuid) -> TABLE(request_id uuid, state text)',
    'call archive_room(uuid,uuid) -> TABLE(room_id uuid, archived_at timestamp with time zone)',
    'call get_archive_request(uuid) -> TABLE(request_id uuid, state text, requested_at timestamp with time zone, requested_by_name text, requested_by_me boolean, closed_at timestamp with time zone, agreed_by_name text, agreed_by_me boolean)',
    'call list_notifications() -> TABLE(id uuid, kind text, room_name text, room_id uuid, created_at timestamp with time zone, read_at timestamp with time zone)',
    'call mark_notifications_read(uuid[]) -> void',
    'call set_my_display_name(text) -> TABLE(id uuid, display_name text)',
    'call start_room_rewatch(uuid,uuid) -> TABLE(cycle_id uuid, cycle_number integer, started_at timestamp with time zone, already_started boolean)',
    'call confirm_watch_session(uuid,uuid,uuid,text,uuid[],uuid[],integer) -> TABLE(session_id uuid, cycle_id uuid, confirmed_at timestamp with time zone, episode_ids uuid[], attendee_names text[], resume_ordinal integer, already_recorded boolean)',
    'call get_confirmation(uuid,text) -> uuid',
    'call get_last_attendees(uuid) -> TABLE(membership_id uuid)',
    'call list_room_sessions(uuid,uuid) -> TABLE(session_id uuid, work_id uuid, cycle_id uuid, cycle_number integer, confirmed_at timestamp with time zone, episode_ordinals integer[], attended boolean, other_attendee_names text[], revision integer, corrected_by_name text, corrected_at timestamp with time zone, attendee_membership_ids uuid[], can_correct boolean, former_attendee_names text[], previous_episode_ordinals integer[], previous_attended boolean, previous_other_attendee_names text[])',
    'call correct_watch_session(uuid,uuid[],uuid[],integer,text) -> TABLE(session_id uuid, revision integer, episode_ids uuid[], attendee_names text[], resume_ordinal integer, already_recorded boolean)',
    'call preview_session_correction(uuid,uuid[],uuid[],integer) -> TABLE(resume_ordinal integer, membership_id uuid, display_name text, entering_ordinals integer[], leaving_ordinals integer[])',
    'call list_session_corrections(uuid) -> TABLE(revision integer, corrected_by_name text, corrected_at timestamp with time zone, episode_ordinals_before integer[], episode_ordinals_after integer[], attended_before boolean, other_attendee_names_before text[], attended_after boolean, other_attendee_names_after text[])',
    'call delete_watch_session(uuid,integer) -> TABLE(session_id uuid, resume_ordinal integer, already_deleted boolean)',
    'call preview_session_deletion(uuid,integer) -> TABLE(resume_before integer, resume_after integer, state_before text, state_after text, is_current_title boolean, was_only_session boolean, membership_id uuid, display_name text, removed_ordinals integer[], entering_ordinals integer[], leaving_ordinals integer[])',
    'call list_deleted_sessions(uuid) -> TABLE(session_id uuid, work_id uuid, cycle_number integer, confirmed_at timestamp with time zone, deleted_by_name text, deleted_at timestamp with time zone, episode_ordinals integer[], attended boolean, other_attendee_names text[], former_attendee_names text[], revision integer)',
    'call list_viewings(uuid) -> TABLE(viewing_id uuid, viewing_number integer, kind text, room_id uuid, room_name text, cycle_number integer, first_recorded_at timestamp with time zone, last_recorded_at timestamp with time zone, episode_ids uuid[], missed_episode_ids uuid[], rating integer, can_rate boolean)',
    'call rate_viewing(uuid,integer) -> void',
    'call record_solo_viewing(uuid,uuid[],text,uuid,uuid) -> TABLE(viewing_id uuid, episode_ids uuid[], added_episode_ids uuid[], already_recorded boolean)',
    'call set_library_status(uuid,text) -> void',
    'call remove_from_library(uuid) -> boolean',
    'call add_rewatch_reminder(uuid) -> void',
    'call remove_rewatch_reminder(uuid) -> boolean',
    'call list_rewatch_reminders(uuid) -> TABLE(work_id uuid)',
    'call list_library(uuid) -> TABLE(work_id uuid, status text, seen_count integer, episode_count integer)',
    'call list_resumes() -> TABLE(room_id uuid, room_name text, member_count integer, work_id uuid, cycle_id uuid, state text, resume_ordinal integer, missed_ordinals integer[], next_entry_id uuid, next_work_id uuid, last_activity_at timestamp with time zone, signal text, new_episode_count integer, title_activity_at timestamp with time zone)',
    'call list_catch_ups() -> TABLE(room_id uuid, work_id uuid, cycle_id uuid, episode_ids uuid[], episode_ordinals integer[], dropped boolean)',
    'call propose_title(uuid,uuid) -> TABLE(entry_id uuid, "position" integer, created_at timestamp with time zone, already_proposed boolean)',
    'call withdraw_title(uuid,uuid) -> boolean',
    'call list_playlist(uuid) -> TABLE(entry_id uuid, work_id uuid, proposer_display_name text, created_at timestamp with time zone, proposed_by_me boolean, can_withdraw boolean, can_stop boolean, state text)',
    'call start_title(uuid,uuid) -> TABLE(entry_id uuid, started_at timestamp with time zone, already_started boolean)',
    'call stop_title(uuid,uuid,boolean) -> boolean',
    'call move_title(uuid,uuid,uuid) -> void',
    'call freeze_playlist(uuid,uuid[]) -> void',
    'call unfreeze_playlist(uuid,uuid) -> boolean',
    'call get_playlist_freeze(uuid) -> TABLE(freeze_id uuid, frozen_entry_ids uuid[], frozen_by_name text, frozen_at timestamp with time zone, unfrozen_by_name text, unfrozen_at timestamp with time zone)',
    'call list_playlist_groups(uuid) -> TABLE(entry_id uuid, group_number integer)',
    'call reorder_playlist(uuid,uuid[],uuid[]) -> void',
    'call get_current_title(uuid) -> TABLE(entry_id uuid, work_id uuid, proposer_display_name text, started_at timestamp with time zone, cycle_id uuid, resume_ordinal integer, state text)'
  ],
  'client roles hold exactly the reviewed columns and functions, with what they return'
);

SELECT is(
  pg_temp.reported_after($q$ CREATE TABLE public.t_open (id integer) $q$),
  'NO ROW SECURITY t_open',
  'the inventory reports a table without row-level security'
);
SELECT is(
  pg_temp.reported_after($q$ ALTER TABLE public.viewings DISABLE ROW LEVEL SECURITY $q$),
  'NO ROW SECURITY viewings',
  'the inventory reports row-level security switched off'
);
SELECT is(
  pg_temp.reported_after($q$ GRANT EXECUTE ON FUNCTION public.backfill_profiles() TO PUBLIC $q$),
  'OPEN FUNCTION backfill_profiles(), call backfill_profiles() -> integer',
  'the inventory reports a function open to everyone'
);
SELECT is(
  pg_temp.reported_after($q$ GRANT EXECUTE ON FUNCTION public.start_next_cycle(uuid, uuid, uuid) TO authenticated $q$),
  'call start_next_cycle(uuid,uuid,uuid) -> uuid',
  'the inventory reports a version that takes a caller ID'
);
SELECT is(
  pg_temp.reported_after($q$ GRANT SELECT (proposer_id) ON public.playlist_entries TO authenticated $q$),
  'read playlist_entries: created_at id position proposer_display_name_snapshot proposer_id room_id work_id',
  'the inventory reports an extra column'
);
SELECT is(
  pg_temp.reported_after($q$ GRANT UPDATE (name) ON public.rooms TO authenticated $q$),
  'WRITE rooms',
  'the inventory reports a direct write'
);
SELECT is(
  pg_temp.reported_after($q$ GRANT SELECT (id) ON public.rooms TO anon $q$),
  'ANON rooms',
  'the inventory reports a column open without a session'
);
SELECT is(
  pg_temp.reported_after($q$ DROP FUNCTION public.get_cycle_resume(uuid); CREATE FUNCTION public.get_cycle_resume(uuid, OUT n integer, OUT confirmed_by uuid) LANGUAGE sql AS 'SELECT 1, NULL::uuid'; GRANT EXECUTE ON FUNCTION public.get_cycle_resume(uuid) TO authenticated $q$),
  'call get_cycle_resume(uuid) -> record',
  'the inventory reports a function that returns something more'
);
SELECT is(
  pg_temp.reported_after($q$ CREATE VIEW public.v_open AS SELECT * FROM public.rooms $q$),
  'OWNER RIGHTS VIEW v_open',
  'the inventory reports a view with its owner''s rights'
);
SELECT is(
  pg_temp.reported_after($q$ CREATE FUNCTION public.f_open() RETURNS integer LANGUAGE sql SECURITY DEFINER AS 'SELECT 1' $q$),
  'NO SEARCH PATH f_open()',
  'the inventory reports an elevated function without a fixed search_path'
);

-- ---------------------------------------------------------------------------
-- 2. People and records
-- ---------------------------------------------------------------------------

-- Lina created room A; Noah and Phil are members. Omar created room B. Zoe is in
-- no room. Ann signed in anonymously, and is a member of room A on purpose: only
-- the anonymous sign-in can explain a refusal.
INSERT INTO auth.users (id, email, raw_user_meta_data)
VALUES
  ('00000000-0000-4000-8000-000000000031', 'p-lina@example.test', '{"display_name":"Lina"}'),
  ('00000000-0000-4000-8000-000000000032', 'p-noah@example.test', '{"display_name":"Noah"}'),
  ('00000000-0000-4000-8000-000000000033', 'p-phil@example.test', '{"display_name":"Phil"}'),
  ('00000000-0000-4000-8000-000000000034', 'p-zoe@example.test', '{"display_name":"Zoe"}'),
  ('00000000-0000-4000-8000-000000000035', 'p-omar@example.test', '{"display_name":"Omar"}'),
  ('00000000-0000-4000-8000-000000000036', NULL, '{"display_name":"Ann"}');

INSERT INTO public.works (id, kind, title)
VALUES ('10000000-0000-4000-8000-000000000031', 'series', 'Series'), ('10000000-0000-4000-8000-000000000032', 'series', 'Other');
INSERT INTO public.segments (work_id, season_number) VALUES ('10000000-0000-4000-8000-000000000031', 1);
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
SELECT ('20000000-0000-4000-8000-0000000003' || lpad(n::text, 2, '0'))::uuid, '10000000-0000-4000-8000-000000000031', 'regular', 1, n, n
FROM generate_series(1, 8) n;
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
VALUES ('20000000-0000-4000-8000-000000000390', '10000000-0000-4000-8000-000000000031', 'special', 0, 1, NULL), ('20000000-0000-4000-8000-000000000391', '10000000-0000-4000-8000-000000000032', 'regular', 1, 1, 1);
INSERT INTO public.editorial_relations (from_work_id, to_work_id, relation_type, verified_at)
VALUES ('10000000-0000-4000-8000-000000000031', '10000000-0000-4000-8000-000000000032', 'spin_off', now());
INSERT INTO public.external_mappings (entity_type, work_id, provider, external_kind, external_id, source, fetched_at)
VALUES ('work', '10000000-0000-4000-8000-000000000031', 'wikidata', 'item', 'Q-permissions', 'synthetic', now());

INSERT INTO public.rooms (id, name, creator_id)
VALUES ('40000000-0000-4000-8000-000000000031', 'Room A', '00000000-0000-4000-8000-000000000031'), ('40000000-0000-4000-8000-000000000032', 'Room B', '00000000-0000-4000-8000-000000000035');
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at)
VALUES
  ('50000000-0000-4000-8000-000000000031', '40000000-0000-4000-8000-000000000031', '00000000-0000-4000-8000-000000000031', 'creator', 'Lina', '2026-12-20T18:00:00Z'),
  ('50000000-0000-4000-8000-000000000032', '40000000-0000-4000-8000-000000000031', '00000000-0000-4000-8000-000000000032', 'member', 'Noah', '2026-12-20T18:01:00Z'),
  ('50000000-0000-4000-8000-000000000033', '40000000-0000-4000-8000-000000000031', '00000000-0000-4000-8000-000000000033', 'member', 'Phil', '2026-12-20T18:02:00Z'),
  ('50000000-0000-4000-8000-000000000035', '40000000-0000-4000-8000-000000000032', '00000000-0000-4000-8000-000000000035', 'creator', 'Omar', '2026-12-20T18:00:00Z'),
  ('50000000-0000-4000-8000-000000000036', '40000000-0000-4000-8000-000000000031', '00000000-0000-4000-8000-000000000036', 'member', 'Ann', '2026-12-20T18:03:00Z');
INSERT INTO public.invitations (room_id, issuer_id, token_hash, expires_at)
VALUES ('40000000-0000-4000-8000-000000000031', '00000000-0000-4000-8000-000000000031', repeat('d', 64), now() + interval '7 days');
INSERT INTO public.playlist_entries (room_id, work_id, proposer_id, proposer_display_name_snapshot, position)
VALUES ('40000000-0000-4000-8000-000000000031', '10000000-0000-4000-8000-000000000031', '00000000-0000-4000-8000-000000000031', 'Lina', 1);
INSERT INTO public.collective_cycles (id, room_id, work_id, cycle_number)
VALUES ('70000000-0000-4000-8000-000000000031', '40000000-0000-4000-8000-000000000031', '10000000-0000-4000-8000-000000000031', 1), ('70000000-0000-4000-8000-000000000032', '40000000-0000-4000-8000-000000000032', '10000000-0000-4000-8000-000000000031', 1);

-- Runs one statement as a person, or without a session when the ID is NULL.
-- Returns the rows, or the whole error as the API would give it.
CREATE FUNCTION pg_temp.run_as(p_person uuid, p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_rows jsonb;
  v_code text; v_message text; v_detail text; v_hint text;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN p_person IS NULL THEN '' ELSE
    jsonb_build_object('sub', p_person, 'role', 'authenticated', 'is_anonymous', p_person = '00000000-0000-4000-8000-000000000036')::text END, true);
  PERFORM set_config('request.jwt.claim.sub', COALESCE(p_person::text, ''), true);
  PERFORM set_config('role', CASE WHEN p_person IS NULL THEN 'anon' ELSE 'authenticated' END, true);
  IF p_sql ~* '^\s*(select|table)\y' THEN
    EXECUTE 'SELECT COALESCE(jsonb_agg(to_jsonb(q)), ''[]'') FROM (' || p_sql || ') q' INTO v_rows;
  ELSE
    EXECUTE p_sql;
    v_rows := '"done"';
  END IF;
  PERFORM set_config('role', 'none', true);
  RETURN v_rows;
EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_code = RETURNED_SQLSTATE, v_message = MESSAGE_TEXT,
    v_detail = PG_EXCEPTION_DETAIL, v_hint = PG_EXCEPTION_HINT;
  RETURN jsonb_build_object('code', v_code, 'message', v_message, 'detail', v_detail, 'hint', v_hint);
END;
$$;
CREATE FUNCTION pg_temp.refusal(p_message text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('code', '42501', 'message', p_message, 'detail', '', 'hint', '')
$$;

-- Every surface, read by one person: number of rows, or the refusal.
CREATE FUNCTION pg_temp.seen_by(p_person uuid) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_object_agg(s.name, CASE WHEN jsonb_typeof(r) = 'array' THEN to_jsonb(jsonb_array_length(r))
    ELSE to_jsonb((r ->> 'code') || ' ' || (r ->> 'message')) END)
  FROM (VALUES
    ('profiles', 'SELECT id FROM public.profiles'),
    ('rooms', 'SELECT id FROM public.rooms'),
    ('memberships', 'SELECT id FROM public.memberships'),
    ('playlist', 'SELECT id FROM public.playlist_entries'),
    ('cycles', 'SELECT id FROM public.collective_cycles'),
    ('sessions', 'SELECT id FROM public.watch_sessions'),
    ('session episodes', 'SELECT episode_id FROM public.watch_session_episodes'),
    ('attendees', 'SELECT display_name_snapshot FROM public.watch_session_attendees'),
    ('viewings', 'SELECT id FROM public.viewings'),
    ('coverage', 'SELECT episode_id FROM public.viewing_episode_coverage'),
    ('works', $q$ SELECT id FROM public.works WHERE id = '10000000-0000-4000-8000-000000000031' $q$),
    ('segments', $q$ SELECT id FROM public.segments WHERE work_id = '10000000-0000-4000-8000-000000000031' $q$),
    ('episodes', $q$ SELECT id FROM public.episodes WHERE work_id = '10000000-0000-4000-8000-000000000031' $q$),
    ('relations', $q$ SELECT to_work_id FROM public.editorial_relations WHERE from_work_id = '10000000-0000-4000-8000-000000000031' $q$),
    ('invitations', 'SELECT id FROM public.invitations'),
    ('mappings', 'SELECT id FROM public.external_mappings'),
    ('members()', $q$ SELECT * FROM public.list_room_members('40000000-0000-4000-8000-000000000031') $q$),
    ('progress()', $q$ SELECT * FROM public.get_cycle_progress('70000000-0000-4000-8000-000000000031') $q$),
    ('resume()', $q$ SELECT public.get_cycle_resume('70000000-0000-4000-8000-000000000031') $q$),
    ('history()', $q$ SELECT * FROM public.list_room_sessions('40000000-0000-4000-8000-000000000031', NULL) $q$),
    ('playlist()', $q$ SELECT * FROM public.list_playlist('40000000-0000-4000-8000-000000000031') $q$),
    -- Without effect for a member either: an unknown title, an unknown entry.
    ('propose()', $q$ SELECT * FROM public.propose_title('40000000-0000-4000-8000-000000000031', '99999999-0000-4000-8000-000000000000') $q$),
    ('withdraw()', $q$ SELECT public.withdraw_title('40000000-0000-4000-8000-000000000031', '99999999-0000-4000-8000-000000000000') $q$),
    ('current()', $q$ SELECT * FROM public.get_current_title('40000000-0000-4000-8000-000000000031') $q$),
    ('start()', $q$ SELECT * FROM public.start_title('40000000-0000-4000-8000-000000000031', '99999999-0000-4000-8000-000000000000') $q$),
    ('stop()', $q$ SELECT public.stop_title('40000000-0000-4000-8000-000000000031', '99999999-0000-4000-8000-000000000000', true) $q$),
    ('move()', $q$ SELECT public.move_title('40000000-0000-4000-8000-000000000031', '99999999-0000-4000-8000-000000000000', NULL) $q$)
  ) s(name, sql), LATERAL pg_temp.run_as(p_person, s.sql) r
$$;

-- ---------------------------------------------------------------------------
-- 3. Operations, with the caller from Auth
-- ---------------------------------------------------------------------------

SELECT is(jsonb_typeof(pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT public.confirm_watch_session('40000000-0000-4000-8000-000000000031', '10000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031', 'a1', ARRAY['20000000-0000-4000-8000-000000000301','20000000-0000-4000-8000-000000000302','20000000-0000-4000-8000-000000000303']::uuid[], ARRAY['50000000-0000-4000-8000-000000000031','50000000-0000-4000-8000-000000000032','50000000-0000-4000-8000-000000000033']::uuid[], 1) AS id $q$)), 'array', 'the creator confirms a session');
SELECT is(jsonb_typeof(pg_temp.run_as('00000000-0000-4000-8000-000000000032', $q$ SELECT public.confirm_watch_session('40000000-0000-4000-8000-000000000031', '10000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031', 'a2', ARRAY['20000000-0000-4000-8000-000000000304','20000000-0000-4000-8000-000000000305']::uuid[], ARRAY['50000000-0000-4000-8000-000000000031','50000000-0000-4000-8000-000000000032']::uuid[], 4) AS id $q$)), 'array', 'a member confirms a session');
SELECT is(jsonb_typeof(pg_temp.run_as('00000000-0000-4000-8000-000000000035', $q$ SELECT public.confirm_watch_session('40000000-0000-4000-8000-000000000032', '10000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000032', 'b1', ARRAY['20000000-0000-4000-8000-000000000301']::uuid[], ARRAY['50000000-0000-4000-8000-000000000035']::uuid[], 1) AS id $q$)), 'array', 'the creator of another room confirms a session there');
SELECT is(jsonb_typeof(pg_temp.run_as('00000000-0000-4000-8000-000000000033', $q$ SELECT public.record_solo_viewing('10000000-0000-4000-8000-000000000031', ARRAY['20000000-0000-4000-8000-000000000304','20000000-0000-4000-8000-000000000390']::uuid[], 'p1', '70000000-0000-4000-8000-000000000031') AS id $q$)), 'array', 'a member records a linked catch-up');
SELECT is(jsonb_typeof(pg_temp.run_as('00000000-0000-4000-8000-000000000033', $q$ SELECT public.record_solo_viewing('10000000-0000-4000-8000-000000000031', ARRAY['20000000-0000-4000-8000-000000000305','20000000-0000-4000-8000-000000000306']::uuid[], 'p2') AS id $q$)), 'array', 'a member records a solo viewing without a link');
SELECT is(jsonb_typeof(pg_temp.run_as('00000000-0000-4000-8000-000000000034', $q$ SELECT public.record_solo_viewing('10000000-0000-4000-8000-000000000031', ARRAY['20000000-0000-4000-8000-000000000307']::uuid[], 'z1') AS id $q$)), 'array', 'someone in no room records a solo viewing');
SELECT is(
  (SELECT string_agg(m.member_id::text, ' ') FROM public.watch_sessions s JOIN public.memberships m ON m.id = s.confirmed_by_membership_id WHERE s.confirmation_key = 'a2'),
  '00000000-0000-4000-8000-000000000032',
  'the confirmer is the person of the session, not a parameter'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000034', $q$ SELECT public.record_solo_viewing('10000000-0000-4000-8000-000000000031', ARRAY[NULL]::uuid[], 'z2') $q$) ->> 'message',
  'episodes_required',
  'a solo viewing without an episode is refused'
);

-- ---------------------------------------------------------------------------
-- 4. Reads, by kind of person
-- ---------------------------------------------------------------------------

SELECT is(
  pg_temp.seen_by('00000000-0000-4000-8000-000000000031'),
  '{"profiles": 1, "rooms": 1, "memberships": 1, "playlist": 1, "cycles": 1, "sessions": 2, "session episodes": 5, "attendees": 5, "viewings": 1, "coverage": 5, "works": 1, "segments": 1, "episodes": 9, "relations": 1, "invitations": "42501 permission denied for table invitations", "mappings": "42501 permission denied for table external_mappings", "members()": 4, "progress()": 4, "resume()": 1, "playlist()": 1, "propose()": "22023 work_unavailable", "withdraw()": 1, "history()": 2, "current()": 0, "start()": "22023 proposal_unavailable", "stop()": 1, "move()": "22023 proposal_unavailable"}'::jsonb,
  'creator: her room, her own history, the catalog'
);
SELECT is(
  pg_temp.seen_by('00000000-0000-4000-8000-000000000032'),
  '{"profiles": 1, "rooms": 1, "memberships": 1, "playlist": 1, "cycles": 1, "sessions": 2, "session episodes": 5, "attendees": 5, "viewings": 1, "coverage": 5, "works": 1, "segments": 1, "episodes": 9, "relations": 1, "invitations": "42501 permission denied for table invitations", "mappings": "42501 permission denied for table external_mappings", "members()": 4, "progress()": 4, "resume()": 1, "playlist()": 1, "propose()": "22023 work_unavailable", "withdraw()": 1, "history()": 2, "current()": 0, "start()": "22023 proposal_unavailable", "stop()": 1, "move()": "22023 proposal_unavailable"}'::jsonb,
  'member: the same surfaces as the creator'
);
SELECT is(
  pg_temp.seen_by('00000000-0000-4000-8000-000000000033'),
  '{"profiles": 1, "rooms": 1, "memberships": 1, "playlist": 1, "cycles": 1, "sessions": 2, "session episodes": 5, "attendees": 5, "viewings": 3, "coverage": 7, "works": 1, "segments": 1, "episodes": 9, "relations": 1, "invitations": "42501 permission denied for table invitations", "mappings": "42501 permission denied for table external_mappings", "members()": 4, "progress()": 4, "resume()": 1, "playlist()": 1, "propose()": "22023 work_unavailable", "withdraw()": 1, "history()": 2, "current()": 0, "start()": "22023 proposal_unavailable", "stop()": 1, "move()": "22023 proposal_unavailable"}'::jsonb,
  'member: only his own viewings, solo ones included'
);
SELECT is(
  pg_temp.seen_by('00000000-0000-4000-8000-000000000034'),
  '{"profiles": 1, "rooms": 0, "memberships": 0, "playlist": 0, "cycles": 0, "sessions": 0, "session episodes": 0, "attendees": 0, "viewings": 1, "coverage": 1, "works": 1, "segments": 1, "episodes": 9, "relations": 1, "invitations": "42501 permission denied for table invitations", "mappings": "42501 permission denied for table external_mappings", "members()": "42501 room_unavailable", "progress()": "42501 room_unavailable", "resume()": "42501 room_unavailable", "playlist()": "42501 room_unavailable", "propose()": "42501 room_unavailable", "withdraw()": "42501 room_unavailable", "history()": "42501 room_unavailable", "current()": "42501 room_unavailable", "start()": "42501 room_unavailable", "stop()": "42501 room_unavailable", "move()": "42501 room_unavailable"}'::jsonb,
  'non-member: nothing of any room'
);
SELECT is(
  pg_temp.seen_by('00000000-0000-4000-8000-000000000035'),
  '{"profiles": 1, "rooms": 1, "memberships": 1, "playlist": 0, "cycles": 1, "sessions": 1, "session episodes": 1, "attendees": 1, "viewings": 1, "coverage": 1, "works": 1, "segments": 1, "episodes": 9, "relations": 1, "invitations": "42501 permission denied for table invitations", "mappings": "42501 permission denied for table external_mappings", "members()": "42501 room_unavailable", "progress()": "42501 room_unavailable", "resume()": "42501 room_unavailable", "playlist()": "42501 room_unavailable", "propose()": "42501 room_unavailable", "withdraw()": "42501 room_unavailable", "history()": "42501 room_unavailable", "current()": "42501 room_unavailable", "start()": "42501 room_unavailable", "stop()": "42501 room_unavailable", "move()": "42501 room_unavailable"}'::jsonb,
  'creator of another room: his room only'
);
SELECT is(
  pg_temp.seen_by('00000000-0000-4000-8000-000000000036'),
  '{"profiles": 0, "rooms": 0, "memberships": 0, "playlist": 0, "cycles": 0, "sessions": 0, "session episodes": 0, "attendees": 0, "viewings": 0, "coverage": 0, "works": 0, "segments": 0, "episodes": 0, "relations": 0, "invitations": "42501 permission denied for table invitations", "mappings": "42501 permission denied for table external_mappings", "members()": "42501 not_authenticated", "progress()": "42501 not_authenticated", "resume()": "42501 not_authenticated", "playlist()": "42501 not_authenticated", "propose()": "42501 not_authenticated", "withdraw()": "42501 not_authenticated", "history()": "42501 not_authenticated", "current()": "42501 not_authenticated", "start()": "42501 not_authenticated", "stop()": "42501 not_authenticated", "move()": "42501 not_authenticated"}'::jsonb,
  'anonymous sign-in: nothing, although she is a member'
);
SELECT is(
  pg_temp.seen_by(NULL),
  '{"profiles": "42501 permission denied for table profiles", "rooms": "42501 permission denied for table rooms", "memberships": "42501 permission denied for table memberships", "playlist": "42501 permission denied for table playlist_entries", "cycles": "42501 permission denied for table collective_cycles", "sessions": "42501 permission denied for table watch_sessions", "session episodes": "42501 permission denied for table watch_session_episodes", "attendees": "42501 permission denied for table watch_session_attendees", "viewings": "42501 permission denied for table viewings", "coverage": "42501 permission denied for table viewing_episode_coverage", "works": "42501 permission denied for table works", "segments": "42501 permission denied for table segments", "episodes": "42501 permission denied for table episodes", "relations": "42501 permission denied for table editorial_relations", "invitations": "42501 permission denied for table invitations", "mappings": "42501 permission denied for table external_mappings", "members()": "42501 permission denied for function list_room_members", "progress()": "42501 permission denied for function get_cycle_progress", "resume()": "42501 permission denied for function get_cycle_resume", "playlist()": "42501 permission denied for function list_playlist", "propose()": "42501 permission denied for function propose_title", "withdraw()": "42501 permission denied for function withdraw_title", "history()": "42501 permission denied for function list_room_sessions", "current()": "42501 permission denied for function get_current_title", "start()": "42501 permission denied for function start_title", "stop()": "42501 permission denied for function stop_title", "move()": "42501 permission denied for function move_title"}'::jsonb,
  'without a session: refused everywhere'
);

-- ---------------------------------------------------------------------------
-- 5. Refused operations, and one answer for what does not exist
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[
    pg_temp.run_as('00000000-0000-4000-8000-000000000034', $q$ SELECT * FROM public.list_room_members('40000000-0000-4000-8000-000000000031') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000034', $q$ SELECT * FROM public.get_cycle_progress('70000000-0000-4000-8000-000000000031') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000034', $q$ SELECT public.get_cycle_resume('70000000-0000-4000-8000-000000000031') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000034', $q$ SELECT * FROM public.start_room_rewatch('40000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000034', $q$ SELECT public.confirm_watch_session('40000000-0000-4000-8000-000000000031', '10000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031', 'a1', ARRAY['20000000-0000-4000-8000-000000000301','20000000-0000-4000-8000-000000000302','20000000-0000-4000-8000-000000000303']::uuid[], ARRAY['50000000-0000-4000-8000-000000000031','50000000-0000-4000-8000-000000000032','50000000-0000-4000-8000-000000000033']::uuid[], 1) AS id $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000034', $q$ SELECT public.record_solo_viewing('10000000-0000-4000-8000-000000000031', ARRAY['20000000-0000-4000-8000-000000000304']::uuid[], 'x', '70000000-0000-4000-8000-000000000031') $q$)
  ],
  array_fill(pg_temp.refusal('room_unavailable'), ARRAY[6]),
  'non-member: every room operation gives the same refusal'
);
SELECT is(
  ARRAY[
    pg_temp.run_as('00000000-0000-4000-8000-000000000035', $q$ SELECT * FROM public.list_room_members('40000000-0000-4000-8000-000000000031') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000035', $q$ SELECT * FROM public.get_cycle_progress('70000000-0000-4000-8000-000000000031') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000035', $q$ SELECT public.get_cycle_resume('70000000-0000-4000-8000-000000000031') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000035', $q$ SELECT * FROM public.start_room_rewatch('40000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000035', $q$ SELECT public.confirm_watch_session('40000000-0000-4000-8000-000000000031', '10000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031', 'a1', ARRAY['20000000-0000-4000-8000-000000000301','20000000-0000-4000-8000-000000000302','20000000-0000-4000-8000-000000000303']::uuid[], ARRAY['50000000-0000-4000-8000-000000000031','50000000-0000-4000-8000-000000000032','50000000-0000-4000-8000-000000000033']::uuid[], 1) AS id $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000035', $q$ SELECT public.record_solo_viewing('10000000-0000-4000-8000-000000000031', ARRAY['20000000-0000-4000-8000-000000000304']::uuid[], 'x', '70000000-0000-4000-8000-000000000031') $q$)
  ],
  array_fill(pg_temp.refusal('room_unavailable'), ARRAY[6]),
  'creator of another room: every room operation gives the same refusal'
);
SELECT is(
  ARRAY[
    pg_temp.run_as('00000000-0000-4000-8000-000000000034', $q$ SELECT * FROM public.list_room_members('99999999-0000-4000-8000-000000000000') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000034', $q$ SELECT * FROM public.get_cycle_progress('99999999-0000-4000-8000-000000000000') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000034', $q$ SELECT public.get_cycle_resume('99999999-0000-4000-8000-000000000000') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000034', $q$ SELECT * FROM public.start_room_rewatch('99999999-0000-4000-8000-000000000000', '99999999-0000-4000-8000-000000000000') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000034', $q$ SELECT public.confirm_watch_session('99999999-0000-4000-8000-000000000000', '10000000-0000-4000-8000-000000000031', '99999999-0000-4000-8000-000000000000', 'a1', ARRAY['20000000-0000-4000-8000-000000000301','20000000-0000-4000-8000-000000000302','20000000-0000-4000-8000-000000000303']::uuid[], ARRAY['50000000-0000-4000-8000-000000000031','50000000-0000-4000-8000-000000000032','50000000-0000-4000-8000-000000000033']::uuid[], 1) AS id $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000034', $q$ SELECT public.record_solo_viewing('10000000-0000-4000-8000-000000000031', ARRAY['20000000-0000-4000-8000-000000000304']::uuid[], 'x', '99999999-0000-4000-8000-000000000000') $q$)
  ],
  array_fill(pg_temp.refusal('room_unavailable'), ARRAY[6]),
  'an unknown room or cycle gives exactly that answer, detail and hint included'
);
SELECT is(
  ARRAY[
    pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT * FROM public.list_room_members('40000000-0000-4000-8000-000000000032') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT * FROM public.get_cycle_progress('70000000-0000-4000-8000-000000000032') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT public.get_cycle_resume('70000000-0000-4000-8000-000000000032') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT * FROM public.start_room_rewatch('40000000-0000-4000-8000-000000000032', '70000000-0000-4000-8000-000000000032') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT public.confirm_watch_session('40000000-0000-4000-8000-000000000032', '10000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000032', 'a1', ARRAY['20000000-0000-4000-8000-000000000301','20000000-0000-4000-8000-000000000302','20000000-0000-4000-8000-000000000303']::uuid[], ARRAY['50000000-0000-4000-8000-000000000031','50000000-0000-4000-8000-000000000032','50000000-0000-4000-8000-000000000033']::uuid[], 1) AS id $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT public.record_solo_viewing('10000000-0000-4000-8000-000000000031', ARRAY['20000000-0000-4000-8000-000000000304']::uuid[], 'x', '70000000-0000-4000-8000-000000000032') $q$)
  ],
  array_fill(pg_temp.refusal('room_unavailable'), ARRAY[6]),
  'being a creator elsewhere opens nothing'
);
SELECT is(
  ARRAY[
    pg_temp.run_as('00000000-0000-4000-8000-000000000036', $q$ SELECT * FROM public.list_room_members('40000000-0000-4000-8000-000000000031') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000036', $q$ SELECT * FROM public.get_cycle_progress('70000000-0000-4000-8000-000000000031') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000036', $q$ SELECT public.get_cycle_resume('70000000-0000-4000-8000-000000000031') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000036', $q$ SELECT * FROM public.start_room_rewatch('40000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000036', $q$ SELECT public.confirm_watch_session('40000000-0000-4000-8000-000000000031', '10000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031', 'a1', ARRAY['20000000-0000-4000-8000-000000000301','20000000-0000-4000-8000-000000000302','20000000-0000-4000-8000-000000000303']::uuid[], ARRAY['50000000-0000-4000-8000-000000000031','50000000-0000-4000-8000-000000000032','50000000-0000-4000-8000-000000000033']::uuid[], 1) AS id $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000036', $q$ SELECT public.record_solo_viewing('10000000-0000-4000-8000-000000000031', ARRAY['20000000-0000-4000-8000-000000000304']::uuid[], 'x', '70000000-0000-4000-8000-000000000031') $q$)
  ],
  array_fill(pg_temp.refusal('not_authenticated'), ARRAY[6]),
  'an anonymous sign-in is refused by every operation'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000036', $q$ SELECT * FROM public.set_my_display_name('Ann B') $q$),
  pg_temp.refusal('not_authenticated'),
  'an anonymous sign-in cannot set a name'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000032', $q$ SELECT * FROM public.start_room_rewatch('40000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031') $q$),
  pg_temp.refusal('room_unavailable'),
  'a member who is not the creator cannot start a cycle'
);
SELECT is(
  (SELECT count(*)::integer FROM unnest(ARRAY[
    pg_temp.run_as(NULL, $q$ SELECT * FROM public.list_room_members('40000000-0000-4000-8000-000000000031') $q$),
    pg_temp.run_as(NULL, $q$ SELECT * FROM public.get_cycle_progress('70000000-0000-4000-8000-000000000031') $q$),
    pg_temp.run_as(NULL, $q$ SELECT public.get_cycle_resume('70000000-0000-4000-8000-000000000031') $q$),
    pg_temp.run_as(NULL, $q$ SELECT * FROM public.start_room_rewatch('40000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031') $q$),
    pg_temp.run_as(NULL, $q$ SELECT public.confirm_watch_session('40000000-0000-4000-8000-000000000031', '10000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031', 'a1', ARRAY['20000000-0000-4000-8000-000000000301','20000000-0000-4000-8000-000000000302','20000000-0000-4000-8000-000000000303']::uuid[], ARRAY['50000000-0000-4000-8000-000000000031','50000000-0000-4000-8000-000000000032','50000000-0000-4000-8000-000000000033']::uuid[], 1) AS id $q$),
    pg_temp.run_as(NULL, $q$ SELECT public.record_solo_viewing('10000000-0000-4000-8000-000000000031', ARRAY['20000000-0000-4000-8000-000000000304']::uuid[], 'x', '70000000-0000-4000-8000-000000000031') $q$)
  ]) a WHERE a ->> 'code' = '42501' AND a ->> 'message' LIKE 'permission denied for function %'),
  6,
  'without a session every operation is refused'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000032', $q$ SELECT public.start_next_cycle('40000000-0000-4000-8000-000000000031', '10000000-0000-4000-8000-000000000031', '00000000-0000-4000-8000-000000000031') $q$) ->> 'message',
  'permission denied for function start_next_cycle',
  'nobody can call the version that takes a caller ID'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT * FROM public.start_room_rewatch('40000000-0000-4000-8000-000000000031', '99999999-0000-4000-8000-000000000000') $q$),
  pg_temp.refusal('room_unavailable'),
  'an unknown cycle gets a stable refusal, without a table name'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT * FROM public.start_room_rewatch('40000000-0000-4000-8000-000000000031', NULL) $q$),
  pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT * FROM public.start_room_rewatch('40000000-0000-4000-8000-000000000031', '99999999-0000-4000-8000-000000000000') $q$),
  'a missing cycle gets the same refusal'
);
-- A closed admission of room A, for the comparison.
INSERT INTO public.memberships (id, room_id, member_id, display_name_snapshot, started_at, ended_at, end_reason)
VALUES ('50000000-0000-4000-8000-000000000034', '40000000-0000-4000-8000-000000000031', '00000000-0000-4000-8000-000000000034', 'Zoe', '2026-12-20T18:00:00Z', '2026-12-20T19:00:00Z', 'left');
SELECT is(
  ARRAY[pg_temp.run_as('00000000-0000-4000-8000-000000000032', $q$ SELECT public.confirm_watch_session('40000000-0000-4000-8000-000000000031', '10000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031', 'bad', ARRAY['20000000-0000-4000-8000-000000000306']::uuid[], ARRAY['50000000-0000-4000-8000-000000000031','99999999-0000-4000-8000-000000000000']::uuid[], 6) AS id $q$), pg_temp.run_as('00000000-0000-4000-8000-000000000032', $q$ SELECT public.confirm_watch_session('40000000-0000-4000-8000-000000000031', '10000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031', 'bad', ARRAY['20000000-0000-4000-8000-000000000306']::uuid[], ARRAY['50000000-0000-4000-8000-000000000031','50000000-0000-4000-8000-000000000034']::uuid[], 6) AS id $q$)],
  array_fill(pg_temp.run_as('00000000-0000-4000-8000-000000000032', $q$ SELECT public.confirm_watch_session('40000000-0000-4000-8000-000000000031', '10000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031', 'bad', ARRAY['20000000-0000-4000-8000-000000000306']::uuid[], ARRAY['50000000-0000-4000-8000-000000000031','50000000-0000-4000-8000-000000000035']::uuid[], 6) AS id $q$), ARRAY[2]),
  'unknown, closed and foreign admissions give one answer'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000032', $q$ SELECT public.confirm_watch_session('40000000-0000-4000-8000-000000000031', '10000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031', 'bad', ARRAY['20000000-0000-4000-8000-000000000306']::uuid[], ARRAY['50000000-0000-4000-8000-000000000031','50000000-0000-4000-8000-000000000035']::uuid[], 6) AS id $q$) ->> 'code',
  '23514',
  'that answer is a refusal'
);
SELECT is(
  ARRAY[pg_temp.run_as('00000000-0000-4000-8000-000000000032', $q$ SELECT public.confirm_watch_session('40000000-0000-4000-8000-000000000031', '10000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031', 'bad', ARRAY['20000000-0000-4000-8000-000000000306','99999999-0000-4000-8000-000000000000']::uuid[], ARRAY['50000000-0000-4000-8000-000000000031']::uuid[], 6) AS id $q$), pg_temp.run_as('00000000-0000-4000-8000-000000000032', $q$ SELECT public.confirm_watch_session('40000000-0000-4000-8000-000000000031', '10000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031', 'bad', ARRAY['20000000-0000-4000-8000-000000000306','20000000-0000-4000-8000-000000000390']::uuid[], ARRAY['50000000-0000-4000-8000-000000000031']::uuid[], 6) AS id $q$)],
  array_fill(pg_temp.run_as('00000000-0000-4000-8000-000000000032', $q$ SELECT public.confirm_watch_session('40000000-0000-4000-8000-000000000031', '10000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031', 'bad', ARRAY['20000000-0000-4000-8000-000000000306','20000000-0000-4000-8000-000000000391']::uuid[], ARRAY['50000000-0000-4000-8000-000000000031']::uuid[], 6) AS id $q$), ARRAY[2]),
  'unknown, special and foreign episodes give one answer'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000032', $q$ SELECT public.confirm_watch_session('40000000-0000-4000-8000-000000000031', '10000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031', 'bad', ARRAY['20000000-0000-4000-8000-000000000306','20000000-0000-4000-8000-000000000391']::uuid[], ARRAY['50000000-0000-4000-8000-000000000031']::uuid[], 6) AS id $q$) ->> 'code',
  '23514',
  'that answer is a refusal too'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000034', $q$ SELECT public.record_solo_viewing('10000000-0000-4000-8000-000000000031', ARRAY['99999999-0000-4000-8000-000000000000']::uuid[], 'bad') $q$),
  pg_temp.run_as('00000000-0000-4000-8000-000000000034', $q$ SELECT public.record_solo_viewing('10000000-0000-4000-8000-000000000031', ARRAY['20000000-0000-4000-8000-000000000391']::uuid[], 'bad') $q$),
  'unknown and foreign episodes give one answer in a solo viewing'
);

-- No direct write, on any table, whoever asks.
SELECT is(
  (SELECT count(*)::integer
   FROM pg_catalog.pg_class c,
     unnest(ARRAY['INSERT INTO public.%I DEFAULT VALUES', 'DELETE FROM public.%I', 'TRUNCATE public.%I']) dml
   WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'r'
     AND pg_temp.run_as('00000000-0000-4000-8000-000000000031', format(dml, c.relname)) ->> 'message'
       IS DISTINCT FROM 'permission denied for table ' || c.relname),
  0,
  'the creator herself cannot insert, delete or truncate directly'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ UPDATE public.rooms SET name = 'X' WHERE id = '40000000-0000-4000-8000-000000000031' $q$) ->> 'message',
  'permission denied for table rooms',
  'nor rename her room directly'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ UPDATE public.profiles SET display_name = 'X' $q$) ->> 'message',
  'permission denied for table profiles',
  'nor change her name without the function'
);

-- ---------------------------------------------------------------------------
-- 6. No account or admission identifier in history
-- ---------------------------------------------------------------------------

SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT proposer_id FROM public.playlist_entries $q$) ->> 'message',
  'permission denied for table playlist_entries',
  'playlist_entries.proposer_id is not returned'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT membership_id FROM public.watch_session_attendees $q$) ->> 'message',
  'permission denied for table watch_session_attendees',
  'watch_session_attendees.membership_id is not returned'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT confirmed_by_membership_id FROM public.watch_sessions $q$) ->> 'message',
  'permission denied for table watch_sessions',
  'watch_sessions.confirmed_by_membership_id is not returned'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT creator_id FROM public.rooms $q$) ->> 'message',
  'permission denied for table rooms',
  'rooms.creator_id is not returned'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT create_request_key FROM public.rooms $q$) ->> 'message',
  'permission denied for table rooms',
  'rooms.create_request_key is not returned'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT source_session_id FROM public.viewing_episode_coverage $q$) ->> 'message',
  'permission denied for table viewing_episode_coverage',
  'viewing_episode_coverage.source_session_id is not returned'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT request_key FROM public.solo_recordings $q$) ->> 'message',
  'permission denied for table solo_recordings',
  'solo_recordings is not returned'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT invitation_id FROM public.memberships $q$) ->> 'message',
  'permission denied for table memberships',
  'memberships.invitation_id is not returned'
);

-- ---------------------------------------------------------------------------
-- 7. Names and progress
-- ---------------------------------------------------------------------------

SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000032', $q$ SELECT * FROM public.set_my_display_name(E'  Noah\n  B. ') $q$),
  '[{"id": "00000000-0000-4000-8000-000000000032", "display_name": "Noah B."}]'::jsonb,
  'changing a name returns the updated row, as stored'
);
SELECT is(
  (SELECT array_agg(r ->> 'display_name') FROM jsonb_array_elements(pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT * FROM public.list_room_members('40000000-0000-4000-8000-000000000031') $q$)) r),
  ARRAY['Lina', 'Noah B.', 'Phil', 'Ann'],
  'the roster shows the current name'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT DISTINCT display_name_snapshot AS n FROM public.watch_session_attendees ORDER BY 1 $q$),
  '[{"n": "Lina"}, {"n": "Noah"}, {"n": "Phil"}]'::jsonb,
  'a past session keeps the stored name'
);
SELECT is(
  (SELECT count(*)::integer
   FROM (VALUES
     (NULL), (''), (E'\n\t '), (repeat('a', 81)), (U&'\200B\2060'),
     (U&'\FE0F'), (U&'\FFFC \FE0E'), (U&'\+0E0001\+0E0020\+0E007F'), (U&'\+0E0100')
   ) v(name)
   WHERE pg_temp.run_as('00000000-0000-4000-8000-000000000032', format('SELECT * FROM public.set_my_display_name(%L)', name))
     = '{"code": "22023", "message": "display_name_invalid", "detail": "", "hint": ""}'),
  9,
  'a name with nothing visible, or over 80 characters, is refused with one code'
);
SELECT is(
  public.clean_name(U&' Zo\00E9 \2764\FE0F'),
  U&'Zo\00E9 \2764\FE0F',
  'a heart at the end of a name keeps its variation selector'
);
SELECT is(
  (SELECT display_name FROM public.profiles WHERE id = '00000000-0000-4000-8000-000000000032'),
  'Noah B.',
  'a refused name changes nothing'
);
SELECT is(jsonb_typeof(pg_temp.run_as('00000000-0000-4000-8000-000000000032', $q$ SELECT public.confirm_watch_session('40000000-0000-4000-8000-000000000031', '10000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031', 'a3', ARRAY['20000000-0000-4000-8000-000000000305']::uuid[], ARRAY['50000000-0000-4000-8000-000000000032']::uuid[], 6) AS id $q$)), 'array', 'the renamed member confirms another session');
SELECT is(
  (SELECT a.display_name_snapshot FROM public.watch_session_attendees a JOIN public.watch_sessions s ON s.id = a.session_id WHERE s.confirmation_key = 'a3'),
  'Noah B.',
  'a session stores the name at confirmation, not the one at admission'
);
SELECT is(
  (SELECT r - 'member_id' - 'display_name' FROM jsonb_array_elements(pg_temp.run_as('00000000-0000-4000-8000-000000000032', $q$ SELECT * FROM public.get_cycle_progress('70000000-0000-4000-8000-000000000031') $q$)) r WHERE r ->> 'member_id' = '00000000-0000-4000-8000-000000000033'),
  '{"membership_id": "50000000-0000-4000-8000-000000000033", "covered_episode_ids": ["20000000-0000-4000-8000-000000000301", "20000000-0000-4000-8000-000000000302", "20000000-0000-4000-8000-000000000303", "20000000-0000-4000-8000-000000000304"], "outstanding_episode_ids": ["20000000-0000-4000-8000-000000000305"]}'::jsonb,
  'progress merges the linked catch-up, without its special, its date or its solo viewing; the unlinked one changes nothing'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000032', $q$ SELECT public.get_cycle_resume('70000000-0000-4000-8000-000000000031') AS n $q$),
  '[{"n": 6}]'::jsonb,
  'the room resumes at 6'
);

-- ---------------------------------------------------------------------------
-- 8. Removal takes effect at once, with the same session
-- ---------------------------------------------------------------------------

UPDATE public.memberships SET ended_at = clock_timestamp(), end_reason = 'removed' WHERE id = '50000000-0000-4000-8000-000000000033';
SELECT is(
  pg_temp.seen_by('00000000-0000-4000-8000-000000000033'),
  '{"profiles": 1, "rooms": 0, "memberships": 1, "playlist": 0, "cycles": 0, "sessions": 0, "session episodes": 0, "attendees": 0, "viewings": 3, "coverage": 7, "works": 1, "segments": 1, "episodes": 9, "relations": 1, "invitations": "42501 permission denied for table invitations", "mappings": "42501 permission denied for table external_mappings", "members()": "42501 room_unavailable", "progress()": "42501 room_unavailable", "resume()": "42501 room_unavailable", "playlist()": "42501 room_unavailable", "propose()": "42501 room_unavailable", "withdraw()": "42501 room_unavailable", "history()": "42501 room_unavailable", "current()": "42501 room_unavailable", "start()": "42501 room_unavailable", "stop()": "42501 room_unavailable", "move()": "42501 room_unavailable"}'::jsonb,
  'removed member: no room surface left; his own admission and history remain'
);
SELECT is(
  ARRAY[
    pg_temp.run_as('00000000-0000-4000-8000-000000000033', $q$ SELECT * FROM public.list_room_members('40000000-0000-4000-8000-000000000031') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000033', $q$ SELECT * FROM public.get_cycle_progress('70000000-0000-4000-8000-000000000031') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000033', $q$ SELECT public.get_cycle_resume('70000000-0000-4000-8000-000000000031') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000033', $q$ SELECT * FROM public.start_room_rewatch('40000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031') $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000033', $q$ SELECT public.confirm_watch_session('40000000-0000-4000-8000-000000000031', '10000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031', 'a1', ARRAY['20000000-0000-4000-8000-000000000301','20000000-0000-4000-8000-000000000302','20000000-0000-4000-8000-000000000303']::uuid[], ARRAY['50000000-0000-4000-8000-000000000031','50000000-0000-4000-8000-000000000032','50000000-0000-4000-8000-000000000033']::uuid[], 1) AS id $q$),
    pg_temp.run_as('00000000-0000-4000-8000-000000000033', $q$ SELECT public.record_solo_viewing('10000000-0000-4000-8000-000000000031', ARRAY['20000000-0000-4000-8000-000000000304']::uuid[], 'x', '70000000-0000-4000-8000-000000000031') $q$)
  ],
  array_fill(pg_temp.refusal('room_unavailable'), ARRAY[6]),
  'removed member: every room operation is refused, a replay of a known key included'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000033', $q$ SELECT viewing_id AS id, already_recorded AS known FROM public.record_solo_viewing('10000000-0000-4000-8000-000000000031', ARRAY['20000000-0000-4000-8000-000000000304','20000000-0000-4000-8000-000000000390']::uuid[], 'p1', '70000000-0000-4000-8000-000000000031') $q$),
  (SELECT jsonb_build_array(jsonb_build_object('id', viewing_id, 'known', true)) FROM public.solo_recordings WHERE request_key = 'p1'),
  'resending his own catch-up returns his own viewing, which he can read anyway'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000033', $q$ SELECT display_name_snapshot AS n, end_reason FROM public.memberships $q$),
  '[{"n": "Phil", "end_reason": "removed"}]'::jsonb,
  'what he still reads names nobody else'
);
SELECT is(
  jsonb_array_length(pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT * FROM public.list_room_members('40000000-0000-4000-8000-000000000031') $q$)),
  3,
  'the roster no longer lists him'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT count(*)::integer AS n FROM public.watch_session_attendees WHERE display_name_snapshot = 'Phil' $q$),
  '[{"n": 1}]'::jsonb,
  'the past session still names him'
);

-- ---------------------------------------------------------------------------
-- 9. An archived room is read-only
-- ---------------------------------------------------------------------------

UPDATE public.rooms SET archived_at = now() WHERE id = '40000000-0000-4000-8000-000000000031';
SELECT is(
  pg_temp.seen_by('00000000-0000-4000-8000-000000000031'),
  '{"profiles": 1, "rooms": 1, "memberships": 1, "playlist": 1, "cycles": 1, "sessions": 3, "session episodes": 6, "attendees": 6, "viewings": 1, "coverage": 5, "works": 1, "segments": 1, "episodes": 9, "relations": 1, "invitations": "42501 permission denied for table invitations", "mappings": "42501 permission denied for table external_mappings", "members()": 3, "progress()": 3, "resume()": 1, "playlist()": 1, "propose()": "23514 room_archived", "withdraw()": "23514 room_archived", "history()": 3, "current()": 0, "start()": "23514 room_archived", "stop()": "23514 room_archived", "move()": "23514 room_archived"}'::jsonb,
  'every read still answers'
);
SELECT is(
  split_part(pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT * FROM public.start_room_rewatch('40000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031') $q$) ->> 'message', ':', 1),
  'room_archived',
  'a new cycle is refused'
);
SELECT is(
  split_part(pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT public.confirm_watch_session('40000000-0000-4000-8000-000000000031', '10000000-0000-4000-8000-000000000031', '70000000-0000-4000-8000-000000000031', 'arch', ARRAY['20000000-0000-4000-8000-000000000306']::uuid[], ARRAY['50000000-0000-4000-8000-000000000031']::uuid[], 6) AS id $q$) ->> 'message', ':', 1),
  'room_archived',
  'a confirmation is refused'
);
SELECT is(
  split_part(pg_temp.run_as('00000000-0000-4000-8000-000000000031', $q$ SELECT public.record_solo_viewing('10000000-0000-4000-8000-000000000031', ARRAY['20000000-0000-4000-8000-000000000306']::uuid[], 'arch', '70000000-0000-4000-8000-000000000031') $q$) ->> 'message', ':', 1),
  'room_archived',
  'a linked catch-up is refused'
);

SELECT * FROM finish();

ROLLBACK;
