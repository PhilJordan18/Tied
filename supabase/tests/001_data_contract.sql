-- #72: pgTAP test suite for the initial data contract.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(59);

-- ---------------------------------------------------------------------------
-- 1. Schema security inventory (closed by default)
-- ---------------------------------------------------------------------------

-- Every table in public must have RLS enabled.
SELECT is(
  (
    SELECT count(*)::integer
    FROM pg_catalog.pg_class c
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind IN ('r', 'p')
      AND NOT c.relrowsecurity
  ),
  0,
  'all tables in public schema have RLS enabled'
);

-- No table in public grants privileges to anon or authenticated.
SELECT is(
  (
    SELECT count(*)::integer
    FROM pg_catalog.pg_class c
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind IN ('r', 'p', 'v', 'm')
      AND (
        pg_catalog.has_table_privilege('anon', c.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
        OR pg_catalog.has_table_privilege('authenticated', c.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
      )
  ),
  0,
  'no table or view in public grants privileges to anon or authenticated'
);

-- No application function in public has effective EXECUTE for PUBLIC, anon or authenticated.
-- (Excludes extension-owned functions such as pgTAP when installed in public.)
SELECT is(
  (
    SELECT count(*)::integer
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND NOT EXISTS (
        SELECT 1
        FROM pg_catalog.pg_depend d
        WHERE d.classid = 'pg_catalog.pg_proc'::regclass
          AND d.objid = p.oid
          AND d.deptype = 'e'
      )
      AND (
        pg_catalog.has_function_privilege('public', p.oid, 'EXECUTE')
        OR pg_catalog.has_function_privilege('anon', p.oid, 'EXECUTE')
        OR pg_catalog.has_function_privilege('authenticated', p.oid, 'EXECUTE')
      )
  ),
  0,
  'no function in public is executable by PUBLIC, anon or authenticated'
);

-- Direct client read and function calls fail under anon and authenticated.
SELECT throws_ok(
  $$ SET LOCAL ROLE anon; SELECT count(*) FROM public.rooms $$,
  '42501',
  NULL,
  'anon cannot select from public.rooms'
);
SELECT throws_ok(
  $$ SET LOCAL ROLE anon; SELECT public.backfill_profiles() $$,
  '42501',
  NULL,
  'anon cannot execute public.backfill_profiles()'
);
SELECT throws_ok(
  $$ SET LOCAL ROLE authenticated; SELECT count(*) FROM public.profiles $$,
  '42501',
  NULL,
  'authenticated cannot select from public.profiles'
);
SELECT throws_ok(
  $$ SET LOCAL ROLE authenticated; SELECT public.start_next_cycle(gen_random_uuid(), gen_random_uuid(), gen_random_uuid()) $$,
  '42501',
  NULL,
  'authenticated cannot execute public.start_next_cycle()'
);

-- ---------------------------------------------------------------------------
-- 2. Profile provisioning, odd metadata, idempotent backfill, RESTRICT delete
-- ---------------------------------------------------------------------------

INSERT INTO auth.users (id, email, raw_user_meta_data)
VALUES
  ('00000000-0000-4000-8000-000000000001', 'lina@example.test', '{"display_name":"Lina"}'::jsonb),
  ('00000000-0000-4000-8000-000000000002', 'noah@example.test', '{"display_name":"Noah"}'::jsonb),
  ('00000000-0000-4000-8000-000000000003', 'phil@example.test', '{"display_name":"Phil"}'::jsonb),
  ('00000000-0000-4000-8000-000000000004', 'blank@example.test', '{"display_name":"   "}'::jsonb),
  ('00000000-0000-4000-8000-000000000005', 'nullmeta@example.test', NULL),
  ('00000000-0000-4000-8000-000000000006', 'arraymeta@example.test', '[1,2,3]'::jsonb),
  ('00000000-0000-4000-8000-000000000007', 'numname@example.test', '{"display_name":42}'::jsonb),
  ('00000000-0000-4000-8000-000000000008', 'nometa@example.test', '{}'::jsonb);

SELECT is(
  (SELECT display_name FROM public.profiles WHERE id = '00000000-0000-4000-8000-000000000001'),
  'Lina',
  'valid display_name metadata is provisioned on Auth insert'
);

SELECT is(
  (SELECT count(*)::integer
   FROM public.profiles
   WHERE id IN (
     '00000000-0000-4000-8000-000000000004',
     '00000000-0000-4000-8000-000000000005',
     '00000000-0000-4000-8000-000000000006',
     '00000000-0000-4000-8000-000000000007',
     '00000000-0000-4000-8000-000000000008'
   )
   AND display_name IS NULL),
  5,
  'missing, blank, null or odd metadata stores NULL display_name (never email prefix)'
);

SELECT is(
  (SELECT count(*)::integer FROM public.profile_preferences WHERE profile_id = '00000000-0000-4000-8000-000000000001'),
  1,
  'profile_preferences row is provisioned alongside profile'
);

-- Delete Phil's profile directly? No, test idempotent backfill preserves existing profile values.
UPDATE public.profiles SET display_name = 'Lina Custom' WHERE id = '00000000-0000-4000-8000-000000000001';
SELECT is(public.backfill_profiles(), 0, 'first backfill_profiles() call is idempotent');
SELECT is(public.backfill_profiles(), 0, 'second backfill_profiles() call is idempotent');
SELECT is(
  (SELECT display_name FROM public.profiles WHERE id = '00000000-0000-4000-8000-000000000001'),
  'Lina Custom',
  'backfill_profiles() never overwrites existing profile values'
);

SELECT throws_ok(
  $$ DELETE FROM auth.users WHERE id = '00000000-0000-4000-8000-000000000001' $$,
  '23503',
  NULL,
  'hard deleting an Auth user referenced by a profile is refused (ON DELETE RESTRICT)'
);

-- ---------------------------------------------------------------------------
-- 3. Catalog integrity: series, film, segments, specials, relations, mappings
-- ---------------------------------------------------------------------------

INSERT INTO public.works (id, kind, title)
VALUES
  ('10000000-0000-4000-8000-000000000001', 'series', 'Haikyu!!'),
  ('10000000-0000-4000-8000-000000000002', 'series', 'Other Series'),
  ('10000000-0000-4000-8000-000000000003', 'film', 'Dumpster Battle');

INSERT INTO public.episodes (id, work_id, kind, ordinal, title)
VALUES ('20000000-0000-4000-8000-000000000901', '10000000-0000-4000-8000-000000000003', 'film', 1, 'Dumpster Battle');

-- Segments: Haikyu S1 unpartitioned, S2 parted.
INSERT INTO public.segments (id, work_id, season_number, part_number, title)
VALUES
  ('11000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', 1, NULL, 'Season 1'),
  ('11000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000001', 2, 1, 'Season 2 Part 1'),
  ('11000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000001', 2, 2, 'Season 2 Part 2'),
  ('11000000-0000-4000-8000-000000000004', '10000000-0000-4000-8000-000000000001', 0, NULL, 'Specials');

SELECT throws_ok(
  $$ INSERT INTO public.segments (work_id, season_number, part_number) VALUES ('10000000-0000-4000-8000-000000000001', 1, NULL) $$,
  '23505',
  NULL,
  'duplicate unpartitioned segment (work, season, NULL part) is rejected'
);

SELECT throws_ok(
  $$ INSERT INTO public.segments (work_id, season_number, part_number) VALUES ('10000000-0000-4000-8000-000000000001', 1, 1) $$,
  '23514',
  NULL,
  'mixing unpartitioned and parted segments in same season is rejected'
);

-- Haikyu regular episodes 1..12 + 1 special
INSERT INTO public.episodes (id, work_id, segment_id, kind, season_number, episode_number, ordinal)
SELECT
  ('20000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
  '10000000-0000-4000-8000-000000000001',
  '11000000-0000-4000-8000-000000000001',
  'regular',
  1,
  n,
  n
FROM generate_series(1, 12) AS n;

INSERT INTO public.episodes (id, work_id, segment_id, kind, season_number, episode_number, ordinal)
VALUES (
  '20000000-0000-4000-8000-000000000099',
  '10000000-0000-4000-8000-000000000001',
  '11000000-0000-4000-8000-000000000004',
  'special',
  0,
  1,
  NULL
);

-- Other series episode 1
INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
VALUES ('20000000-0000-4000-8000-000000000201', '10000000-0000-4000-8000-000000000002', 'regular', 1, 1, 1);

SELECT throws_ok(
  $$ INSERT INTO public.episodes (work_id, kind, ordinal) VALUES ('10000000-0000-4000-8000-000000000001', 'film', 1) $$,
  '23514',
  NULL,
  'series cannot contain a film episode'
);

SELECT throws_ok(
  $$ INSERT INTO public.episodes (work_id, kind, season_number, episode_number, ordinal) VALUES ('10000000-0000-4000-8000-000000000003', 'regular', 1, 1, 2) $$,
  '23514',
  NULL,
  'film cannot contain a regular episode'
);

SELECT throws_ok(
  $$ INSERT INTO public.episodes (work_id, kind, season_number, episode_number, ordinal) VALUES ('10000000-0000-4000-8000-000000000001', 'regular', 1, 1, 99) $$,
  '23505',
  NULL,
  'duplicate regular episode number within same work and season is rejected'
);

SELECT throws_ok(
  $$ INSERT INTO public.episodes (work_id, kind, season_number, episode_number, ordinal) VALUES ('10000000-0000-4000-8000-000000000001', 'regular', 1, 99, 1) $$,
  '23505',
  NULL,
  'duplicate ordinal within same work is rejected'
);

SELECT throws_ok(
  $$ INSERT INTO public.episodes (work_id, kind, ordinal) VALUES ('10000000-0000-4000-8000-000000000001', 'special', 50) $$,
  '23514',
  NULL,
  'special episode cannot have a non-null ordinal'
);

-- Editorial relations: sequel graph acyclic, verified_at required, prequel forbidden.
SELECT throws_ok(
  $$ INSERT INTO public.editorial_relations (from_work_id, to_work_id, relation_type, verified_at)
     VALUES ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000003', 'prequel', now()) $$,
  '23514',
  NULL,
  'prequel relation type is rejected (derived from sequel)'
);

INSERT INTO public.editorial_relations (from_work_id, to_work_id, relation_type, verified_at, evidence)
VALUES ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000003', 'sequel', now(), 'synthetic');

SELECT throws_ok(
  $$ INSERT INTO public.editorial_relations (from_work_id, to_work_id, relation_type, verified_at)
     VALUES ('10000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000001', 'sequel', now()) $$,
  '23514',
  NULL,
  'sequel cycle is rejected'
);

SELECT throws_ok(
  $$ INSERT INTO public.editorial_relations (from_work_id, to_work_id, relation_type, verified_at)
     VALUES ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002', 'sequel', NULL) $$,
  '23502',
  NULL,
  'editorial relation without verified_at is rejected'
);

-- External mapping: TMDB requires refresh_due_at within 6 months.
INSERT INTO public.external_mappings (
  id, entity_type, work_id, provider, external_kind, external_id, source, fetched_at, refresh_due_at
)
VALUES (
  '30000000-0000-4000-8000-000000000001',
  'work',
  '10000000-0000-4000-8000-000000000001',
  'tmdb',
  'tv',
  '60863',
  'tmdb_api',
  '2026-12-22T00:00:00Z',
  '2027-06-22T00:00:00Z'
);

SELECT throws_ok(
  $$ INSERT INTO public.external_mappings (
       entity_type, work_id, provider, external_kind, external_id, source, fetched_at, refresh_due_at
     ) VALUES (
       'work', '10000000-0000-4000-8000-000000000002', 'tmdb', 'tv', '99999', 'tmdb_api',
       '2026-12-22T00:00:00Z', '2028-01-01T00:00:00Z'
     ) $$,
  '23514',
  NULL,
  'TMDB mapping refresh_due_at beyond 6 months is rejected'
);

-- ---------------------------------------------------------------------------
-- 4. Rooms, memberships, playlist snapshots, invitations
-- ---------------------------------------------------------------------------

INSERT INTO public.rooms (id, name, creator_id)
VALUES
  ('40000000-0000-4000-8000-000000000001', 'Haikyu Crew', '00000000-0000-4000-8000-000000000001'),
  ('40000000-0000-4000-8000-000000000002', 'Other Room', '00000000-0000-4000-8000-000000000003');

INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at)
VALUES
  ('50000000-0000-4000-8000-000000000001', '40000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001', 'creator', 'Lina', '2026-12-20T18:00:00Z'),
  ('50000000-0000-4000-8000-000000000002', '40000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000002', 'member', 'Noah', '2026-12-20T18:00:00Z'),
  ('50000000-0000-4000-8000-000000000003', '40000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000003', 'member', 'Phil', '2026-12-20T18:00:00Z'),
  ('50000000-0000-4000-8000-000000000004', '40000000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000003', 'creator', 'Phil', '2026-12-20T18:00:00Z');

SELECT throws_ok(
  $$ INSERT INTO public.memberships (room_id, member_id, role, display_name_snapshot)
     VALUES ('40000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000002', 'member', 'Noah') $$,
  '23505',
  NULL,
  'only one open membership per room and member is allowed'
);

SELECT throws_ok(
  $$ INSERT INTO public.memberships (room_id, member_id, role, display_name_snapshot, started_at, ended_at, end_reason)
     VALUES ('40000000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000002', 'member', 'Noah',
             '2026-12-20T18:00:00Z', '2026-12-20T18:00:00Z', 'left') $$,
  '23514',
  NULL,
  'membership ended_at must be strictly after started_at'
);

INSERT INTO public.playlist_entries (room_id, work_id, proposer_id, proposer_display_name_snapshot, position)
VALUES ('40000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001', 'Lina', 1);

-- ---------------------------------------------------------------------------
-- 5. Scenario S1-S5, S6, S7 and room isolation
-- ---------------------------------------------------------------------------

-- Start cycle 1 for Haikyu in Room 1 and Room 2.
SELECT public.start_next_cycle('40000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001') AS cycle_r1_c1 \gset
SELECT public.start_next_cycle('40000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000003') AS cycle_r2_c1 \gset

-- Single-connection check of partial unique index: only one active cycle per (room, work).
SELECT throws_ok(
  format(
    $$ INSERT INTO public.collective_cycles (room_id, work_id, cycle_number) VALUES ('40000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', 99) $$
  ),
  '23505',
  NULL,
  'only one active cycle per (room, work) is permitted'
);

-- S1: Lina, Noah and Phil watch 1-5 together.
SELECT public.confirm_watch_session(
  '40000000-0000-4000-8000-000000000001',
  :'cycle_r1_c1',
  '00000000-0000-4000-8000-000000000001',
  's1',
  ARRAY[
    '20000000-0000-4000-8000-000000000001'::uuid,
    '20000000-0000-4000-8000-000000000002'::uuid,
    '20000000-0000-4000-8000-000000000003'::uuid,
    '20000000-0000-4000-8000-000000000004'::uuid,
    '20000000-0000-4000-8000-000000000005'::uuid
  ],
  ARRAY[
    '50000000-0000-4000-8000-000000000001'::uuid,
    '50000000-0000-4000-8000-000000000002'::uuid,
    '50000000-0000-4000-8000-000000000003'::uuid
  ]
) AS session_s1 \gset

-- S2: Lina and Noah watch 6-9 without Phil.
SELECT public.confirm_watch_session(
  '40000000-0000-4000-8000-000000000001',
  :'cycle_r1_c1',
  '00000000-0000-4000-8000-000000000001',
  's2',
  ARRAY[
    '20000000-0000-4000-8000-000000000006'::uuid,
    '20000000-0000-4000-8000-000000000007'::uuid,
    '20000000-0000-4000-8000-000000000008'::uuid,
    '20000000-0000-4000-8000-000000000009'::uuid
  ],
  ARRAY[
    '50000000-0000-4000-8000-000000000001'::uuid,
    '50000000-0000-4000-8000-000000000002'::uuid
  ]
) AS session_s2 \gset

SELECT is(public.get_cycle_resume_ordinal(:'cycle_r1_c1'), 10, 'S3: room resume ordinal is 10 after 6-9');
SELECT is(
  public.get_membership_catch_up_episode_ids(:'cycle_r1_c1', '50000000-0000-4000-8000-000000000003'),
  ARRAY[
    '20000000-0000-4000-8000-000000000006'::uuid,
    '20000000-0000-4000-8000-000000000007'::uuid,
    '20000000-0000-4000-8000-000000000008'::uuid,
    '20000000-0000-4000-8000-000000000009'::uuid
  ],
  'S4: Phil catch-up gap is episodes 6-9'
);

-- S5: Session 10 with all three.
SELECT public.confirm_watch_session(
  '40000000-0000-4000-8000-000000000001',
  :'cycle_r1_c1',
  '00000000-0000-4000-8000-000000000001',
  's5',
  ARRAY['20000000-0000-4000-8000-000000000010'::uuid],
  ARRAY[
    '50000000-0000-4000-8000-000000000001'::uuid,
    '50000000-0000-4000-8000-000000000002'::uuid,
    '50000000-0000-4000-8000-000000000003'::uuid
  ]
) AS session_s5 \gset

SELECT is(public.get_cycle_resume_ordinal(:'cycle_r1_c1'), 11, 'S5: room resume ordinal moves to 11');
SELECT is(
  public.get_membership_catch_up_episode_ids(:'cycle_r1_c1', '50000000-0000-4000-8000-000000000003'),
  ARRAY[
    '20000000-0000-4000-8000-000000000006'::uuid,
    '20000000-0000-4000-8000-000000000007'::uuid,
    '20000000-0000-4000-8000-000000000008'::uuid,
    '20000000-0000-4000-8000-000000000009'::uuid
  ],
  'S5: Phil gap stays 6-9 after attending 10'
);

-- Capture Phil's room viewing ID for Room 1 cycle 1.
SELECT id AS phil_rv_r1_c1
FROM public.viewings
WHERE kind = 'room'
  AND membership_id = '50000000-0000-4000-8000-000000000003'
  AND cycle_id = :'cycle_r1_c1' \gset

-- S7: Unlinked complete solo viewing (1-10) does NOT reduce Phil's gap.
SELECT public.record_solo_viewing(
  '00000000-0000-4000-8000-000000000003',
  '10000000-0000-4000-8000-000000000001',
  ARRAY[
    '20000000-0000-4000-8000-000000000006'::uuid,
    '20000000-0000-4000-8000-000000000007'::uuid,
    '20000000-0000-4000-8000-000000000008'::uuid,
    '20000000-0000-4000-8000-000000000009'::uuid
  ],
  'phil-solo-2021',
  NULL
) AS phil_unlinked_solo \gset

-- Another room's session covering 6-9 for Phil does NOT reduce Room 1 gap.
SELECT public.confirm_watch_session(
  '40000000-0000-4000-8000-000000000002',
  :'cycle_r2_c1',
  '00000000-0000-4000-8000-000000000003',
  'r2-s1',
  ARRAY[
    '20000000-0000-4000-8000-000000000006'::uuid,
    '20000000-0000-4000-8000-000000000007'::uuid,
    '20000000-0000-4000-8000-000000000008'::uuid,
    '20000000-0000-4000-8000-000000000009'::uuid
  ],
  ARRAY['50000000-0000-4000-8000-000000000004'::uuid]
) AS session_r2 \gset

SELECT is(
  public.get_membership_catch_up_episode_ids(:'cycle_r1_c1', '50000000-0000-4000-8000-000000000003'),
  ARRAY[
    '20000000-0000-4000-8000-000000000006'::uuid,
    '20000000-0000-4000-8000-000000000007'::uuid,
    '20000000-0000-4000-8000-000000000008'::uuid,
    '20000000-0000-4000-8000-000000000009'::uuid
  ],
  'S7: unlinked solo viewing and other room viewing leave Room 1 gap intact'
);

-- S6: Separate linked solo viewing covering 6 and 7 reduces gap to 8-9, resume stays 11.
SELECT public.record_solo_viewing(
  '00000000-0000-4000-8000-000000000003',
  '10000000-0000-4000-8000-000000000001',
  ARRAY[
    '20000000-0000-4000-8000-000000000006'::uuid,
    '20000000-0000-4000-8000-000000000007'::uuid
  ],
  'phil-catchup-6-7',
  :'phil_rv_r1_c1'
) AS phil_catchup_solo \gset

SELECT is(
  public.get_membership_catch_up_episode_ids(:'cycle_r1_c1', '50000000-0000-4000-8000-000000000003'),
  ARRAY[
    '20000000-0000-4000-8000-000000000008'::uuid,
    '20000000-0000-4000-8000-000000000009'::uuid
  ],
  'S6: linked solo viewing for 6-7 leaves gap 8-9'
);
SELECT is(public.get_cycle_resume_ordinal(:'cycle_r1_c1'), 11, 'S6: room resume ordinal stays 11');

-- Solo idempotency: same key/payload replays, conflict fails.
SELECT is(
  public.record_solo_viewing(
    '00000000-0000-4000-8000-000000000003',
    '10000000-0000-4000-8000-000000000001',
    ARRAY['20000000-0000-4000-8000-000000000007'::uuid, '20000000-0000-4000-8000-000000000006'::uuid],
    'phil-catchup-6-7',
    :'phil_rv_r1_c1'
  ),
  :'phil_catchup_solo'::uuid,
  'solo viewing idempotency replays same viewing ID regardless of array order'
);

SELECT throws_ok(
  format(
    $$ SELECT public.record_solo_viewing(
         '00000000-0000-4000-8000-000000000003',
         '10000000-0000-4000-8000-000000000001',
         ARRAY['20000000-0000-4000-8000-000000000008'::uuid],
         'phil-catchup-6-7',
         %L::uuid
       ) $$,
    :'phil_rv_r1_c1'
  ),
  '23505',
  NULL,
  'solo viewing idempotency rejects conflicting payload'
);

-- Forbidden catch-up attachments: cross-member, cross-work, chaining to solo, retargeting.
SELECT throws_ok(
  format(
    $$ SELECT public.record_solo_viewing(
         '00000000-0000-4000-8000-000000000002',
         '10000000-0000-4000-8000-000000000001',
         ARRAY['20000000-0000-4000-8000-000000000006'::uuid],
         'noah-steal-phil',
         %L::uuid
       ) $$,
    :'phil_rv_r1_c1'
  ),
  '23503',
  NULL,
  'catch-up link across members is rejected'
);

SELECT throws_ok(
  format(
    $$ SELECT public.record_solo_viewing(
         '00000000-0000-4000-8000-000000000003',
         '10000000-0000-4000-8000-000000000002',
         ARRAY['20000000-0000-4000-8000-000000000201'::uuid],
         'phil-wrong-work',
         %L::uuid
       ) $$,
    :'phil_rv_r1_c1'
  ),
  '23503',
  NULL,
  'catch-up link across works is rejected'
);

SELECT throws_ok(
  format(
    $$ SELECT public.record_solo_viewing(
         '00000000-0000-4000-8000-000000000003',
         '10000000-0000-4000-8000-000000000001',
         ARRAY['20000000-0000-4000-8000-000000000008'::uuid],
         'phil-chain-solo',
         %L::uuid
       ) $$,
    :'phil_catchup_solo'
  ),
  '23503',
  NULL,
  'catch-up link chaining to a solo viewing is rejected'
);

SELECT throws_ok(
  format(
    $$ UPDATE public.viewings SET catch_up_target_viewing_id = NULL WHERE id = %L::uuid $$,
    :'phil_catchup_solo'
  ),
  '23514',
  NULL,
  'retargeting catch_up_target_viewing_id is rejected'
);

-- Confirmation retries & guards.
SELECT is(
  public.confirm_watch_session(
    '40000000-0000-4000-8000-000000000001',
    :'cycle_r1_c1',
    '00000000-0000-4000-8000-000000000001',
    's5',
    ARRAY['20000000-0000-4000-8000-000000000010'::uuid],
    ARRAY[
      '50000000-0000-4000-8000-000000000003'::uuid,
      '50000000-0000-4000-8000-000000000001'::uuid,
      '50000000-0000-4000-8000-000000000002'::uuid
    ]
  ),
  :'session_s5'::uuid,
  'same confirmation key and payload returns existing session ID'
);

SELECT throws_ok(
  format(
    $$ SELECT public.confirm_watch_session(
         '40000000-0000-4000-8000-000000000001',
         %L::uuid,
         '00000000-0000-4000-8000-000000000001',
         's5',
         ARRAY['20000000-0000-4000-8000-000000000011'::uuid],
         ARRAY['50000000-0000-4000-8000-000000000001'::uuid]
       ) $$,
    :'cycle_r1_c1'
  ),
  '23505',
  NULL,
  'conflicting confirmation key payload is rejected'
);

SELECT throws_ok(
  format(
    $$ SELECT public.confirm_watch_session(
         '40000000-0000-4000-8000-000000000001',
         %L::uuid,
         '00000000-0000-4000-8000-000000000001',
         'special-ep',
         ARRAY['20000000-0000-4000-8000-000000000099'::uuid],
         ARRAY['50000000-0000-4000-8000-000000000001'::uuid]
       ) $$,
    :'cycle_r1_c1'
  ),
  '23514',
  NULL,
  'special episode in watch session is rejected'
);

SELECT throws_ok(
  format(
    $$ SELECT public.confirm_watch_session(
         '40000000-0000-4000-8000-000000000001',
         %L::uuid,
         '00000000-0000-4000-8000-000000000001',
         'cross-work-ep',
         ARRAY['20000000-0000-4000-8000-000000000201'::uuid],
         ARRAY['50000000-0000-4000-8000-000000000001'::uuid]
       ) $$,
    :'cycle_r1_c1'
  ),
  '23514',
  NULL,
  'cross-work episode in watch session is rejected'
);

SELECT throws_ok(
  format(
    $$ SELECT public.confirm_watch_session(
         '40000000-0000-4000-8000-000000000001',
         %L::uuid,
         '00000000-0000-4000-8000-000000000004',
         'non-member',
         ARRAY['20000000-0000-4000-8000-000000000011'::uuid],
         ARRAY['50000000-0000-4000-8000-000000000001'::uuid]
       ) $$,
    :'cycle_r1_c1'
  ),
  '42501',
  NULL,
  'non-member caller cannot confirm a watch session'
);

-- Historical privacy: renaming Lina does not alter snapshots.
UPDATE public.profiles SET display_name = 'Lina Renamed' WHERE id = '00000000-0000-4000-8000-000000000001';
SELECT is(
  (SELECT display_name_snapshot FROM public.memberships WHERE id = '50000000-0000-4000-8000-000000000001'),
  'Lina',
  'rename leaves membership display_name_snapshot unchanged'
);
SELECT is(
  (SELECT display_name_snapshot FROM public.watch_session_attendees
   WHERE session_id = :'session_s1' AND membership_id = '50000000-0000-4000-8000-000000000001'),
  'Lina',
  'rename leaves watch_session_attendees snapshot unchanged'
);
SELECT is(
  (SELECT proposer_display_name_snapshot FROM public.playlist_entries
   WHERE room_id = '40000000-0000-4000-8000-000000000001' AND position = 1),
  'Lina',
  'rename leaves playlist proposer snapshot unchanged'
);

-- Deleting external mapping preserves Tied IDs and Phil's viewing coverage.
DELETE FROM public.external_mappings WHERE id = '30000000-0000-4000-8000-000000000001';
SELECT is(
  (SELECT count(*)::integer FROM public.viewing_episode_coverage WHERE viewing_id = :'phil_rv_r1_c1'),
  6,
  'deleting external mapping preserves room viewing coverage (1-5 and 10)'
);

-- ---------------------------------------------------------------------------
-- 6. Join/rejoin boundary and removal preserves history
-- ---------------------------------------------------------------------------

-- Remove Phil from Room 1; history preserved, confirmation by removed Phil rejected.
UPDATE public.memberships
SET ended_at = clock_timestamp(), end_reason = 'removed'
WHERE id = '50000000-0000-4000-8000-000000000003';

SELECT is(
  (SELECT count(*)::integer FROM public.viewing_episode_coverage WHERE viewing_id = :'phil_rv_r1_c1'),
  6,
  'removing Phil preserves his personal viewing coverage'
);

SELECT throws_ok(
  format(
    $$ SELECT public.confirm_watch_session(
         '40000000-0000-4000-8000-000000000001',
         %L::uuid,
         '00000000-0000-4000-8000-000000000003',
         'removed-caller',
         ARRAY['20000000-0000-4000-8000-000000000011'::uuid],
         ARRAY['50000000-0000-4000-8000-000000000001'::uuid]
       ) $$,
    :'cycle_r1_c1'
  ),
  '42501',
  NULL,
  'removed member cannot confirm a watch session'
);

SELECT throws_ok(
  format(
    $$ SELECT public.confirm_watch_session(
         '40000000-0000-4000-8000-000000000001',
         %L::uuid,
         '00000000-0000-4000-8000-000000000001',
         'closed-attendee',
         ARRAY['20000000-0000-4000-8000-000000000011'::uuid],
         ARRAY['50000000-0000-4000-8000-000000000003'::uuid]
       ) $$,
    :'cycle_r1_c1'
  ),
  '23514',
  NULL,
  'closed attendee admission in watch session is rejected'
);

-- Rejoin Phil with a new admission; previous sessions produce zero gap.
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot, started_at)
VALUES ('50000000-0000-4000-8000-000000000013', '40000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000003', 'member', 'Phil Rejoined', clock_timestamp() + interval '1 second');

SELECT is(
  public.get_membership_catch_up_episode_ids(:'cycle_r1_c1', '50000000-0000-4000-8000-000000000013'),
  ARRAY[]::uuid[],
  'rejoined membership has no retroactive catch-up for earlier sessions'
);

-- ---------------------------------------------------------------------------
-- 7. Cycle lifecycle: second cycle preserves first, closed cycle rejects link
-- ---------------------------------------------------------------------------

SELECT public.start_next_cycle('40000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001') AS cycle_r1_c2 \gset

SELECT isnt(:'cycle_r1_c1'::uuid, :'cycle_r1_c2'::uuid, 'second cycle has a distinct ID');
SELECT is(public.get_cycle_resume_ordinal(:'cycle_r1_c2'), 1, 'second cycle starts fresh at ordinal 1');
SELECT is(public.get_cycle_resume_ordinal(:'cycle_r1_c1'), 11, 'first cycle history remains intact at ordinal 11');

SELECT throws_ok(
  format(
    $$ SELECT public.record_solo_viewing(
         '00000000-0000-4000-8000-000000000003',
         '10000000-0000-4000-8000-000000000001',
         ARRAY['20000000-0000-4000-8000-000000000008'::uuid],
         'phil-link-closed-cycle',
         %L::uuid
       ) $$,
    :'phil_rv_r1_c1'
  ),
  '23514',
  NULL,
  'new catch-up link to a closed cycle is rejected'
);

-- ---------------------------------------------------------------------------
-- 8. Resume gap check: 1-5 then 7 resumes at 8
-- ---------------------------------------------------------------------------

SELECT public.confirm_watch_session(
  '40000000-0000-4000-8000-000000000001',
  :'cycle_r1_c2',
  '00000000-0000-4000-8000-000000000001',
  'c2-s1',
  ARRAY[
    '20000000-0000-4000-8000-000000000001'::uuid,
    '20000000-0000-4000-8000-000000000002'::uuid,
    '20000000-0000-4000-8000-000000000003'::uuid,
    '20000000-0000-4000-8000-000000000004'::uuid,
    '20000000-0000-4000-8000-000000000005'::uuid,
    '20000000-0000-4000-8000-000000000007'::uuid
  ],
  ARRAY['50000000-0000-4000-8000-000000000001'::uuid]
) AS session_c2_s1 \gset

SELECT is(public.get_cycle_resume_ordinal(:'cycle_r1_c2'), 8, 'sessions 1-5 then 7 resume at ordinal 8');

SELECT * FROM finish();

ROLLBACK;
