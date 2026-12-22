#!/usr/bin/env bash
# #72: Two-connection concurrency verification script.
# Usage: supabase/tests/two_connections.sh [container_name]
# Default container name: supabase_db_tied-test (matches CI and #75).
#
# Verifies:
# 1. Concurrent start_next_cycle() calls serialize cleanly and leave exactly
#    one open cycle with sequential cycle numbers.
# 2. confirm_watch_session() racing start_next_cycle() (closure) serializes
#    cleanly: never confirms a session on a closed cycle.
# 3. confirm_watch_session() racing member removal serializes cleanly via row
#    locks: never records an attendee whose admission was already closed.
set -euo pipefail

container="${1:-supabase_db_tied-test}"
run_id="$(date +%s)-$$"

psql_exec() {
  docker exec -i "$container" psql -U postgres -v ON_ERROR_STOP=1 -At "$@"
}

cleanup() {
  docker exec -i "$container" psql -U postgres -At <<SQL >/dev/null 2>&1 || true
DELETE FROM public.viewing_episode_coverage WHERE viewing_id IN (
  SELECT id FROM public.viewings WHERE member_id IN (
    '90000000-0000-4000-8000-000000000001',
    '90000000-0000-4000-8000-000000000002'
  )
);
DELETE FROM public.viewings WHERE member_id IN (
  '90000000-0000-4000-8000-000000000001',
  '90000000-0000-4000-8000-000000000002'
);
DELETE FROM public.watch_session_attendees WHERE room_id = '94000000-0000-4000-8000-000000000001';
DELETE FROM public.watch_session_episodes WHERE session_id IN (
  SELECT id FROM public.watch_sessions WHERE room_id = '94000000-0000-4000-8000-000000000001'
);
DELETE FROM public.watch_sessions WHERE room_id = '94000000-0000-4000-8000-000000000001';
DELETE FROM public.collective_cycles WHERE room_id = '94000000-0000-4000-8000-000000000001';
DELETE FROM public.memberships WHERE room_id = '94000000-0000-4000-8000-000000000001';
DELETE FROM public.rooms WHERE id = '94000000-0000-4000-8000-000000000001';
DELETE FROM public.episodes WHERE work_id = '91000000-0000-4000-8000-000000000001';
DELETE FROM public.works WHERE id = '91000000-0000-4000-8000-000000000001';
DELETE FROM public.profile_preferences WHERE profile_id IN (
  '90000000-0000-4000-8000-000000000001',
  '90000000-0000-4000-8000-000000000002'
);
DELETE FROM public.profiles WHERE id IN (
  '90000000-0000-4000-8000-000000000001',
  '90000000-0000-4000-8000-000000000002'
);
DELETE FROM auth.users WHERE id IN (
  '90000000-0000-4000-8000-000000000001',
  '90000000-0000-4000-8000-000000000002'
);
SQL
}
trap cleanup EXIT
cleanup

echo "[1/4] Seeding synthetic records on $container..."
psql_exec <<'SQL' >/dev/null
INSERT INTO auth.users (id, email, raw_user_meta_data)
VALUES
  ('90000000-0000-4000-8000-000000000001', 'tc-creator@example.test', '{"display_name":"Creator"}'::jsonb),
  ('90000000-0000-4000-8000-000000000002', 'tc-member@example.test', '{"display_name":"Member"}'::jsonb);

INSERT INTO public.works (id, kind, title)
VALUES ('91000000-0000-4000-8000-000000000001', 'series', 'Concurrency Series');

INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
VALUES ('92000000-0000-4000-8000-000000000001', '91000000-0000-4000-8000-000000000001', 'regular', 1, 1, 1);

INSERT INTO public.rooms (id, name, creator_id)
VALUES ('94000000-0000-4000-8000-000000000001', 'Concurrency Room', '90000000-0000-4000-8000-000000000001');

INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot)
VALUES
  ('95000000-0000-4000-8000-000000000001', '94000000-0000-4000-8000-000000000001', '90000000-0000-4000-8000-000000000001', 'creator', 'Creator'),
  ('95000000-0000-4000-8000-000000000002', '94000000-0000-4000-8000-000000000001', '90000000-0000-4000-8000-000000000002', 'member', 'Member');
SQL

echo "[2/4] Test: concurrent start_next_cycle() calls serialize cleanly..."
psql_exec <<'SQL' >/dev/null &
BEGIN;
SELECT public.start_next_cycle('94000000-0000-4000-8000-000000000001', '91000000-0000-4000-8000-000000000001', '90000000-0000-4000-8000-000000000001');
SELECT pg_sleep(0.5);
COMMIT;
SQL
p1=$!
psql_exec <<'SQL' >/dev/null &
SELECT pg_sleep(0.1);
SELECT public.start_next_cycle('94000000-0000-4000-8000-000000000001', '91000000-0000-4000-8000-000000000001', '90000000-0000-4000-8000-000000000001');
SQL
p2=$!
wait "$p1" "$p2"

active_cycles=$(psql_exec -c "SELECT count(*) FROM public.collective_cycles WHERE room_id = '94000000-0000-4000-8000-000000000001' AND closed_at IS NULL;")
total_cycles=$(psql_exec -c "SELECT count(*) FROM public.collective_cycles WHERE room_id = '94000000-0000-4000-8000-000000000001';")
if [ "$active_cycles" != "1" ] || [ "$total_cycles" != "2" ]; then
  echo "FAIL: expected 1 active and 2 total cycles, got active=$active_cycles total=$total_cycles"
  exit 1
fi
echo "PASS: concurrent cycle starts serialized (1 active, 2 total)."

echo "[3/4] Test: confirmation racing cycle closure..."
cycle_id=$(psql_exec -c "SELECT id FROM public.collective_cycles WHERE room_id = '94000000-0000-4000-8000-000000000001' AND closed_at IS NULL;")
psql_exec <<SQL >/dev/null &
BEGIN;
SELECT public.start_next_cycle('94000000-0000-4000-8000-000000000001', '91000000-0000-4000-8000-000000000001', '90000000-0000-4000-8000-000000000001');
SELECT pg_sleep(0.5);
COMMIT;
SQL
p1=$!
sleep 0.1
if psql_exec -c "SELECT public.confirm_watch_session('94000000-0000-4000-8000-000000000001', '$cycle_id', '90000000-0000-4000-8000-000000000001', 'race-close-$run_id', ARRAY['92000000-0000-4000-8000-000000000001'::uuid], ARRAY['95000000-0000-4000-8000-000000000001'::uuid]);" >/dev/null 2>&1; then
  echo "FAIL: confirm_watch_session succeeded on a cycle being closed"
  wait "$p1" || true
  exit 1
fi
wait "$p1"
echo "PASS: confirm_watch_session blocked behind closure and rejected closed cycle."

echo "[4/4] Test: confirmation racing member removal..."
cycle_id_2=$(psql_exec -c "SELECT id FROM public.collective_cycles WHERE room_id = '94000000-0000-4000-8000-000000000001' AND closed_at IS NULL;")
psql_exec <<'SQL' >/dev/null &
BEGIN;
UPDATE public.memberships SET ended_at = clock_timestamp(), end_reason = 'removed' WHERE id = '95000000-0000-4000-8000-000000000002';
SELECT pg_sleep(0.5);
COMMIT;
SQL
p1=$!
sleep 0.1
if psql_exec -c "SELECT public.confirm_watch_session('94000000-0000-4000-8000-000000000001', '$cycle_id_2', '90000000-0000-4000-8000-000000000001', 'race-remove-$run_id', ARRAY['92000000-0000-4000-8000-000000000001'::uuid], ARRAY['95000000-0000-4000-8000-000000000002'::uuid]);" >/dev/null 2>&1; then
  echo "FAIL: confirm_watch_session succeeded for a member being removed"
  wait "$p1" || true
  exit 1
fi
wait "$p1"
echo "PASS: confirm_watch_session blocked behind member removal and rejected closed admission."

echo "ALL TWO-CONNECTION TESTS PASSED."
