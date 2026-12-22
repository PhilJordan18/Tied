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
# 4. The same solo catch-up sent twice at once, by someone who never attended:
#    both calls return the same viewing, and one room viewing exists.
# 5. The same room creation sent twice at once: one room, both calls return it.
# 6. Two links created at once for a room: both succeed, one stays live.
# 7. A link asked for while the room is archived, or while the creator's
#    admission ends: refused once the other connection commits, no link created.
# A refusal counts only with the message it should have, and a concurrent call
# only if it really waited for the other one.
set -euo pipefail

container="${1:-supabase_db_tied-test}"
run_id="$(date +%s)-$$"

psql_exec() {
  docker exec -i "$container" psql -U postgres -v ON_ERROR_STOP=1 -At "$@"
}

cleanup() {
  # After a failure, a transaction may still be open in the background.
  wait || true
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
DELETE FROM public.memberships WHERE room_id IN (
  SELECT id FROM public.rooms WHERE creator_id = '90000000-0000-4000-8000-000000000001'
);
DELETE FROM public.invitations WHERE room_id IN (
  SELECT id FROM public.rooms WHERE creator_id = '90000000-0000-4000-8000-000000000001'
);
DELETE FROM public.rooms WHERE creator_id = '90000000-0000-4000-8000-000000000001';
DELETE FROM public.episodes WHERE work_id = '91000000-0000-4000-8000-000000000001';
DELETE FROM public.works WHERE id = '91000000-0000-4000-8000-000000000001';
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

# Runs a call that must wait for the other connection, then be refused.
#   expect_refused <expected message> <sql>
expect_refused() {
  local out started=$SECONDS
  if out=$(psql_exec -c "$2" 2>&1); then
    echo "FAIL: the call succeeded, expected: $1"
    return 1
  fi
  case "$out" in
    *"$1"*) ;;
    *) echo "FAIL: expected '$1', got: $out"; return 1 ;;
  esac
  if [ $((SECONDS - started)) -lt 1 ]; then
    echo "FAIL: the call did not wait for the other connection"
    return 1
  fi
}

# Runs a call that must wait for the other connection, then succeed: prints its result.
expect_waited() {
  local out started=$SECONDS
  out=$(psql_exec -q -c "$1") || return 1
  if [ $((SECONDS - started)) -lt 1 ]; then
    echo "FAIL: the call did not wait for the other connection" >&2
    return 1
  fi
  echo "$out"
}

# Runs <sql> in a transaction kept open for a while.  hold <settings> <sql>
hold() {
  psql_exec -q >/dev/null <<SQL
$1
BEGIN;
$2
SELECT pg_sleep(2.5);
COMMIT;
SQL
}
trap cleanup EXIT
cleanup

echo "[1/7] Seeding synthetic records on $container..."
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

echo "[2/7] Test: concurrent start_next_cycle() calls serialize cleanly..."
psql_exec <<'SQL' >/dev/null &
BEGIN;
SELECT public.start_next_cycle('94000000-0000-4000-8000-000000000001', '91000000-0000-4000-8000-000000000001', '90000000-0000-4000-8000-000000000001');
SELECT pg_sleep(2.5);
COMMIT;
SQL
p1=$!
psql_exec <<'SQL' >/dev/null &
SELECT pg_sleep(1);
SELECT public.start_next_cycle('94000000-0000-4000-8000-000000000001', '91000000-0000-4000-8000-000000000001', '90000000-0000-4000-8000-000000000001');
SQL
p2=$!
wait "$p1"
wait "$p2"

active_cycles=$(psql_exec -c "SELECT count(*) FROM public.collective_cycles WHERE room_id = '94000000-0000-4000-8000-000000000001' AND closed_at IS NULL;")
total_cycles=$(psql_exec -c "SELECT count(*) FROM public.collective_cycles WHERE room_id = '94000000-0000-4000-8000-000000000001';")
if [ "$active_cycles" != "1" ] || [ "$total_cycles" != "2" ]; then
  echo "FAIL: expected 1 active and 2 total cycles, got active=$active_cycles total=$total_cycles"
  exit 1
fi
echo "PASS: concurrent cycle starts serialized (1 active, 2 total)."

echo "[3/7] Test: confirmation racing cycle closure..."
cycle_id=$(psql_exec -c "SELECT id FROM public.collective_cycles WHERE room_id = '94000000-0000-4000-8000-000000000001' AND closed_at IS NULL;")
psql_exec <<SQL >/dev/null &
BEGIN;
SELECT public.start_next_cycle('94000000-0000-4000-8000-000000000001', '91000000-0000-4000-8000-000000000001', '90000000-0000-4000-8000-000000000001');
SELECT pg_sleep(2.5);
COMMIT;
SQL
p1=$!
sleep 1
expect_refused "cycle_closed: cycle $cycle_id is closed" \
  "SELECT public.confirm_watch_session('94000000-0000-4000-8000-000000000001', '$cycle_id', '90000000-0000-4000-8000-000000000001', 'race-close-$run_id', ARRAY['92000000-0000-4000-8000-000000000001'::uuid], ARRAY['95000000-0000-4000-8000-000000000001'::uuid]);"
wait "$p1"
echo "PASS: confirm_watch_session blocked behind closure and rejected closed cycle."

echo "[4/7] Test: confirmation racing member removal..."
cycle_id_2=$(psql_exec -c "SELECT id FROM public.collective_cycles WHERE room_id = '94000000-0000-4000-8000-000000000001' AND closed_at IS NULL;")
psql_exec <<'SQL' >/dev/null &
BEGIN;
UPDATE public.memberships SET ended_at = clock_timestamp(), end_reason = 'removed' WHERE id = '95000000-0000-4000-8000-000000000002';
SELECT pg_sleep(2.5);
COMMIT;
SQL
p1=$!
sleep 1
expect_refused "invalid_attendee_admission: every attendee must have an open admission" \
  "SELECT public.confirm_watch_session('94000000-0000-4000-8000-000000000001', '$cycle_id_2', '90000000-0000-4000-8000-000000000001', 'race-remove-$run_id', ARRAY['92000000-0000-4000-8000-000000000001'::uuid], ARRAY['95000000-0000-4000-8000-000000000002'::uuid]);"
wait "$p1"
echo "PASS: confirm_watch_session blocked behind member removal and rejected closed admission."

echo "[5/7] Test: the same solo catch-up sent twice at once..."
solo="SELECT public.record_solo_viewing('90000000-0000-4000-8000-000000000001', '91000000-0000-4000-8000-000000000001', ARRAY['92000000-0000-4000-8000-000000000001'::uuid], 'race-solo-$run_id', '$cycle_id_2');"
psql_exec <<SQL >/dev/null &
BEGIN;
$solo
SELECT pg_sleep(2.5);
COMMIT;
SQL
p1=$!
sleep 1
second=$(psql_exec -c "$solo")
wait "$p1"
found=$(psql_exec -c "SELECT string_agg(kind || ':' || CASE WHEN kind = 'solo' THEN id::text ELSE '' END, ' ' ORDER BY kind) FROM public.viewings WHERE member_id = '90000000-0000-4000-8000-000000000001';")
if [ "$found" != "room: solo:$second" ]; then
  echo "FAIL: expected one room viewing and the solo viewing $second, got: $found"
  exit 1
fi
echo "PASS: both calls returned the same viewing, with one room viewing."

echo "[6/7] Test: the same room creation twice, and two links for one room, at once..."
# These operations read the caller from Auth.
as_creator="SET request.jwt.claims = '{\"sub\":\"90000000-0000-4000-8000-000000000001\"}'; SET request.jwt.claim.sub = '90000000-0000-4000-8000-000000000001';"
room="SELECT id FROM public.create_room('race-room-$run_id', 'Raced Room');"
link="SELECT id FROM public.create_invitation('94000000-0000-4000-8000-000000000001');"
# Two independent races, so they run side by side: they take different locks.
hold "$as_creator" "$room" &
p1=$!
hold "$as_creator" "$link" &
p2=$!
sleep 1
expect_waited "$as_creator $link" >/dev/null &
p3=$!
second=$(expect_waited "$as_creator $room")
wait "$p1"
wait "$p2"
wait "$p3"
found=$(psql_exec -c "SELECT string_agg(r.id || ':' || (SELECT count(*) FROM public.memberships m WHERE m.room_id = r.id), ' ') FROM public.rooms r WHERE r.create_request_key = 'race-room-$run_id';")
if [ "$found" != "$second:1" ]; then
  echo "FAIL: expected the room $second with one member, got: $found"
  exit 1
fi
echo "PASS: both calls returned the same room, with one member."
links=$(psql_exec -c "SELECT count(*) || ' created, ' || count(*) FILTER (WHERE revoked_at IS NULL) || ' live' FROM public.invitations WHERE room_id = '94000000-0000-4000-8000-000000000001';")
if [ "$links" != "2 created, 1 live" ]; then
  echo "FAIL: expected 2 created, 1 live, got: $links"
  exit 1
fi
echo "PASS: two links created at once, one stays live."

echo "[7/7] Test: a link racing the archive of the room, and the end of the creator's admission..."
# On two rooms, side by side. Whoever ends an admission locks the room first.
hold "" "UPDATE public.rooms SET archived_at = clock_timestamp() WHERE id = '94000000-0000-4000-8000-000000000001';" &
p1=$!
hold "" "SELECT 1 FROM public.rooms WHERE id = '$second' FOR UPDATE;
UPDATE public.memberships SET ended_at = clock_timestamp(), end_reason = 'succession' WHERE room_id = '$second';" &
p2=$!
sleep 1
expect_refused "room_archived" "$as_creator $link" &
p3=$!
expect_refused "room_unavailable" "$as_creator SELECT id FROM public.create_invitation('$second');"
wait "$p1"
wait "$p2"
wait "$p3"
links=$(psql_exec -c "SELECT count(*) FROM public.invitations WHERE room_id IN ('94000000-0000-4000-8000-000000000001', '$second');")
if [ "$links" != "2" ]; then
  echo "FAIL: expected no new link after the 2 of the previous test, got: $links"
  exit 1
fi
echo "PASS: both calls waited, were refused, and created nothing."

echo "ALL TWO-CONNECTION TESTS PASSED."
