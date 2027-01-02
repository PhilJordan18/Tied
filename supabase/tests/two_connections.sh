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
# 8. Requests to join (#17): the same request twice, the same approval twice,
#    and an approval against a refusal, the archive or the end of the link.
#    Someone who fails the check never waits for the lock of the room.
# 9. remove_member() (#58) against a confirmation, an approval, a new link and
#    itself, in both orders: nobody removed is recorded, no link outlives a
#    removal it did not wait for, and none ends in a deadlock.
# 10. The same evening confirmed twice at once (#46): with one key, with two keys,
#    and as the first evening of a series and of a film. One cycle, one session.
#    One key for two titles is a conflict. Someone outside the room never waits
#    for its lock, and someone removed while waiting is not told what is saved.
# 11. One title imported twice at once is one work (#32), and the purge waits for a
#    refresh in progress, then leaves that title alone.
# 12. The playlist (#38): one title proposed twice at once, by two people or by one;
#    two titles at once; a proposal and a withdrawal after a removal or an archive,
#    and against a session in both orders; a withdrawal against itself and a
#    proposal. Nobody outside waits.
# 13. The title in progress (#40): two titles started at once, or one twice; a start
#    and a stop against a session of the same title or of another; two stops; against a
#    proposal, a withdrawal, a removal, an archive and a new viewing. One title in
#    progress at most, and nobody outside waits.
# 14. Titles moved (#39): two titles at once, or one twice; against a proposal and a
#    withdrawal in both orders, a start, a stop that sends a title to the front, a
#    removal and an archive. An up-to-date title sent to the front during a proposal.
#    A whole new order (#42) against a move, in both orders, and sent twice.
#    One order per room, no title lost, and nobody outside waits.
# 15. Watching alone (#49): the first two evenings of a title at once open one viewing,
#    and one recording sent twice is one; a catch-up against a removal and a new
#    viewing of the room, in both orders. Nobody outside waits.
# 16. A person's list (#21), on two devices: a status against a removal, in both orders,
#    and two first statuses. The last one wins, without an error. So do pins (#25).
# 17. An evening looked for (#50) while it is being saved: found once it is; not found when the
#    save is undone; and refused to someone removed meanwhile. Nobody outside waits.
# 18. A member leaves (#59): twice at once, against a removal, an evening, a proposal and a
#    catch-up in both orders, and against a new link and an archive. Nobody who left is
#    recorded, the removal wins, and neither someone outside nor someone gone waits.
#    An archive (#61): the last two leave at once, one leaves twice, one leaves while a closing
#    waits. A departure after the archive is not a closing.
# 19. The creator hands the room over (#63): twice at once with two names, against the
#    departure or the removal of the person chosen, a link, an approval, a new viewing, a
#    session and an archive. One creator per room, no link outlives it, and nobody outside waits.
# 20. Someone alone closes their room (#64): twice at once, and against an approval, a
#    request, a handover, a departure, a link and a session. The room is open with one
#    creator, or closed with nobody in it, and nobody outside waits.
# 21. Who is told (#62): a removal and a handover twice, one against the other in both
#    orders, and a removal against a departure in both orders. One notification for each
#    event that took place. Two devices read the same ones at once,
#    and old ones are erased without a wait.
# 22. A session corrected (#51): twice at once, by one key and by two, and in both orders against
#    a confirmation, a departure, the removal of its author, a handover, an archive, a new
#    viewing, a catch-up and a start; what it would change, after a confirmation. One correction at most, everyone's progress follows, and nobody outside waits.
# 23. A session deleted (#256): twice at once by two people, and in both orders against a
#    correction, a confirmation, the same evening sent again, a departure, the removal of its
#    author, a handover, an archive, a new viewing and a catch-up; what it would change, after a
#    confirmation. It is deleted once, everyone's progress follows, and nobody outside waits.
# 24. An archive asked for (#60): two answers at once, an answer against its cancellation, a
#    session, a departure, a removal, a handover and an approval, in both orders; two requests;
#    archiving alone against itself, an approval and closing the room. The first one counts,
#    the room is archived or goes on, never half of each, and nobody outside waits.
# 25. A title watched again (#53): in a room, asked twice at once, and against an evening, a
#    correction, a deletion, a catch-up, a handover, an archive and a start, in both orders.
#    It opens once, only when nothing is left to watch, and nobody outside waits. Alone, two
#    rewatches at once are one, and an evening sent meanwhile joins it.
# 26. The waiting titles frozen (#44): against a move, a whole new order, a proposal, a start, a
#    withdrawal, a title sent back to the front, an unfreeze and an archive, in both orders; two
#    freezes, two unfreezes, and after a removal. One freeze, no frozen title moves, nobody outside waits.
# 27. A rating (#55) against an archive, a departure and a deletion, in both orders, after a
#    removal, and two at once: none moves once the room is archived or left, or the viewing empty.
# 28. A block (#183) set while a member waits to withdraw someone else's title, to correct
#    or delete a session, to freeze or unfreeze a playlist, or to rate a viewing: refused, and nothing changes. One set on the person chosen while a handover waits: refused.
# A refusal counts only with the message it should have, and a concurrent call
# only if it really waited for the other one.
set -euo pipefail

container="${1:-supabase_db_tied-test}"
run_id="$(date +%s)-$$"
answers=$(mktemp)

psql_exec() {
  docker exec -i "$container" psql -U postgres -v ON_ERROR_STOP=1 -At "$@"
}

cleanup() {
  # After a failure, a transaction may still be open in the background.
  wait || true
  rm -f "$answers"
  docker exec -i "$container" psql -U postgres -At <<SQL >/dev/null 2>&1 || true
DELETE FROM public.viewing_episode_coverage WHERE viewing_id IN (
  SELECT id FROM public.viewings WHERE member_id IN (
    '90000000-0000-4000-8000-000000000001',
    '90000000-0000-4000-8000-000000000002'
  )
);
DELETE FROM public.viewings WHERE member_id IN (
  '90000000-0000-4000-8000-000000000001',
  '90000000-0000-4000-8000-000000000002',
  '90000000-0000-4000-8000-000000000003',
  '90000000-0000-4000-8000-000000000004'
);
DELETE FROM public.library_entries WHERE member_id::text LIKE '90000000-0000-4000-8000-%';
DELETE FROM public.rewatch_reminders WHERE member_id::text LIKE '90000000-0000-4000-8000-%';
DELETE FROM public.watch_session_corrections WHERE room_id IN (
  SELECT id FROM public.rooms WHERE creator_id = '90000000-0000-4000-8000-000000000001'
);
DELETE FROM public.watch_session_attendees WHERE room_id IN (
  SELECT id FROM public.rooms WHERE creator_id = '90000000-0000-4000-8000-000000000001'
);
DELETE FROM public.watch_session_episodes WHERE session_id IN (
  SELECT s.id FROM public.watch_sessions s JOIN public.rooms r ON r.id = s.room_id
  WHERE r.creator_id = '90000000-0000-4000-8000-000000000001'
);
DELETE FROM public.watch_sessions WHERE room_id IN (
  SELECT id FROM public.rooms WHERE creator_id = '90000000-0000-4000-8000-000000000001'
);
DELETE FROM public.collective_cycles WHERE room_id IN (
  SELECT id FROM public.rooms WHERE creator_id = '90000000-0000-4000-8000-000000000001'
);
DELETE FROM public.join_requests WHERE room_id IN (
  SELECT id FROM public.rooms WHERE creator_id = '90000000-0000-4000-8000-000000000001'
);
DELETE FROM public.playlist_entries WHERE room_id IN (
  SELECT id FROM public.rooms WHERE creator_id = '90000000-0000-4000-8000-000000000001'
);
DELETE FROM public.notifications WHERE membership_id IN (SELECT id FROM public.memberships WHERE room_id IN (
  SELECT id FROM public.rooms WHERE creator_id = '90000000-0000-4000-8000-000000000001'
));
DELETE FROM public.archive_requests WHERE room_id IN (
  SELECT id FROM public.rooms WHERE creator_id = '90000000-0000-4000-8000-000000000001'
);
DELETE FROM public.playlist_freezes WHERE room_id IN (
  SELECT id FROM public.rooms WHERE creator_id = '90000000-0000-4000-8000-000000000001'
);
DELETE FROM public.memberships WHERE room_id IN (
  SELECT id FROM public.rooms WHERE creator_id = '90000000-0000-4000-8000-000000000001'
);
DELETE FROM public.invitations WHERE room_id IN (
  SELECT id FROM public.rooms WHERE creator_id = '90000000-0000-4000-8000-000000000001'
);
DELETE FROM public.rooms WHERE creator_id = '90000000-0000-4000-8000-000000000001';
BEGIN;
DELETE FROM public.external_mappings WHERE external_id LIKE 'race-%';
DELETE FROM public.episodes WHERE work_id IN (SELECT id FROM public.works WHERE title LIKE 'race-%');
DELETE FROM public.works WHERE title LIKE 'race-%';
DELETE FROM public.episodes WHERE work_id::text LIKE '91000000-0000-4000-8000-%';
DELETE FROM public.works WHERE id::text LIKE '91000000-0000-4000-8000-%';
COMMIT;
DELETE FROM public.profiles WHERE id IN (
  '90000000-0000-4000-8000-000000000001',
  '90000000-0000-4000-8000-000000000002',
  '90000000-0000-4000-8000-000000000003',
  '90000000-0000-4000-8000-000000000004'
);
DELETE FROM auth.users WHERE id IN (
  '90000000-0000-4000-8000-000000000001',
  '90000000-0000-4000-8000-000000000002',
  '90000000-0000-4000-8000-000000000003',
  '90000000-0000-4000-8000-000000000004'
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

# Runs <sql> in a transaction kept open until <n> calls wait for it (1 unless given), then
# 1.2 s more: expect_* checks that they waited. 0: nobody has to wait, 2.5 s.
#   hold <settings> <sql> [n]
hold() {
  psql_exec -q >/dev/null <<SQL
$1
BEGIN;
$2
$(until_waited "${3:-1}")
COMMIT;
SQL
}
# Gives up after 20 s: the call that never came is then a failure of its own.
until_waited() {
  cat <<SQL
DO \$\$ BEGIN
  SET LOCAL application_name = 'held';
  FOR i IN 1..200 LOOP
    EXIT WHEN (SELECT count(DISTINCT l.pid) FROM pg_locks l
      WHERE NOT l.granted AND pg_backend_pid() = ANY (pg_blocking_pids(l.pid))) >= $1;
    PERFORM pg_sleep(0.1);
  END LOOP;
  PERFORM pg_sleep(CASE $1 WHEN 0 THEN 2.5 ELSE 1.2 END);
END \$\$;
SQL
}

# Waits until every hold in the background has its locks, whatever the speed of the
# machine. Nothing else may run in the background at that point.
held() {
  local try running
  for try in $(seq 100); do
    running=$(jobs -rp | wc -l)
    if [ "$(psql_exec -c "SELECT count(*) FROM pg_stat_activity WHERE application_name = 'held';")" -ge "$running" ]; then return; fi
    sleep 0.2
  done
  echo "FAIL: the first calls never got their locks"
  exit 1
}
trap cleanup EXIT
cleanup

# These operations read the caller from Auth.
as_creator="SET request.jwt.claims = '{\"sub\":\"90000000-0000-4000-8000-000000000001\"}'; SET request.jwt.claim.sub = '90000000-0000-4000-8000-000000000001';"

echo "[1/28] Seeding synthetic records on $container..."
psql_exec <<'SQL' >/dev/null
INSERT INTO auth.users (id, email, raw_user_meta_data)
VALUES
  ('90000000-0000-4000-8000-000000000001', 'tc-creator@example.test', '{"display_name":"Creator"}'::jsonb),
  ('90000000-0000-4000-8000-000000000002', 'tc-member@example.test', '{"display_name":"Member"}'::jsonb),
  ('90000000-0000-4000-8000-000000000003', 'tc-guest@example.test', '{"display_name":"Guest"}'::jsonb),
  ('90000000-0000-4000-8000-000000000004', 'tc-noname@example.test', '{}'::jsonb);

INSERT INTO public.works (id, kind, title)
VALUES ('91000000-0000-4000-8000-000000000001', 'series', 'Concurrency Series');

INSERT INTO public.episodes (id, work_id, kind, season_number, episode_number, ordinal)
VALUES
  ('92000000-0000-4000-8000-000000000001', '91000000-0000-4000-8000-000000000001', 'regular', 1, 1, 1),
  ('92000000-0000-4000-8000-000000000002', '91000000-0000-4000-8000-000000000001', 'regular', 1, 2, 2);

-- A film and its unit, checked together at commit.
BEGIN;
INSERT INTO public.works (id, kind, title)
VALUES ('91000000-0000-4000-8000-000000000002', 'film', 'Concurrency Film');
INSERT INTO public.episodes (id, work_id, kind, ordinal)
VALUES ('92000000-0000-4000-8000-000000000003', '91000000-0000-4000-8000-000000000002', 'film', 1);
INSERT INTO public.works (id, kind, title)
VALUES ('91000000-0000-4000-8000-000000000003', 'film', 'Concurrency Film 2');
INSERT INTO public.episodes (id, work_id, kind, ordinal)
VALUES ('92000000-0000-4000-8000-000000000004', '91000000-0000-4000-8000-000000000003', 'film', 1);
COMMIT;

INSERT INTO public.rooms (id, name, creator_id)
VALUES ('94000000-0000-4000-8000-000000000001', 'Concurrency Room', '90000000-0000-4000-8000-000000000001');

INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot)
VALUES
  ('95000000-0000-4000-8000-000000000001', '94000000-0000-4000-8000-000000000001', '90000000-0000-4000-8000-000000000001', 'creator', 'Creator'),
  ('95000000-0000-4000-8000-000000000002', '94000000-0000-4000-8000-000000000001', '90000000-0000-4000-8000-000000000002', 'member', 'Member');
SQL

echo "[2/28] Test: concurrent start_next_cycle() calls serialize cleanly..."
next_cycle="SELECT public.start_next_cycle('94000000-0000-4000-8000-000000000001', '91000000-0000-4000-8000-000000000001', '90000000-0000-4000-8000-000000000001');"
hold "" "$next_cycle" &
p1=$!
held
expect_waited "$next_cycle" >/dev/null
wait "$p1"

active_cycles=$(psql_exec -c "SELECT count(*) FROM public.collective_cycles WHERE room_id = '94000000-0000-4000-8000-000000000001' AND closed_at IS NULL;")
total_cycles=$(psql_exec -c "SELECT count(*) FROM public.collective_cycles WHERE room_id = '94000000-0000-4000-8000-000000000001';")
if [ "$active_cycles" != "1" ] || [ "$total_cycles" != "2" ]; then
  echo "FAIL: expected 1 active and 2 total cycles, got active=$active_cycles total=$total_cycles"
  exit 1
fi
echo "PASS: concurrent cycle starts serialized (1 active, 2 total)."

echo "[3/28] Test: confirmation racing cycle closure..."
cycle_id=$(psql_exec -c "SELECT id FROM public.collective_cycles WHERE room_id = '94000000-0000-4000-8000-000000000001' AND closed_at IS NULL;")
hold "" "$next_cycle" &
p1=$!
held
expect_refused "cycle_closed" \
  "$as_creator SELECT public.confirm_watch_session('94000000-0000-4000-8000-000000000001', '91000000-0000-4000-8000-000000000001', '$cycle_id', 'race-close-$run_id', ARRAY['92000000-0000-4000-8000-000000000001'::uuid], ARRAY['95000000-0000-4000-8000-000000000001'::uuid], 1);"
wait "$p1"
echo "PASS: confirm_watch_session blocked behind closure and rejected closed cycle."

echo "[4/28] Test: confirmation racing member removal..."
cycle_id_2=$(psql_exec -c "SELECT id FROM public.collective_cycles WHERE room_id = '94000000-0000-4000-8000-000000000001' AND closed_at IS NULL;")
hold "$as_creator" "SELECT * FROM public.remove_member('94000000-0000-4000-8000-000000000001', '95000000-0000-4000-8000-000000000002');" &
p1=$!
held
expect_refused "invalid_attendee_admission" \
  "$as_creator SELECT public.confirm_watch_session('94000000-0000-4000-8000-000000000001', '91000000-0000-4000-8000-000000000001', '$cycle_id_2', 'race-remove-$run_id', ARRAY['92000000-0000-4000-8000-000000000001'::uuid], ARRAY['95000000-0000-4000-8000-000000000002'::uuid], 1);"
wait "$p1"
echo "PASS: confirm_watch_session blocked behind member removal and rejected closed admission."

echo "[5/28] Test: the same solo catch-up sent twice at once..."
solo="$as_creator SELECT viewing_id FROM public.record_solo_viewing('91000000-0000-4000-8000-000000000001', ARRAY['92000000-0000-4000-8000-000000000001'::uuid], 'race-solo-$run_id', '$cycle_id_2');"
hold "" "$solo" &
p1=$!
held
second=$(expect_waited "$solo")
wait "$p1"
found=$(psql_exec -c "SELECT string_agg(kind || ':' || CASE WHEN kind = 'solo' THEN id::text ELSE '' END, ' ' ORDER BY kind) FROM public.viewings WHERE member_id = '90000000-0000-4000-8000-000000000001';")
if [ "$found" != "room: solo:$second" ]; then
  echo "FAIL: expected one room viewing and the solo viewing $second, got: $found"
  exit 1
fi
echo "PASS: both calls returned the same viewing, with one room viewing."

echo "[6/28] Test: the same room creation twice, and two links for one room, at once..."
room="SELECT id FROM public.create_room('race-room-$run_id', 'Raced Room');"
link="SELECT id FROM public.create_invitation('94000000-0000-4000-8000-000000000001');"
# Two independent races, so they run side by side: they take different locks.
hold "$as_creator" "$room" &
p1=$!
hold "$as_creator" "$link" &
p2=$!
held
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

echo "[7/28] Test: a link racing the archive of the room, and the end of the creator's admission..."
# On two rooms, side by side. Whoever ends an admission locks the room first.
hold "" "UPDATE public.rooms SET archived_at = clock_timestamp() WHERE id = '94000000-0000-4000-8000-000000000001';" &
p1=$!
hold "" "SELECT 1 FROM public.rooms WHERE id = '$second' FOR UPDATE;
UPDATE public.memberships SET ended_at = clock_timestamp(), end_reason = 'succession' WHERE room_id = '$second';" &
p2=$!
held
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

echo "[8/28] Test: requests to join, seven races on seven rooms, side by side..."
as_guest="SET request.jwt.claims = '{\"sub\":\"90000000-0000-4000-8000-000000000003\"}'; SET request.jwt.claim.sub = '90000000-0000-4000-8000-000000000003';"
as_nameless="SET request.jwt.claims = '{\"sub\":\"90000000-0000-4000-8000-000000000004\"}'; SET request.jwt.claim.sub = '90000000-0000-4000-8000-000000000004';"
for race in accept refuse archive unlink ask unlink_ask accept_unlink; do
  declare "room_$race=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('$race-$run_id', '$race');")"
  room_id="room_$race"
  row=$(psql_exec -q -c "$as_creator SELECT id || ' ' || token FROM public.create_invitation('${!room_id}');")
  declare "link_$race=${row% *}" "token_$race=${row#* }"
  token="token_$race"
  case $race in
    ask|unlink_ask) ;;
    *) declare "request_$race=$(psql_exec -q -c "$as_guest SELECT request_id FROM public.request_to_join('${!token}');")" ;;
  esac
done
# answer <request> <accept>
answer() { echo "SELECT outcome FROM public.answer_join_request('$1', $2, 'Guest');"; }
ask="SELECT request_id FROM public.request_to_join('$token_ask');"
unlink() { echo "SELECT id FROM public.revoke_invitation('$1');"; }

second_ask=$(mktemp)
trap 'cleanup; rm -f "$second_ask"' EXIT
pids=()
hold "$as_creator" "$(answer "$request_accept" true)" & pids+=($!)
hold "$as_creator" "$(answer "$request_refuse" false)" & pids+=($!)
hold "" "UPDATE public.rooms SET archived_at = clock_timestamp() WHERE id = '$room_archive';" & pids+=($!)
hold "$as_creator" "$(unlink "$link_unlink")" & pids+=($!)
hold "$as_guest" "$ask" & pids+=($!)
hold "$as_creator" "$(unlink "$link_unlink_ask")" & pids+=($!)
hold "$as_creator" "$(answer "$request_accept_unlink" true)" & pids+=($!)
held
expect_waited "$as_creator $(answer "$request_accept" true)" >/dev/null & pids+=($!)
expect_refused "join_request_closed" "$as_creator $(answer "$request_refuse" true)" & pids+=($!)
expect_refused "room_archived" "$as_creator $(answer "$request_archive" true)" & pids+=($!)
expect_refused "join_request_closed" "$as_creator $(answer "$request_unlink" true)" & pids+=($!)
expect_refused "invitation_unavailable" "$as_guest SELECT state FROM public.request_to_join('$token_unlink_ask');" & pids+=($!)
expect_waited "$as_creator $(unlink "$link_accept_unlink")" >/dev/null & pids+=($!)
# Started before the next check, which can be slow: it has to find the room locked.
expect_waited "$as_guest $ask" > "$second_ask" & pids+=($!)
# Not the creator: refused while the room is locked, without waiting for it.
at_once=$(psql_exec -c "SET lock_timeout = '200ms'; $as_guest $(answer "$request_accept" true)" 2>&1 || true)
for pid in "${pids[@]}"; do wait "$pid"; done
case "$at_once" in
  *room_unavailable*) ;;
  *) echo "FAIL: someone else's answer should be refused at once, got: $at_once"; exit 1 ;;
esac
found=$(psql_exec -c "SELECT string_agg(r.name || ':' || (SELECT string_agg(COALESCE(q.outcome, 'open'), ',') FROM public.join_requests q WHERE q.room_id = r.id) || ':' || (SELECT count(*) - 1 FROM public.memberships m WHERE m.room_id = r.id), ' ' ORDER BY r.name COLLATE \"C\") FROM public.rooms r WHERE r.create_request_key LIKE '%-$run_id' AND EXISTS (SELECT 1 FROM public.join_requests q WHERE q.room_id = r.id);")
if [ "$found" != "accept:accepted:1 accept_unlink:accepted:1 archive:closed:0 ask:open:0 refuse:refused:0 unlink:closed:0" ]; then
  echo "FAIL: unexpected requests and arrivals: $found"
  exit 1
fi
if [ "$(cat "$second_ask")" != "$(psql_exec -c "SELECT id FROM public.join_requests WHERE room_id = '$room_ask';")" ]; then
  echo "FAIL: the same request sent twice returned two requests"
  exit 1
fi
# Refused, or without a name, with a link still live: the check comes before the lock.
hold "" "SELECT 1 FROM public.rooms WHERE id = '$room_refuse' FOR UPDATE;" 0 &
p1=$!
held
at_once=$(psql_exec -c "SET lock_timeout = '200ms'; $as_guest SELECT state FROM public.request_to_join('$token_refuse');" 2>&1 || true)
nameless=$(psql_exec -c "SET lock_timeout = '200ms'; $as_nameless SELECT state FROM public.request_to_join('$token_refuse');" 2>&1 || true)
wait "$p1"
case "$nameless" in
  *display_name_required*) ;;
  *) echo "FAIL: someone without a name should be answered at once, got: $nameless"; exit 1 ;;
esac
case "$at_once" in
  *invitation_unavailable*) ;;
  *) echo "FAIL: a refused person should be answered at once, got: $at_once"; exit 1 ;;
esac
echo "PASS: one request, one arrival per approval, and nothing accepted once closed."

echo "[9/28] Test: removals, five races on five rooms, side by side..."
for race in confirmed approve approved relink linked; do
  declare "room_$race=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('rm-$race-$run_id', 'rm-$race');")"
  room_id="room_$race"
  declare "member_$race=$(psql_exec -q -c "INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('${!room_id}', '90000000-0000-4000-8000-000000000002', 'Member') RETURNING id;")"
  token=$(psql_exec -q -c "$as_creator SELECT token FROM public.create_invitation('${!room_id}');")
  declare "request_$race=$(psql_exec -q -c "$as_guest SELECT request_id FROM public.request_to_join('$token');")"
done
cycle_id_3=$(psql_exec -q -c "SELECT public.start_next_cycle('$room_confirmed', '91000000-0000-4000-8000-000000000001', '90000000-0000-4000-8000-000000000001');")
remove() { echo "SELECT ended_at FROM public.remove_member('$1', '$2');"; }
new_link() { echo "SELECT id FROM public.create_invitation('$1');"; }

pids=()
hold "$as_creator" "SELECT public.confirm_watch_session('$room_confirmed', '91000000-0000-4000-8000-000000000001', '$cycle_id_3', 'rm-$run_id', ARRAY['92000000-0000-4000-8000-000000000001'::uuid], ARRAY['$member_confirmed'::uuid], 1);" & pids+=($!)
hold "$as_creator" "$(remove "$room_approve" "$member_approve")" 2 & pids+=($!)
hold "$as_creator" "$(answer "$request_approved" true)" & pids+=($!)
hold "$as_creator" "$(remove "$room_relink" "$member_relink")" & pids+=($!)
hold "$as_creator" "$(new_link "$room_linked")" & pids+=($!)
held
expect_waited "$as_creator $(remove "$room_confirmed" "$member_confirmed")" >/dev/null & pids+=($!)
expect_refused "join_request_closed" "$as_creator $(answer "$request_approve" true)" & pids+=($!)
expect_waited "$as_creator $(remove "$room_approved" "$member_approved")" >/dev/null & pids+=($!)
expect_waited "$as_creator $(new_link "$room_relink")" >/dev/null & pids+=($!)
expect_waited "$as_creator $(remove "$room_linked" "$member_linked")" >/dev/null & pids+=($!)
second=$(expect_waited "$as_creator $(remove "$room_approve" "$member_approve")")
for pid in "${pids[@]}"; do wait "$pid"; done
# Per room: people in it, creator included, then live links.
found=$(psql_exec -c "SELECT string_agg(r.name || ':' || (SELECT count(*) FROM public.memberships m WHERE m.room_id = r.id AND m.ended_at IS NULL) || ':' || (SELECT count(*) FROM public.invitations i WHERE i.room_id = r.id AND i.revoked_at IS NULL), ' ' ORDER BY r.name COLLATE \"C\") FROM public.rooms r WHERE r.create_request_key LIKE 'rm-%-$run_id';")
if [ "$found" != "rm-approve:1:0 rm-approved:2:0 rm-confirmed:1:0 rm-linked:1:0 rm-relink:1:1" ]; then
  echo "FAIL: unexpected people and links: $found"
  exit 1
fi
found=$(psql_exec -c "SELECT m.ended_at || ' ' || (SELECT count(*) FROM public.watch_session_attendees a WHERE a.membership_id = '$member_confirmed') FROM public.memberships m WHERE m.id = '$member_approve';")
if [ "$found" != "$second 1" ]; then
  echo "FAIL: expected the first removal's date and one attendee, $second 1, got: $found"
  exit 1
fi
echo "PASS: every call waited, and each room ends in one consistent state."

echo "[10/28] Test: one evening confirmed twice at once, six races on six rooms, side by side..."
series=91000000-0000-4000-8000-000000000001
film=91000000-0000-4000-8000-000000000002
# evening <race> <key> [work]
evening() {
  local room="room_$1" me="me_$1" work=$series episode=92000000-0000-4000-8000-000000000001 cycle=NULL
  if [ "$1" = film ] || [ "${3:-}" = "$film" ]; then work=$film episode=92000000-0000-4000-8000-000000000003; fi
  if [ "$1" = keys ]; then cycle="'$cycle_id_4'"; fi
  echo "SELECT session_id, already_recorded FROM public.confirm_watch_session('${!room}', '$work', $cycle, '$2', ARRAY['$episode'::uuid], ARRAY['${!me}'::uuid], 1);"
}
for race in same keys first film titles gone; do
  declare "room_$race=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('ev-$race-$run_id', 'ev-$race');")"
  room_id="room_$race"
  declare "me_$race=$(psql_exec -q -c "SELECT id FROM public.memberships WHERE room_id = '${!room_id}';")"
done
member_gone=$(psql_exec -q -c "INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('$room_gone', '90000000-0000-4000-8000-000000000002', 'Member') RETURNING id;")
as_member="SET request.jwt.claims = '{\"sub\":\"90000000-0000-4000-8000-000000000002\"}'; SET request.jwt.claim.sub = '90000000-0000-4000-8000-000000000002';"
psql_exec -q -c "$as_member $(evening gone one)" >/dev/null
cycle_id_4=$(psql_exec -q -c "SELECT public.start_next_cycle('$room_keys', '$series', '90000000-0000-4000-8000-000000000001');")

pids=()
for race in same keys first film titles; do
  hold "$as_creator" "$(evening $race one)" & pids+=($!)
done
hold "$as_creator" "$(remove "$room_gone" "$member_gone")" & pids+=($!)
held
expect_refused "room_progress_changed" "$as_creator $(evening keys two)" & pids+=($!)
expect_refused "room_progress_changed" "$as_creator $(evening first two)" & pids+=($!)
expect_refused "room_progress_changed" "$as_creator $(evening film two)" & pids+=($!)
expect_refused "confirmation_key_conflict" "$as_creator $(evening titles one "$film")" & pids+=($!)
expect_refused "room_unavailable" "$as_member $(evening gone one)" & pids+=($!)
expect_waited "$as_creator $(evening same one)" > "$answers" & pids+=($!)
# Without the early check, it would end with "canceling statement due to lock timeout".
outside=$(psql_exec -c "SET lock_timeout = '200ms'; $as_guest $(evening same guest)" 2>&1 || true)
case "$outside" in
  *room_unavailable*) ;;
  *) echo "FAIL: someone outside should be refused, got: $outside"; exit 1 ;;
esac
for pid in "${pids[@]}"; do wait "$pid"; done
# Per room: cycles, then sessions.
found=$(psql_exec -c "SELECT string_agg(r.name || ':' || (SELECT count(*) FROM public.collective_cycles c WHERE c.room_id = r.id) || ':' || (SELECT count(*) FROM public.watch_sessions s WHERE s.room_id = r.id), ' ' ORDER BY r.name COLLATE \"C\") FROM public.rooms r WHERE r.create_request_key LIKE 'ev-%-$run_id';")
if [ "$found" != "ev-film:1:1 ev-first:1:1 ev-gone:1:1 ev-keys:1:1 ev-same:1:1 ev-titles:1:1" ]; then
  echo "FAIL: expected one cycle and one session per room, got: $found"
  exit 1
fi
session=$(psql_exec -c "SELECT id FROM public.watch_sessions WHERE room_id = '$room_same';")
if [ "$(cat "$answers")" != "$session|t" ]; then
  echo "FAIL: the second call should return $session as already recorded, got: $(cat "$answers")"
  exit 1
fi
echo "PASS: one cycle and one session per evening, and the second call is told."

echo "[11/28] Test: a title imported twice at once, and a refresh racing the purge..."
import() {
  echo "SELECT public.catalog_import_work(jsonb_build_object('provider', 'tmdb', 'external_kind', 'movie', 'external_id', '$1', 'fetched_at', now(), 'work', '{\"kind\": \"film\", \"title\": \"$1\", \"airing\": false}'::jsonb, 'segments', '[]'::jsonb, 'episodes', '[{\"kind\": \"film\", \"air_date\": \"2018-09-01\"}]'::jsonb)) ->> 'created';"
}
psql_exec -q -c "$(import "race-old-$run_id")" >/dev/null
psql_exec -q -c "UPDATE public.external_mappings SET fetched_at = now() - interval '7 months', refresh_due_at = now() - interval '2 months' WHERE external_id = 'race-old-$run_id';"
pids=()
hold "" "$(import "race-new-$run_id")" & pids+=($!)
hold "" "$(import "race-old-$run_id")" & pids+=($!)
held
expect_waited "SELECT public.catalog_purge_expired();" >/dev/null & pids+=($!)
second=$(expect_waited "$(import "race-new-$run_id")")
for pid in "${pids[@]}"; do wait "$pid"; done
found=$(psql_exec -c "SELECT string_agg(w.title || ':' || (SELECT count(*) FROM public.external_mappings m WHERE m.work_id = w.id), ' ' ORDER BY w.title) FROM public.works w WHERE w.title LIKE 'race-%';")
if [ "$second $found" != "false race-new-$run_id:1 race-old-$run_id:1" ]; then
  echo "FAIL: expected one work per title, both kept, got: $second $found"
  exit 1
fi
echo "PASS: one work per title, and the purge left the refreshed one."

echo "[12/28] Test: the playlist, thirteen races on thirteen rooms, side by side..."
propose() { local room="room_$1"; echo "SELECT entry_id, already_proposed FROM public.propose_title('${!room}', '$2');"; }
withdraw() { local room="room_$1" entry="entry_$1"; echo "SELECT public.withdraw_title('${!room}', '${!entry}');"; }
archive() { local room="room_$1"; echo "UPDATE public.rooms SET archived_at = clock_timestamp() WHERE id = '${!room}';"; }
# pl_<race>: what the first call does, then the second.
for race in two_people one_person two_titles removed_propose removed_withdraw archived_propose archived_withdraw \
  session_withdraw withdraw_session session_propose propose_session withdraw_twice withdraw_propose; do
  declare "room_$race=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('pl-$race-$run_id', 'pl-$race');")"
  room_id="room_$race"
  declare "me_$race=$(psql_exec -q -c "SELECT id FROM public.memberships WHERE room_id = '${!room_id}';")"
  declare "member_$race=$(psql_exec -q -c "INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('${!room_id}', '90000000-0000-4000-8000-000000000002', 'Member') RETURNING id;")"
  case $race in
    two_people|one_person|two_titles|removed_propose|archived_propose|session_propose|propose_session) ;;
    *) declare "entry_$race=$(psql_exec -q -c "$as_member SELECT entry_id FROM public.propose_title('${!room_id}', '$series');")" ;;
  esac
done

propose_again=$(mktemp)
withdraw_again=$(mktemp)
trap 'cleanup; rm -f "$second_ask" "$propose_again" "$withdraw_again"' EXIT
pids=()
hold "$as_creator" "$(propose two_people "$series")" & pids+=($!)
hold "$as_member" "$(propose one_person "$series")" & pids+=($!)
hold "$as_creator" "$(propose two_titles "$series")" & pids+=($!)
hold "$as_creator" "$(remove "$room_removed_propose" "$member_removed_propose")" & pids+=($!)
hold "$as_creator" "$(remove "$room_removed_withdraw" "$member_removed_withdraw")" & pids+=($!)
hold "" "$(archive archived_propose)" & pids+=($!)
hold "" "$(archive archived_withdraw)" & pids+=($!)
hold "$as_creator" "$(evening session_withdraw pl)" & pids+=($!)
hold "$as_member" "$(withdraw withdraw_session)" & pids+=($!)
# The room is locked first and the session confirmed later, once the proposal waits:
# a date read before the lock would be older than the session.
hold "$as_creator" "SELECT 1 FROM public.rooms WHERE id = '$room_session_propose' FOR UPDATE; $(until_waited 1)
$(evening session_propose pl)" & pids+=($!)
hold "$as_member" "$(propose propose_session "$series")" & pids+=($!)
hold "$as_member" "$(withdraw withdraw_twice)" & pids+=($!)
hold "$as_member" "$(withdraw withdraw_propose)" & pids+=($!)
held
expect_refused "title_already_proposed" "$as_member $(propose two_people "$series")" & pids+=($!)
expect_waited "$as_member $(propose one_person "$series")" > "$propose_again" & pids+=($!)
expect_waited "$as_member $(propose two_titles "$film")" >/dev/null & pids+=($!)
expect_refused "room_unavailable" "$as_member $(propose removed_propose "$series")" & pids+=($!)
expect_refused "room_unavailable" "$as_member $(withdraw removed_withdraw)" & pids+=($!)
expect_refused "room_archived" "$as_member $(propose archived_propose "$series")" & pids+=($!)
expect_refused "room_archived" "$as_member $(withdraw archived_withdraw)" & pids+=($!)
expect_refused "title_already_started" "$as_member $(withdraw session_withdraw)" & pids+=($!)
expect_waited "$as_creator $(evening withdraw_session pl)" >/dev/null & pids+=($!)
expect_waited "$as_member $(propose session_propose "$series")" >/dev/null & pids+=($!)
expect_waited "$as_creator $(evening propose_session pl)" >/dev/null & pids+=($!)
expect_waited "$as_member $(withdraw withdraw_twice)" > "$withdraw_again" & pids+=($!)
expect_waited "$as_creator $(propose withdraw_propose "$series")" >/dev/null & pids+=($!)
for pid in "${pids[@]}"; do wait "$pid"; done
hold "" "SELECT 1 FROM public.rooms WHERE id = '$room_two_people' FOR UPDATE;" 0 &
p1=$!
held
outside=$(psql_exec -c "SET lock_timeout = '200ms'; $as_guest $(propose two_people "$series")" 2>&1 || true)
outside_withdraw=$(psql_exec -c "SET lock_timeout = '200ms'; $as_guest SELECT public.withdraw_title('$room_two_people', NULL);" 2>&1 || true)
wait "$p1"
case "$outside$outside_withdraw" in
  *room_unavailable*room_unavailable*) ;;
  *) echo "FAIL: someone outside should be refused at once, got: $outside $outside_withdraw"; exit 1 ;;
esac
# Per room: the titles with their position and their proposer, then the sessions.
found=$(psql_exec -c "SELECT string_agg(substr(r.name, 4) || ':' || COALESCE((SELECT string_agg(e.position || e.proposer_display_name_snapshot, ',' ORDER BY e.position) FROM public.playlist_entries e WHERE e.room_id = r.id), '-') || ':' || (SELECT count(*) FROM public.watch_sessions s WHERE s.room_id = r.id), ' ' ORDER BY r.name COLLATE \"C\") FROM public.rooms r WHERE r.create_request_key LIKE 'pl-%-$run_id';")
if [ "$found" != "archived_propose:-:0 archived_withdraw:1Member:0 one_person:1Member:0 propose_session:1Member:1 removed_propose:-:0 removed_withdraw:1Member:0 session_propose:1Member:1 session_withdraw:1Member:1 two_people:1Creator:0 two_titles:1Creator,2Member:0 withdraw_propose:1Creator:0 withdraw_session:-:1 withdraw_twice:-:0" ]; then
  echo "FAIL: unexpected playlists: $found"
  exit 1
fi
entry=$(psql_exec -c "SELECT id FROM public.playlist_entries WHERE room_id = '$room_one_person';")
if [ "$(cat "$propose_again") $(cat "$withdraw_again")" != "$entry|t f" ]; then
  echo "FAIL: expected $entry|t f for the calls sent twice, got: $(cat "$propose_again") $(cat "$withdraw_again")"
  exit 1
fi
# A proposal that waited for a session of the same title is dated after it.
entry_session_propose=$(psql_exec -c "SELECT id FROM public.playlist_entries WHERE room_id = '$room_session_propose';")
if [ "$(psql_exec -q -c "$as_member $(withdraw session_propose)")" != t ]; then
  echo "FAIL: a title proposed after its session should be taken out"
  exit 1
fi
entry_propose_session=$(psql_exec -c "SELECT id FROM public.playlist_entries WHERE room_id = '$room_propose_session';")
late=$(psql_exec -c "$as_member $(withdraw propose_session)" 2>&1 || true)
case "$late" in
  *title_already_started*) ;;
  *) echo "FAIL: a title proposed before its session should stay, got: $late"; exit 1 ;;
esac
echo "PASS: one entry per title, one position per entry, and every call saw what came before it."

echo "[13/28] Test: the title in progress, sixteen races on sixteen rooms, side by side..."
start() { local room="room_$1" entry="$2_$1"; echo "SELECT already_started FROM public.start_title('${!room}', '${!entry}');"; }
stop() { local room="room_$1" entry="$2_$1"; echo "SELECT public.stop_title('${!room}', '${!entry}', true);"; }
# Each room has the series, then the film, both waiting; <race>: the first call, then
# the second. The film is started beforehand where a race needs a title in progress.
for race in two_starts same_start session_start start_session start_other session_stop stop_session \
  session_other start_withdraw withdraw_start front removed_start archived_stop cycle_start two_stops session_stop_series; do
  declare "room_$race=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('ct-$race-$run_id', 'ct-$race');")"
  room_id="room_$race"
  row=$(psql_exec -q <<SQL
INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('${!room_id}', '90000000-0000-4000-8000-000000000002', 'Member');
SELECT string_agg(id::text, ' ' ORDER BY role) FROM public.memberships WHERE room_id = '${!room_id}';
SQL
)
  declare "me_$race=${row% *}" "member_$race=${row#* }"
  if [ "$race" = cycle_start ]; then psql_exec -q -c "$as_creator $(evening cycle_start before "$film")" >/dev/null; fi
  declare "series_$race=$(psql_exec -q -c "$as_member SELECT entry_id FROM public.propose_title('${!room_id}', '$series');")"
  declare "film_$race=$(psql_exec -q -c "$as_member SELECT entry_id FROM public.propose_title('${!room_id}', '$film');")"
  case $race in
    session_start|session_stop|stop_session|session_other|front|archived_stop)
      psql_exec -q -c "$as_member $(start $race film)" >/dev/null ;;
    session_stop_series)
      psql_exec -q -c "$as_member $(start $race series)" >/dev/null ;;
    two_stops)
      psql_exec -q -c "$as_creator $(evening two_stops before)" >/dev/null
      psql_exec -q -c "$as_member $(start two_stops series)" >/dev/null ;;
  esac
done
entry_start_withdraw=$film_start_withdraw
entry_withdraw_start=$film_withdraw_start

start_again=$(mktemp)
stop_again=$(mktemp)
trap 'cleanup; rm -f "$second_ask" "$propose_again" "$withdraw_again" "$start_again" "$stop_again"' EXIT
pids=()
hold "$as_creator" "$(start two_starts series)" & pids+=($!)
hold "$as_creator" "$(start same_start film)" & pids+=($!)
hold "$as_creator" "$(evening session_start ct "$film")" & pids+=($!)
hold "$as_member" "$(start start_session film)" & pids+=($!)
hold "$as_member" "$(start start_other film)" & pids+=($!)
hold "$as_creator" "$(evening session_stop ct "$film")" & pids+=($!)
hold "$as_creator" "$(evening session_stop_series ct)" & pids+=($!)
hold "$as_member" "$(stop stop_session film)" & pids+=($!)
hold "$as_creator" "$(evening session_other ct)" & pids+=($!)
hold "$as_creator" "$(start start_withdraw film)" & pids+=($!)
hold "$as_member" "$(withdraw withdraw_start)" & pids+=($!)
hold "$as_creator" "$(stop front film)" 2 & pids+=($!)
hold "$as_creator" "$(remove "$room_removed_start" "$member_removed_start")" & pids+=($!)
hold "$as_creator" "$(stop two_stops series)" & pids+=($!)
hold "" "$(archive archived_stop)" & pids+=($!)
hold "" "SELECT public.start_next_cycle('$room_cycle_start', '$film', '90000000-0000-4000-8000-000000000001');" & pids+=($!)
held
expect_refused "title_in_progress" "$as_member $(start two_starts film)" & pids+=($!)
expect_waited "$as_member $(start same_start film)" > "$start_again" & pids+=($!)
expect_waited "$as_member $(start session_start series)" >/dev/null & pids+=($!)
expect_waited "$as_creator $(evening start_session ct "$film")" >/dev/null & pids+=($!)
expect_waited "$as_creator $(evening start_other ct)" >/dev/null & pids+=($!)
expect_waited "$as_member $(stop session_stop film)" >/dev/null & pids+=($!)
expect_waited "$as_member $(stop session_stop_series series)" >/dev/null & pids+=($!)
expect_waited "$as_creator $(evening stop_session ct "$film")" >/dev/null & pids+=($!)
expect_waited "$as_member $(stop session_other film)" >/dev/null & pids+=($!)
expect_refused "title_already_started" "$as_member $(withdraw start_withdraw)" & pids+=($!)
expect_refused "proposal_unavailable" "$as_creator $(start withdraw_start film)" & pids+=($!)
expect_waited "$as_member $(propose front 91000000-0000-4000-8000-000000000003)" >/dev/null & pids+=($!)
expect_waited "$as_creator $(start front series)" >/dev/null & pids+=($!)
expect_refused "room_unavailable" "$as_member $(start removed_start film)" & pids+=($!)
expect_waited "$as_member $(stop two_stops series)" > "$stop_again" & pids+=($!)
expect_refused "room_archived" "$as_member $(stop archived_stop film)" & pids+=($!)
expect_waited "$as_member $(start cycle_start film)" >/dev/null & pids+=($!)
for pid in "${pids[@]}"; do wait "$pid"; done
hold "" "SELECT 1 FROM public.rooms WHERE id = '$room_two_starts' FOR UPDATE;" 0 &
p1=$!
held
outside=$(psql_exec -c "SET lock_timeout = '200ms'; $as_guest $(start two_starts film)" 2>&1 || true)
outside_stop=$(psql_exec -c "SET lock_timeout = '200ms'; $as_guest $(stop two_starts series)" 2>&1 || true)
wait "$p1"
case "$outside$outside_stop" in
  *room_unavailable*room_unavailable*) ;;
  *) echo "FAIL: someone outside should be refused at once, got: $outside $outside_stop"; exit 1 ;;
esac
# Per room: the titles (1 the series, 2 and 3 the films) and what became of them, in
# order, then the sessions.
found=$(psql_exec -c "SELECT string_agg(substr(r.name, 4) || ':' || (SELECT string_agg(right(e.work_id::text, 1) || COALESCE(e.outcome, CASE WHEN e.position IS NULL THEN 'now' ELSE 'wait' END), ',' ORDER BY e.ended_at NULLS FIRST, e.position NULLS FIRST) FROM public.playlist_entries e WHERE e.room_id = r.id) || ':' || (SELECT count(*) FROM public.watch_sessions s WHERE s.room_id = r.id), ' ' ORDER BY r.name COLLATE \"C\") FROM public.rooms r WHERE r.create_request_key LIKE 'ct-%-$run_id';")
if [ "$found" != "archived_stop:2now,1wait:0 cycle_start:2now,1wait:1 front:1now,2wait,3wait:0 removed_start:1wait,2wait:0 same_start:2now,1wait:0 session_other:2wait,1wait:1 session_start:1now,2finished:1 session_stop:1wait,2finished:1 session_stop_series:2wait,1stopped:1 start_other:2now,1wait:1 start_session:2now,1wait:1 start_withdraw:2now,1wait:0 stop_session:2wait,1wait:1 two_starts:1now,2wait:0 two_stops:1wait,2wait:1 withdraw_start:1wait:0" ]; then
  echo "FAIL: unexpected titles: $found"
  exit 1
fi
if [ "$(cat "$start_again") $(cat "$stop_again")" != "t f" ]; then
  echo "FAIL: expected t f for the start and the stop sent twice, got: $(cat "$start_again") $(cat "$stop_again")"
  exit 1
fi
echo "PASS: one title in progress at most, and every call saw what came before it."

echo "[14/28] Test: titles moved, fifteen races on fifteen rooms, side by side..."
third=91000000-0000-4000-8000-000000000003
# move <race> <title> [the title it comes after]
move() { local room="room_$1" entry="$2_$1" after=NULL a="${3:-}_$1"; if [ -n "${3:-}" ]; then after="'${!a}'"; fi; echo "SELECT public.move_title('${!room}', '${!entry}', $after);"; }
# reorder <race>: the third title first, for someone who saw the three in that order.
reorder() { local room="room_$1" s="series_$1" f="film_$1" t="third_$1"; echo "SELECT public.reorder_playlist('${!room}', ARRAY['${!s}', '${!f}', '${!t}']::uuid[], ARRAY['${!t}', '${!s}', '${!f}']::uuid[]);"; }
# Each room has the series, the film and the third title, in that order, except where
# the third one is proposed during the race. <race>: the first call, then the second.
psql_exec -q -c "UPDATE public.works SET airing = true WHERE id = '$film';"
for race in two_moves same_move move_propose propose_move move_withdraw withdraw_move start_move front_move \
  move_front removed_move archived_move airing_propose move_reorder reorder_move same_reorder; do
  declare "room_$race=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('mv-$race-$run_id', 'mv-$race');")"
  room_id="room_$race"
  row=$(psql_exec -q <<SQL
INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('${!room_id}', '90000000-0000-4000-8000-000000000002', 'Member');
SELECT string_agg(id::text, ' ' ORDER BY role) FROM public.memberships WHERE room_id = '${!room_id}';
SQL
)
  declare "me_$race=${row% *}" "member_$race=${row#* }"
  declare "series_$race=$(psql_exec -q -c "$as_member SELECT entry_id FROM public.propose_title('${!room_id}', '$series');")"
  declare "film_$race=$(psql_exec -q -c "$as_member SELECT entry_id FROM public.propose_title('${!room_id}', '$film');")"
  case $race in
    move_propose|propose_move|airing_propose) ;;
    *) declare "third_$race=$(psql_exec -q -c "$as_member SELECT entry_id FROM public.propose_title('${!room_id}', '$third');")" ;;
  esac
  case $race in
    front_move|move_front|airing_propose) psql_exec -q -c "$as_member $(start $race film)" >/dev/null ;;
  esac
done
psql_exec -q -c "$as_creator $(evening airing_propose mv "$film")" >/dev/null
entry_move_withdraw=$film_move_withdraw
entry_withdraw_move=$film_withdraw_move

pids=()
hold "$as_creator" "$(move two_moves third)" & pids+=($!)
hold "$as_creator" "$(move same_move third)" & pids+=($!)
hold "$as_creator" "$(move move_propose film)" & pids+=($!)
hold "$as_creator" "$(propose propose_move "$third")" & pids+=($!)
hold "$as_creator" "$(move move_withdraw third)" & pids+=($!)
hold "$as_member" "$(withdraw withdraw_move)" & pids+=($!)
hold "$as_creator" "$(start start_move film)" & pids+=($!)
hold "$as_creator" "$(stop front_move film)" & pids+=($!)
hold "$as_creator" "$(move move_front third)" & pids+=($!)
hold "$as_creator" "$(remove "$room_removed_move" "$member_removed_move")" & pids+=($!)
hold "" "$(archive archived_move)" & pids+=($!)
# The film is up to date: starting the series sends it back to the front.
hold "$as_creator" "$(start airing_propose series)" & pids+=($!)
hold "$as_creator" "$(move move_reorder film)" & pids+=($!)
hold "$as_creator" "$(reorder reorder_move)" & pids+=($!)
hold "$as_creator" "$(reorder same_reorder)" & pids+=($!)
held
expect_waited "$as_member $(move two_moves series film)" >/dev/null & pids+=($!)
expect_waited "$as_member $(move same_move third series)" >/dev/null & pids+=($!)
expect_waited "$as_member $(propose move_propose "$third")" >/dev/null & pids+=($!)
expect_waited "$as_member $(move propose_move film)" >/dev/null & pids+=($!)
expect_waited "$as_member $(withdraw move_withdraw)" >/dev/null & pids+=($!)
expect_refused "playlist_changed" "$as_creator $(move withdraw_move third film)" & pids+=($!)
expect_refused "proposal_unavailable" "$as_member $(move start_move film)" & pids+=($!)
expect_waited "$as_member $(move front_move series third)" >/dev/null & pids+=($!)
expect_waited "$as_member $(stop move_front film)" >/dev/null & pids+=($!)
expect_refused "room_unavailable" "$as_member $(move removed_move third)" & pids+=($!)
expect_refused "room_archived" "$as_member $(move archived_move third)" & pids+=($!)
expect_waited "$as_member $(propose airing_propose "$third")" >/dev/null & pids+=($!)
expect_refused "playlist_changed" "$as_member $(reorder move_reorder)" & pids+=($!)
expect_waited "$as_member $(move reorder_move film)" >/dev/null & pids+=($!)
expect_waited "$as_member $(reorder same_reorder)" >/dev/null & pids+=($!)
for pid in "${pids[@]}"; do wait "$pid"; done
hold "" "SELECT 1 FROM public.rooms WHERE id = '$room_two_moves' FOR UPDATE;" 0 &
p1=$!
held
outside=$(psql_exec -c "SET lock_timeout = '200ms'; $as_guest $(move two_moves third)" 2>&1 || true)
outside_order=$(psql_exec -c "SET lock_timeout = '200ms'; $as_guest $(reorder two_moves)" 2>&1 || true)
wait "$p1"
case "$outside$outside_order" in
  *room_unavailable*room_unavailable*) ;;
  *) echo "FAIL: someone outside should be refused at once, got: $outside $outside_order"; exit 1 ;;
esac
# Per room: the title in progress, then the waiting ones in order.
found=$(psql_exec -c "SELECT string_agg(substr(r.name, 4) || ':' || (SELECT string_agg(right(e.work_id::text, 1) || CASE WHEN e.position IS NULL THEN 'now' ELSE '' END, ',' ORDER BY e.position NULLS FIRST) FROM public.playlist_entries e WHERE e.room_id = r.id), ' ' ORDER BY r.name COLLATE \"C\") FROM public.rooms r WHERE r.create_request_key LIKE 'mv-%-$run_id';")
if [ "$found" != "airing_propose:1now,2,3 archived_move:1,2,3 front_move:2,3,1 move_front:2,3,1 move_propose:2,1,3 move_reorder:2,1,3 move_withdraw:3,1 propose_move:2,1,3 removed_move:1,2,3 reorder_move:2,3,1 same_move:1,3,2 same_reorder:3,1,2 start_move:2now,1,3 two_moves:3,2,1 withdraw_move:1,3" ]; then
  echo "FAIL: unexpected orders: $found"
  exit 1
fi
echo "PASS: one order per room, no title lost, and every move saw what came before it."

echo "[15/28] Test: evenings alone, six races side by side..."
series_episode=92000000-0000-4000-8000-000000000001
# alone <key> [cycle]: the first episode of the series.
alone() { local cycle=NULL; if [ -n "${2:-}" ]; then cycle="'$2'"; fi; echo "SELECT viewing_id, cardinality(added_episode_ids), already_recorded FROM public.record_solo_viewing('$series', ARRAY['$series_episode'::uuid], '$1-$run_id', $cycle);"; }
psql_exec -q -c "DELETE FROM public.viewing_episode_coverage WHERE viewing_id IN (SELECT id FROM public.viewings WHERE member_id = '90000000-0000-4000-8000-000000000002');
  DELETE FROM public.viewings WHERE member_id = '90000000-0000-4000-8000-000000000002';"
for race in removed_alone alone_removed cycle_alone alone_cycle; do
  declare "room_$race=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('al-$race-$run_id', 'al-$race');")"
  room_id="room_$race"
  declare "member_$race=$(psql_exec -q -c "INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('${!room_id}', '90000000-0000-4000-8000-000000000002', 'Member') RETURNING id;")"
  declare "cycle_$race=$(psql_exec -q -c "SELECT public.start_next_cycle('${!room_id}', '$series', '90000000-0000-4000-8000-000000000001');")"
done
again() { echo "SELECT public.start_next_cycle('$1', '$series', '90000000-0000-4000-8000-000000000001');"; }

pids=()
hold "$as_creator" "$(alone first)" & pids+=($!)
hold "$as_member" "$(alone same)" & pids+=($!)
hold "$as_creator" "$(remove "$room_removed_alone" "$member_removed_alone")" & pids+=($!)
hold "$as_member" "$(alone kept "$cycle_alone_removed")" & pids+=($!)
hold "$as_creator" "$(again "$room_cycle_alone")" & pids+=($!)
hold "$as_member" "$(alone before "$cycle_alone_cycle")" & pids+=($!)
held
expect_waited "$as_creator $(alone second)" >"$answers" & pids+=($!)
expect_waited "$as_member $(alone same)" >"$start_again" & pids+=($!)
expect_refused "room_unavailable" "$as_member $(alone late "$cycle_removed_alone")" & pids+=($!)
expect_waited "$as_creator $(remove "$room_alone_removed" "$member_alone_removed")" >/dev/null & pids+=($!)
expect_refused "cycle_closed" "$as_member $(alone closed "$cycle_cycle_alone")" & pids+=($!)
expect_waited "$as_creator $(again "$room_alone_cycle")" >/dev/null & pids+=($!)
for pid in "${pids[@]}"; do wait "$pid"; done
hold "" "SELECT 1 FROM public.rooms WHERE id = '$room_alone_cycle' FOR UPDATE;" 0 &
p1=$!
held
outside=$(psql_exec -c "SET lock_timeout = '200ms'; $as_guest $(alone outside "$cycle_alone_cycle")" 2>&1 || true)
wait "$p1"
case "$outside" in
  *room_unavailable*) ;;
  *) echo "FAIL: someone outside should be refused at once, got: $outside"; exit 1 ;;
esac
# The second evening adds nothing to the one viewing; the one sent twice is known.
found="$(cut -d'|' -f2- "$answers") $(cut -d'|' -f2- "$start_again") $(psql_exec -c "SELECT string_agg(right(member_id::text, 1) || ':' || n, ' ' ORDER BY member_id) FROM (SELECT member_id, count(*) AS n FROM public.viewings WHERE kind = 'solo' AND catch_up_target_viewing_id IS NULL AND work_id = '$series' GROUP BY member_id) v;") $(psql_exec -c "SELECT string_agg(split_part(request_key, '-', 1), ',' ORDER BY request_key) FROM public.solo_recordings WHERE member_id = '90000000-0000-4000-8000-000000000002';")"
if [ "$found" != "0|f 1|t 1:1 2:1 before,kept,same" ]; then
  echo "FAIL: unexpected evenings alone: $found"
  exit 1
fi
echo "PASS: one viewing per person and title, and no catch-up for a room or a cycle already left."

echo "[16/28] Test: a person's list and pins on two devices, three races side by side, twice..."
status() { echo "SELECT public.set_library_status('$series', '$1');"; }
unlist="SELECT public.remove_from_library('$series');"
psql_exec -q -c "$as_creator $(status planned)" -c "$as_member $(status planned)" >/dev/null
pids=()
hold "$as_creator" "$unlist" & pids+=($!)
hold "$as_member" "$(status dropped)" & pids+=($!)
hold "$as_guest" "$(status planned)" & pids+=($!)
held
expect_waited "$as_creator $(status watching)" >/dev/null & pids+=($!)
expect_waited "$as_member $unlist" >"$answers" & pids+=($!)
expect_waited "$as_guest $(status completed)" >/dev/null & pids+=($!)
for pid in "${pids[@]}"; do wait "$pid"; done
found="$(cat "$answers") $(psql_exec -c "SELECT string_agg(right(member_id::text, 1) || ':' || status, ' ' ORDER BY member_id) FROM public.library_entries WHERE work_id = '$series';")"
if [ "$found" != "t 1:watching 3:completed" ]; then
  echo "FAIL: unexpected lists: $found"
  exit 1
fi
# A title pinned to watch again (#25): pinned while it is taken off, or twice; taken off twice.
pin="SELECT public.add_rewatch_reminder('$series');"
unpin="SELECT public.remove_rewatch_reminder('$series');"
psql_exec -q -c "$as_creator $pin" -c "$as_guest $pin" >/dev/null
pids=()
hold "$as_creator" "$unpin" & pids+=($!)
hold "$as_member" "$pin" & pids+=($!)
hold "$as_guest" "$unpin" & pids+=($!)
held
expect_waited "$as_creator $pin" >/dev/null & pids+=($!)
expect_waited "$as_member $pin" >/dev/null & pids+=($!)
expect_waited "$as_guest $unpin" >"$answers" & pids+=($!)
for pid in "${pids[@]}"; do wait "$pid"; done
found="$(cat "$answers") $(psql_exec -c "SELECT string_agg(right(member_id::text, 1), ' ' ORDER BY member_id) FROM public.rewatch_reminders WHERE work_id = '$series';")"
if [ "$found" != "f 1 2" ]; then
  echo "FAIL: unexpected pins: $found"
  exit 1
fi
echo "PASS: the last call wins, and none of them fails."

echo "[17/28] Test: an evening looked for while it is being saved, three races side by side..."
for race in kept undone out; do
  declare "room_$race=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('gc-$race-$run_id', 'gc-$race');")"
  room_id="room_$race"
  declare "member_$race=$(psql_exec -q -c "INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('${!room_id}', '90000000-0000-4000-8000-000000000002', 'Member') RETURNING id;")"
done
save() { echo "SELECT session_id FROM public.confirm_watch_session('$1', '$series', NULL, 'gc', ARRAY['$series_episode']::uuid[], ARRAY['$2']::uuid[], 1);"; }
look() { echo "SELECT coalesce(public.get_confirmation('$1', 'gc')::text, 'null');"; }
pids=()
hold "$as_member" "$(save "$room_kept" "$member_kept")" & pids+=($!)
# This one fails at its COMMIT, so the save is undone.
if hold "$as_member" "$(save "$room_undone" "$member_undone")
  CREATE TEMP TABLE twice (n integer UNIQUE DEFERRABLE INITIALLY DEFERRED); INSERT INTO twice VALUES (1), (1);" 2>/dev/null; then echo "FAIL: the save was not undone"; exit 1; fi & pids+=($!)
hold "$as_creator" "$(save "$room_out" "$member_out") $(remove "$room_out" "$member_out")" & pids+=($!)
held
expect_waited "$as_member $(look "$room_kept")" >"$answers" & pids+=($!)
expect_waited "$as_member $(look "$room_undone")" >"$start_again" & pids+=($!)
expect_refused "room_unavailable" "$as_member $(look "$room_out")" & pids+=($!)
outside=$(psql_exec -c "SET lock_timeout = '200ms'; $as_guest $(look "$room_kept")" 2>&1 || true)
for pid in "${pids[@]}"; do wait "$pid"; done
saved=$(psql_exec -c "SELECT id FROM public.watch_sessions WHERE room_id = '$room_kept' AND confirmation_key = 'gc';")
if [ -z "$saved" ] || [ "$(cat "$answers") $(cat "$start_again")" != "$saved null" ]; then
  echo "FAIL: expected $saved then null, got: $(cat "$answers") $(cat "$start_again")"
  exit 1
fi
case "$outside" in
  *room_unavailable*) ;;
  *) echo "FAIL: someone outside should be refused without waiting, got: $outside"; exit 1 ;;
esac
echo "PASS: the answer waits for the save, and says what became of it."

echo "[18/28] Test: a member leaves, fifteen races side by side..."
leave() { local room="room_$1" member="member_$1"; echo "SELECT ended_at FROM public.leave_room('${!room}', '${!member}');"; }
# lv_<race>: what the first call does, then the second.
for race in twice leave_remove remove_leave save_leave leave_save propose_leave leave_propose alone_leave leave_alone leave_link leave_archive archive_leave gone_both gone_twice gone_close; do
  declare "room_$race=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('lv-$race-$run_id', 'lv-$race');")"
  room_id="room_$race"
  declare "member_$race=$(psql_exec -q -c "INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('${!room_id}', '90000000-0000-4000-8000-000000000002', 'Member') RETURNING id;")"
  psql_exec -q -c "$as_creator $(new_link "${!room_id}")" >/dev/null
done
# gone_<race>: the room is archived already, and the person who ran it leaves too (#61).
out() { local room="room_$1"; echo "SELECT ended_at FROM public.$2('${!room}', (SELECT id FROM public.memberships WHERE room_id = '${!room}' AND role = 'creator'));"; }
for race in gone_both gone_twice gone_close; do psql_exec -q -c "$(archive $race)" >/dev/null; done
cycle_alone_leave=$(psql_exec -q -c "$as_creator $(again "$room_alone_leave")")
cycle_leave_alone=$(psql_exec -q -c "$as_creator $(again "$room_leave_alone")")
pids=()
hold "$as_member" "$(leave twice)" & pids+=($!)
hold "$as_member" "$(leave leave_remove)" & pids+=($!)
hold "$as_creator" "$(remove "$room_remove_leave" "$member_remove_leave")" & pids+=($!)
hold "$as_creator" "$(save "$room_save_leave" "$member_save_leave")" & pids+=($!)
hold "$as_member" "$(leave leave_save)" & pids+=($!)
hold "$as_member" "$(propose propose_leave "$series")" & pids+=($!)
hold "$as_member" "$(leave leave_propose)" & pids+=($!)
hold "$as_member" "$(alone leaving "$cycle_alone_leave")" & pids+=($!)
hold "$as_member" "$(leave leave_alone)" & pids+=($!)
hold "$as_member" "$(leave leave_link)" & pids+=($!)
hold "$as_member" "$(leave leave_archive)" & pids+=($!)
hold "" "$(archive archive_leave)" & pids+=($!)
hold "$as_member" "$(leave gone_both)" & pids+=($!)
hold "$as_creator" "$(out gone_twice leave_room)" & pids+=($!)
hold "$as_creator" "$(out gone_close leave_room)" & pids+=($!)
held
expect_waited "$as_member $(leave twice)" >"$answers" & pids+=($!)
expect_waited "$as_creator $(remove "$room_leave_remove" "$member_leave_remove")" >"$start_again" & pids+=($!)
expect_waited "$as_member $(leave remove_leave)" >/dev/null & pids+=($!)
expect_waited "$as_member $(leave save_leave)" >/dev/null & pids+=($!)
expect_refused "invalid_attendee_admission" "$as_creator $(save "$room_leave_save" "$member_leave_save")" & pids+=($!)
expect_waited "$as_member $(leave propose_leave)" >/dev/null & pids+=($!)
expect_refused "room_unavailable" "$as_member $(propose leave_propose "$series")" & pids+=($!)
expect_waited "$as_member $(leave alone_leave)" >/dev/null & pids+=($!)
expect_refused "room_unavailable" "$as_member $(alone left "$cycle_leave_alone")" & pids+=($!)
expect_waited "$as_creator $(new_link "$room_leave_link")" >/dev/null & pids+=($!)
expect_waited "$(archive leave_archive)" >/dev/null & pids+=($!)
expect_waited "$as_member $(leave archive_leave)" >/dev/null & pids+=($!)
expect_waited "$as_creator $(out gone_both leave_room)" >/dev/null & pids+=($!)
gone_answer=$(mktemp)
expect_waited "$as_creator $(out gone_twice leave_room)" >"$gone_answer" & pids+=($!)
expect_refused "room_unavailable" "$as_creator $(out gone_close close_room)" & pids+=($!)
for pid in "${pids[@]}"; do wait "$pid"; done
# Per room: why the membership ended, live links, evenings attended.
found=$(psql_exec -c "SELECT string_agg(r.name || ':' || coalesce(m.end_reason, 'in') || ':' || (SELECT count(*) FROM public.invitations i WHERE i.room_id = r.id AND i.revoked_at IS NULL) || ':' || (SELECT count(*) FROM public.watch_session_attendees a WHERE a.membership_id = m.id), ' ' ORDER BY r.name COLLATE \"C\") FROM public.rooms r JOIN public.memberships m ON m.room_id = r.id AND m.role = 'member' WHERE r.create_request_key LIKE 'lv-%-$run_id';")
if [ "$found" != "lv-alone_leave:left:1:0 lv-archive_leave:left:1:0 lv-gone_both:left:1:0 lv-gone_close:in:1:0 lv-gone_twice:in:1:0 lv-leave_alone:left:1:0 lv-leave_archive:left:1:0 lv-leave_link:left:1:0 lv-leave_propose:left:1:0 lv-leave_remove:removed:0:0 lv-leave_save:left:1:0 lv-propose_leave:left:1:0 lv-remove_leave:removed:0:0 lv-save_leave:left:1:1 lv-twice:left:1:0" ]; then
  echo "FAIL: unexpected memberships, links and evenings: $found"
  exit 1
fi
# In the archives: how many are left, and whether one instant is taken for a closing.
found=$(psql_exec -c "SELECT string_agg((SELECT count(*) FROM public.memberships m WHERE m.room_id = r.id AND m.ended_at IS NULL) || ':' || EXISTS (SELECT 1 FROM public.memberships m WHERE m.room_id = r.id AND m.ended_at = r.archived_at), ' ' ORDER BY r.name COLLATE \"C\") FROM public.rooms r WHERE r.id IN ('$room_gone_both', '$room_gone_close', '$room_gone_twice');")
if [ "$found" != "0:false 1:false 1:false" ] || [ "$(cat "$gone_answer")" != "$(psql_exec -c "SELECT ended_at FROM public.memberships WHERE room_id = '$room_gone_twice' AND ended_at IS NOT NULL;")" ]; then
  echo "FAIL: unexpected archives after the departures: $found, $(cat "$gone_answer")"
  exit 1
fi
rm -f "$gone_answer"
found=$(psql_exec -c "SELECT ended_at FROM public.memberships WHERE id IN ('$member_twice', '$member_leave_remove') ORDER BY id = '$member_leave_remove';")
if [ "$found" != "$(cat "$answers" "$start_again")" ]; then
  echo "FAIL: the second call should return the date of the first, $found, got: $(cat "$answers" "$start_again")"
  exit 1
fi
hold "" "SELECT 1 FROM public.rooms WHERE id = '$room_twice' FOR UPDATE;" 0 &
p1=$!
held
outside=$(psql_exec -c "SET lock_timeout = '200ms'; $as_guest $(leave twice)" 2>&1 || true)
gone=$(psql_exec -q -c "SET lock_timeout = '200ms'; $as_member $(leave twice)" 2>&1 || true)
wait "$p1"
case "$outside" in
  *room_unavailable*) ;;
  *) echo "FAIL: someone outside should be refused without waiting, got: $outside"; exit 1 ;;
esac
if [ "$gone" != "$(cat "$answers")" ]; then
  echo "FAIL: someone gone should get their date without waiting, got: $gone"
  exit 1
fi
echo "PASS: nobody who left is recorded, and the removal wins."

echo "[19/28] Test: the creator hands the room over, fifteen races side by side..."
# hand <race> [successor]: without one, the oldest member.
hand() { local room="room_$1" me="me_$1" to=NULL; if [ -n "${2:-}" ]; then to="'$2'"; fi; echo "SELECT ended_at FROM public.hand_over_room('${!room}', '${!me}', $to);"; }
# ho_<race>: what the first call does, then the second.
for race in twice gone_chosen removed_chosen oldest_left alone hand_leave hand_remove hand_link link_hand hand_approve hand_again save_hand hand_save archive_hand closed_hand; do
  declare "room_$race=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('ho-$race-$run_id', 'ho-$race');")"
  room_id="room_$race"
  declare "me_$race=$(psql_exec -q -c "SELECT id FROM public.memberships WHERE room_id = '${!room_id}';")"
  declare "member_$race=$(psql_exec -q -c "INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('${!room_id}', '90000000-0000-4000-8000-000000000002', 'Member') RETURNING id;")"
  token=$(psql_exec -q -c "$as_creator SELECT token FROM public.create_invitation('${!room_id}');")
  case $race in
    alone) ;;
    hand_approve) request_hand=$(psql_exec -q -c "$as_guest SELECT request_id FROM public.request_to_join('$token');") ;;
    *) declare "guest_$race=$(psql_exec -q -c "INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('${!room_id}', '90000000-0000-4000-8000-000000000003', 'Guest') RETURNING id;")" ;;
  esac
done
pids=()
hold "$as_creator" "$(hand twice "$member_twice")" & pids+=($!)
hold "$as_member" "$(leave gone_chosen)" & pids+=($!)
hold "$as_creator" "$(remove "$room_removed_chosen" "$member_removed_chosen")" & pids+=($!)
hold "$as_member" "$(leave oldest_left)" & pids+=($!)
hold "$as_member" "$(leave alone)" & pids+=($!)
for race in hand_leave hand_remove hand_link hand_approve hand_again hand_save; do
  hold "$as_creator" "$(hand $race)" & pids+=($!)
done
hold "$as_creator" "$(new_link "$room_link_hand")" & pids+=($!)
hold "$as_creator" "$(save "$room_save_hand" "$me_save_hand")" & pids+=($!)
hold "" "$(archive archive_hand)" & pids+=($!)
# The creator's membership ends another way, as closing the room (#64) will.
hold "" "SELECT 1 FROM public.rooms WHERE id = '$room_closed_hand' FOR UPDATE; UPDATE public.memberships SET ended_at = clock_timestamp(), end_reason = 'left' WHERE id = '$me_closed_hand';" & pids+=($!)
held
expect_waited "$as_creator $(hand twice "$guest_twice")" >"$answers" & pids+=($!)
expect_refused "member_unavailable" "$as_creator $(hand gone_chosen "$member_gone_chosen")" & pids+=($!)
expect_refused "member_unavailable" "$as_creator $(hand removed_chosen "$member_removed_chosen")" & pids+=($!)
expect_waited "$as_creator $(hand oldest_left)" >/dev/null & pids+=($!)
expect_refused "no_successor" "$as_creator $(hand alone)" & pids+=($!)
expect_refused "creator_cannot_leave" "$as_member $(leave hand_leave)" & pids+=($!)
expect_refused "room_unavailable" "$as_creator $(remove "$room_hand_remove" "$member_hand_remove")" & pids+=($!)
expect_refused "room_unavailable" "$as_creator $(new_link "$room_hand_link")" & pids+=($!)
expect_refused "room_unavailable" "$as_creator $(answer "$request_hand" true)" & pids+=($!)
expect_refused "room_unavailable" "$as_creator $(again "$room_hand_again")" & pids+=($!)
expect_refused "invalid_attendee_admission" "$as_member $(save "$room_hand_save" "$me_hand_save")" & pids+=($!)
expect_waited "$as_creator $(hand link_hand)" >/dev/null & pids+=($!)
expect_waited "$as_creator $(hand save_hand)" >/dev/null & pids+=($!)
expect_refused "room_archived" "$as_creator $(hand archive_hand)" & pids+=($!)
expect_refused "room_unavailable" "$as_creator $(hand closed_hand)" & pids+=($!)
for pid in "${pids[@]}"; do wait "$pid"; done
# Per room: its creators now, live links, evenings the first one attended.
found=$(psql_exec -c "SELECT string_agg(r.name || ':' || coalesce((SELECT string_agg(right(m.member_id::text, 1), '+') FROM public.memberships m WHERE m.room_id = r.id AND m.role = 'creator' AND m.ended_at IS NULL), '-') || ':' || (SELECT count(*) FROM public.invitations i WHERE i.room_id = r.id AND i.revoked_at IS NULL) || ':' || (SELECT count(*) FROM public.watch_session_attendees a JOIN public.memberships m ON m.id = a.membership_id WHERE a.room_id = r.id AND m.member_id = r.creator_id), ' ' ORDER BY r.name COLLATE \"C\") FROM public.rooms r WHERE r.create_request_key LIKE 'ho-%-$run_id';")
if [ "$found" != "ho-alone:1:1:0 ho-archive_hand:1:1:0 ho-closed_hand:-:1:0 ho-gone_chosen:1:1:0 ho-hand_again:2:0:0 ho-hand_approve:2:0:0 ho-hand_leave:2:0:0 ho-hand_link:2:0:0 ho-hand_remove:2:0:0 ho-hand_save:2:0:0 ho-link_hand:2:0:0 ho-oldest_left:3:0:0 ho-removed_chosen:1:0:0 ho-save_hand:2:0:1 ho-twice:2:0:0" ]; then
  echo "FAIL: unexpected creators, links and evenings: $found"
  exit 1
fi
found=$(psql_exec -c "SELECT ended_at FROM public.memberships WHERE id = '$me_twice';")
if [ "$found" != "$(cat "$answers")" ]; then
  echo "FAIL: the second call should return the date of the first, $found, got: $(cat "$answers")"
  exit 1
fi
hold "" "SELECT 1 FROM public.rooms WHERE id = '$room_twice' FOR UPDATE;" 0 &
p1=$!
held
outside=$(psql_exec -c "SET lock_timeout = '200ms'; $as_guest $(hand twice)" 2>&1 || true)
gone=$(psql_exec -q -c "SET lock_timeout = '200ms'; $as_creator $(hand twice)" 2>&1 || true)
wait "$p1"
case "$outside" in
  *room_unavailable*) ;;
  *) echo "FAIL: a member should be refused without waiting, got: $outside"; exit 1 ;;
esac
if [ "$gone" != "$found" ]; then
  echo "FAIL: someone gone should get their date without waiting, got: $gone"
  exit 1
fi
echo "PASS: one creator per room, and no link outlives a handover."

echo "[20/28] Test: someone alone closes their room, twelve races side by side..."
close() { local room="room_$1" me="me_$1"; echo "SELECT ended_at FROM public.close_room('${!room}', '${!me}');"; }
ask() { local token="token_$1"; echo "SELECT state FROM public.request_to_join('${!token}');"; }
# cl_<race>: what the first call does, then the second. The guest waits in every room but
# those where they ask during the race; the member is there when somebody has to be.
for race in twice approve_close close_approve ask_close close_ask hand_close close_hand leave_close close_link link_close save_close close_save; do
  declare "room_$race=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('cl-$race-$run_id', 'cl-$race');")"
  room_id="room_$race"
  declare "me_$race=$(psql_exec -q -c "SELECT id FROM public.memberships WHERE room_id = '${!room_id}';")"
  declare "token_$race=$(psql_exec -q -c "$as_creator SELECT token FROM public.create_invitation('${!room_id}');")"
  case $race in
    ask_close|close_ask) ;;
    *) declare "request_$race=$(psql_exec -q -c "$as_guest SELECT request_id FROM public.request_to_join('$(token="token_$race"; echo "${!token}")');")" ;;
  esac
  case $race in
    hand_close|leave_close) declare "member_$race=$(psql_exec -q -c "INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('${!room_id}', '90000000-0000-4000-8000-000000000002', 'Member') RETURNING id;")" ;;
  esac
done
pids=()
for race in twice close_approve close_ask close_hand close_link close_save; do
  hold "$as_creator" "$(close $race)" & pids+=($!)
done
hold "$as_creator" "$(answer "$request_approve_close" true)" & pids+=($!)
hold "$as_guest" "$(ask ask_close)" & pids+=($!)
hold "$as_creator" "$(hand hand_close)" & pids+=($!)
hold "$as_member" "$(leave leave_close)" & pids+=($!)
hold "$as_creator" "$(new_link "$room_link_close")" & pids+=($!)
hold "$as_creator" "$(save "$room_save_close" "$me_save_close")" & pids+=($!)
held
expect_waited "$as_creator $(close twice)" >"$answers" & pids+=($!)
expect_refused "room_unavailable" "$as_creator $(answer "$request_close_approve" true)" & pids+=($!)
expect_refused "invitation_unavailable" "$as_guest $(ask close_ask)" & pids+=($!)
expect_refused "room_unavailable" "$as_creator $(hand close_hand)" & pids+=($!)
expect_refused "room_unavailable" "$as_creator $(new_link "$room_close_link")" & pids+=($!)
expect_refused "room_unavailable" "$as_creator $(save "$room_close_save" "$me_close_save")" & pids+=($!)
expect_refused "members_remain" "$as_creator $(close approve_close)" & pids+=($!)
expect_refused "room_unavailable" "$as_creator $(close hand_close)" & pids+=($!)
for race in ask_close leave_close link_close save_close; do
  expect_waited "$as_creator $(close $race)" >/dev/null & pids+=($!)
done
for pid in "${pids[@]}"; do wait "$pid"; done
# Per room: closed or not, people, creators, requests waiting, evenings.
found=$(psql_exec -c "SELECT string_agg(r.name || ':' || CASE WHEN r.archived_at IS NULL THEN 'open' ELSE 'closed' END || ':' || (SELECT count(*) || ':' || count(*) FILTER (WHERE m.role = 'creator') FROM public.memberships m WHERE m.room_id = r.id AND m.ended_at IS NULL) || ':' || (SELECT count(*) FROM public.join_requests q WHERE q.room_id = r.id AND q.closed_at IS NULL) || ':' || (SELECT count(*) FROM public.watch_sessions s WHERE s.room_id = r.id), ' ' ORDER BY r.name COLLATE \"C\") FROM public.rooms r WHERE r.create_request_key LIKE 'cl-%-$run_id';")
if [ "$found" != "cl-approve_close:open:2:1:0:0 cl-ask_close:closed:0:0:0:0 cl-close_approve:closed:0:0:0:0 cl-close_ask:closed:0:0:0:0 cl-close_hand:closed:0:0:0:0 cl-close_link:closed:0:0:0:0 cl-close_save:closed:0:0:0:0 cl-hand_close:open:1:1:0:0 cl-leave_close:closed:0:0:0:0 cl-link_close:closed:0:0:0:0 cl-save_close:closed:0:0:0:1 cl-twice:closed:0:0:0:0" ]; then
  echo "FAIL: unexpected rooms: $found"
  exit 1
fi
found=$(psql_exec -c "SELECT ended_at FROM public.memberships WHERE id = '$me_twice';")
if [ "$found" != "$(cat "$answers")" ]; then
  echo "FAIL: the second call should return the date of the first, $found, got: $(cat "$answers")"
  exit 1
fi
hold "" "SELECT 1 FROM public.rooms WHERE id = '$room_twice' FOR UPDATE;" 0 &
p1=$!
held
outside=$(psql_exec -c "SET lock_timeout = '200ms'; $as_guest $(close twice)" 2>&1 || true)
gone=$(psql_exec -q -c "SET lock_timeout = '200ms'; $as_creator $(close twice)" 2>&1 || true)
wait "$p1"
case "$outside" in
  *room_unavailable*) ;;
  *) echo "FAIL: someone outside should be refused without waiting, got: $outside"; exit 1 ;;
esac
if [ "$gone" != "$found" ]; then
  echo "FAIL: someone gone should get their date without waiting, got: $gone"
  exit 1
fi
echo "PASS: a room is open with one creator, or closed with nobody in it."

echo "[21/28] Test: who is told, then read and erased, eleven races..."
# no_<race>: what the first call does, then the second.
for race in remove_twice hand_twice remove_hand hand_remove leave_remove remove_leave; do
  declare "room_$race=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('no-$race-$run_id', 'no-$race');")"
  room_id="room_$race"
  declare "me_$race=$(psql_exec -q -c "SELECT id FROM public.memberships WHERE room_id = '${!room_id}';")"
  declare "member_$race=$(psql_exec -q -c "INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('${!room_id}', '90000000-0000-4000-8000-000000000002', 'Member') RETURNING id;")"
done
pids=()
hold "$as_creator" "$(remove "$room_remove_twice" "$member_remove_twice")" & pids+=($!)
hold "$as_creator" "$(hand hand_twice)" & pids+=($!)
hold "$as_creator" "$(remove "$room_remove_hand" "$member_remove_hand")" & pids+=($!)
hold "$as_creator" "$(hand hand_remove "$member_hand_remove")" & pids+=($!)
hold "$as_member" "$(leave leave_remove)" & pids+=($!)
hold "$as_creator" "$(remove "$room_remove_leave" "$member_remove_leave")" & pids+=($!)
held
expect_waited "$as_creator $(remove "$room_remove_twice" "$member_remove_twice")" >/dev/null & pids+=($!)
expect_waited "$as_creator $(hand hand_twice)" >/dev/null & pids+=($!)
expect_refused "member_unavailable" "$as_creator $(hand remove_hand "$member_remove_hand")" & pids+=($!)
expect_refused "room_unavailable" "$as_creator $(remove "$room_hand_remove" "$member_hand_remove")" & pids+=($!)
expect_waited "$as_creator $(remove "$room_leave_remove" "$member_leave_remove")" >/dev/null & pids+=($!)
expect_waited "$as_member $(leave remove_leave)" >/dev/null & pids+=($!)
for pid in "${pids[@]}"; do wait "$pid"; done
found=$(psql_exec -c "SELECT string_agg(r.name || ':' || coalesce((SELECT string_agg(right(m.member_id::text, 1) || n.kind, '+') FROM public.notifications n JOIN public.memberships m ON m.id = n.membership_id WHERE m.room_id = r.id), '-'), ' ' ORDER BY r.name COLLATE \"C\") FROM public.rooms r WHERE r.create_request_key LIKE 'no-%-$run_id';")
if [ "$found" != "no-hand_remove:2became_creator no-hand_twice:2became_creator no-leave_remove:- no-remove_hand:2removed_from_room no-remove_leave:2removed_from_room no-remove_twice:2removed_from_room" ]; then
  echo "FAIL: unexpected notifications: $found"
  exit 1
fi
# The same two read on two devices at once: the first date stays.
told=$(psql_exec -c "SELECT array_agg(n.id ORDER BY n.id) FROM public.notifications n WHERE n.membership_id IN ('$member_remove_twice', '$member_remove_hand');")
hold "$as_member" "SELECT public.mark_notifications_read('$told');" & p1=$!
held
expect_waited "$as_member SELECT public.mark_notifications_read('$told'); SELECT clock_timestamp();" >"$answers"
wait "$p1"
if [ "$(psql_exec -c "SELECT count(*) FROM public.notifications WHERE id = ANY ('$told') AND read_at < '$(tail -1 "$answers")'::timestamptz - interval '1 second';")" != 2 ]; then
  echo "FAIL: the second reading replaced the date of the first"
  exit 1
fi
# Old ones hold up nobody and are never listed: a list open while the person is removed, the
# reverse, two lists at once, and a row held by a call that does not erase it.
for race in list_remove remove_list; do
  declare "room_$race=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('no-$race-$run_id', 'no-$race');")"
  room_id="room_$race"
  declare "member_$race=$(psql_exec -q -c "INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('${!room_id}', '90000000-0000-4000-8000-000000000002', 'Member') RETURNING id;")"
done
list="SELECT count(*) FILTER (WHERE room_name = 'old') FROM public.list_notifications();"
old="INSERT INTO public.notifications (membership_id, kind, room_name, created_at) VALUES ('$member_remove_twice', 'removed_from_room', 'old', clock_timestamp() - interval '91 days');"
psql_exec -q -c "$old"
hold "$as_member" "$list" 0 & p1=$!
held
psql_exec -q -c "SET lock_timeout = '200ms'; $as_creator $(remove "$room_list_remove" "$member_list_remove")" >/dev/null || { echo "FAIL: a removal waited for a list"; exit 1; }
wait "$p1"
psql_exec -q -c "$old"
hold "$as_creator" "$(remove "$room_remove_list" "$member_remove_list")" 0 & p1=$!
held
psql_exec -q -c "SET lock_timeout = '200ms'; $as_member $list" >/dev/null || { echo "FAIL: a list waited for a removal"; exit 1; }
wait "$p1"
psql_exec -q -c "$old"
hold "$as_member" "$list" 0 & p1=$!
held
twice=$(psql_exec -q -c "SET lock_timeout = '200ms'; $as_member $list") || { echo "FAIL: a list waited for another"; exit 1; }
wait "$p1"
psql_exec -q -c "$old"
hold "" "SELECT 1 FROM public.notifications WHERE room_name = 'old' FOR UPDATE;" 0 & p1=$!
held
kept=$(psql_exec -q -c "SET lock_timeout = '200ms'; $as_member $list") || { echo "FAIL: a list waited for a row"; exit 1; }
wait "$p1"
if [ "$twice $kept" != "0 0" ]; then
  echo "FAIL: an old notification was listed: $twice $kept"
  exit 1
fi
psql_exec -q -c "$as_member $list" >/dev/null
if [ "$(psql_exec -c "SELECT count(*) FROM public.notifications WHERE room_name = 'old';")" != 0 ]; then
  echo "FAIL: an old notification is still there"
  exit 1
fi
echo "PASS: one notification for each event that took place, the first reading counts, and erasing holds up nobody."

echo "[22/28] Test: a session corrected, twenty races side by side..."
# Episode 1 seen by both, corrected to episode 2.   fix <race> <key>
fix() {
  local session="session_$1" me="me_$1" member="member_$1"
  echo "SELECT revision, already_recorded FROM public.correct_watch_session('${!session}', ARRAY['92000000-0000-4000-8000-000000000002']::uuid[], ARRAY['${!me}', '${!member}']::uuid[], 1, '$2');"
}
more() { local room="room_$1" me="me_$1"; echo "SELECT session_id FROM public.confirm_watch_session('${!room}', '$series', NULL, 'more', ARRAY['92000000-0000-4000-8000-000000000002']::uuid[], ARRAY['${!me}']::uuid[], 2);"; }
for race in twice rival fix_save save_fix fix_leave leave_fix fix_remove remove_fix fix_hand hand_fix fix_archive archive_fix fix_cycle cycle_fix fix_alone alone_fix fix_start start_fix shown blocked gone; do
  declare "room_$race=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('fx-$race-$run_id', 'fx-$race');")"
  room_id="room_$race" me_id="me_$race" member_id="member_$race"
  declare "me_$race=$(psql_exec -q -c "SELECT id FROM public.memberships WHERE room_id = '${!room_id}';")"
  declare "member_$race=$(psql_exec -q -c "INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('${!room_id}', '90000000-0000-4000-8000-000000000002', 'Member') RETURNING id;")"
  declare "session_$race=$(psql_exec -q -c "$as_creator SELECT session_id FROM public.confirm_watch_session('${!room_id}', '$series', NULL, 'one', ARRAY['$series_episode']::uuid[], ARRAY['${!me_id}', '${!member_id}']::uuid[], 1);")"
done
alone() { local room="room_$1"; echo "SELECT viewing_id FROM public.record_solo_viewing('$series', ARRAY['$series_episode']::uuid[], 'fx-$1-$run_id', (SELECT id FROM public.collective_cycles WHERE room_id = '${!room}'));"; }
start() { local room="room_$1" entry="entry_$1"; echo "SELECT entry_id FROM public.start_title('${!room}', '${!entry}');"; }
show() { local call; call=$(fix "$1" -); call=${call/SELECT revision, already_recorded/SELECT count(*)}; call=${call/correct_watch_session/preview_session_correction}; echo "${call/, \'-\');/);}"; }
for race in fix_start start_fix; do
  room_id="room_$race"
  declare "entry_$race=$(psql_exec -q -c "$as_creator SELECT entry_id FROM public.propose_title('${!room_id}', '$series');")"
done
psql_exec -q -c "$as_member $(fix gone one)" >/dev/null
pids=()
for race in twice rival fix_save fix_leave fix_hand fix_archive fix_cycle fix_alone fix_start; do
  hold "$as_creator" "$(fix $race one)" & pids+=($!)
done
hold "$as_member" "$(fix fix_remove one)" & pids+=($!)
hold "$as_creator" "$(more save_fix)" & pids+=($!)
hold "$as_member" "$(leave leave_fix)" & pids+=($!)
hold "$as_creator" "$(remove "$room_remove_fix" "$member_remove_fix")" & pids+=($!)
hold "$as_creator" "$(hand hand_fix)" & pids+=($!)
hold "" "$(archive archive_fix)" & pids+=($!)
hold "$as_creator" "$(again "$room_cycle_fix")" & pids+=($!)
hold "$as_member" "$(alone alone_fix)" & pids+=($!)
hold "$as_creator" "$(start start_fix)" & pids+=($!)
hold "$as_creator" "$(more shown)" & pids+=($!)
hold "$as_creator" "$(remove "$room_gone" "$member_gone")" & pids+=($!)
held
expect_waited "$as_creator $(fix twice one)" >"$answers" & pids+=($!)
expect_refused "session_changed" "$as_member $(fix rival two)" & pids+=($!)
expect_refused "room_progress_changed" "$as_creator $(more fix_save)" & pids+=($!)
expect_waited "$as_member $(leave fix_leave)" >/dev/null & pids+=($!)
expect_waited "$as_creator $(remove "$room_fix_remove" "$member_fix_remove")" >/dev/null & pids+=($!)
expect_waited "$as_creator $(hand fix_hand)" >/dev/null & pids+=($!)
expect_waited "$(archive fix_archive)" >/dev/null & pids+=($!)
expect_waited "$as_creator $(again "$room_fix_cycle")" >/dev/null & pids+=($!)
expect_waited "$as_creator $(fix save_fix one)" >/dev/null & pids+=($!)
expect_waited "$as_member $(alone fix_alone)" >/dev/null & pids+=($!)
expect_waited "$as_creator $(fix alone_fix one)" >/dev/null & pids+=($!)
# Episode 2 is the last one: the correction has just finished the title.
expect_refused "title_already_finished" "$as_creator $(start fix_start)" & pids+=($!)
expect_waited "$as_creator $(fix start_fix one)" >/dev/null & pids+=($!)
expect_waited "$as_member $(show shown)" >/dev/null & pids+=($!)
expect_refused "invalid_attendee_admission" "$as_creator $(fix leave_fix one)" & pids+=($!)
expect_refused "room_unavailable" "$as_member $(fix remove_fix one)" & pids+=($!)
# Their own correction sent again, during their removal: no answer any more.
expect_refused "room_unavailable" "$as_member $(fix gone one)" & pids+=($!)
expect_refused "room_unavailable" "$as_creator $(fix hand_fix one)" & pids+=($!)
expect_refused "room_archived" "$as_creator $(fix archive_fix one)" & pids+=($!)
expect_refused "cycle_closed" "$as_creator $(fix cycle_fix one)" & pids+=($!)
for pid in "${pids[@]}"; do wait "$pid"; done
if [ "$(cat "$answers")" != "2|t" ]; then
  echo "FAIL: the second call should get the first correction, got: $(cat "$answers")"
  exit 1
fi
# Per room: revision, corrections, evenings, episode of the corrected one, what the member has seen.
found=$(psql_exec -c "SELECT string_agg(substr(r.name, 4) || ':' || s.revision || ':' || (SELECT count(*) FROM public.watch_session_corrections c WHERE c.room_id = r.id) || ':' || (SELECT count(*) FROM public.watch_sessions o WHERE o.room_id = r.id) || ':' || (SELECT string_agg(e.ordinal::text, '+') FROM public.watch_session_episodes se JOIN public.episodes e ON e.id = se.episode_id WHERE se.session_id = s.id) || ':' || (SELECT string_agg(e.ordinal::text, '+') FROM public.viewings v JOIN public.viewing_episode_coverage c ON c.viewing_id = v.id JOIN public.episodes e ON e.id = c.episode_id WHERE v.room_id = r.id AND v.member_id = '90000000-0000-4000-8000-000000000002'), ' ' ORDER BY r.name COLLATE \"C\") FROM public.rooms r JOIN public.watch_sessions s ON s.room_id = r.id AND s.confirmation_key = 'one' WHERE r.create_request_key LIKE 'fx-%-$run_id';")
if [ "$found" != "alone_fix:2:1:1:2:2 archive_fix:1:0:1:1:1 blocked:1:0:1:1:1 cycle_fix:1:0:1:1:1 fix_alone:2:1:1:2:2 fix_archive:2:1:1:2:2 fix_cycle:2:1:1:2:2 fix_hand:2:1:1:2:2 fix_leave:2:1:1:2:2 fix_remove:2:1:1:2:2 fix_save:2:1:1:2:2 fix_start:2:1:1:2:2 gone:2:1:1:2:2 hand_fix:1:0:1:1:1 leave_fix:1:0:1:1:1 remove_fix:1:0:1:1:1 rival:2:1:1:2:2 save_fix:2:1:2:2:2 shown:1:0:2:1:1 start_fix:2:1:1:2:2 twice:2:1:1:2:2" ]; then
  echo "FAIL: unexpected sessions: $found"
  exit 1
fi
hold "" "SELECT pg_advisory_xact_lock(public.cycle_lock_key('$room_twice', '$series')); SELECT 1 FROM public.rooms WHERE id = '$room_twice' FOR UPDATE;" 0 &
p1=$!
held
outside=$(psql_exec -c "SET lock_timeout = '200ms'; $as_guest $(fix twice guest)" 2>&1 || true)
wait "$p1"
case "$outside" in
  *room_unavailable*) ;;
  *) echo "FAIL: someone outside should be refused without waiting, got: $outside"; exit 1 ;;
esac
echo "PASS: one correction at most, and what each person has seen follows it."

echo "[23/28] Test: a session deleted, twenty races side by side..."
# Episode 1 seen by both, then deleted.   drop_it <race>
drop_it() { local session="session_$1"; echo "SELECT resume_ordinal, already_deleted FROM public.delete_watch_session('${!session}', 1);"; }
same() { local room="room_$1" me="me_$1" member="member_$1"; echo "SELECT session_id FROM public.confirm_watch_session('${!room}', '$series', NULL, 'one', ARRAY['$series_episode']::uuid[], ARRAY['${!me}', '${!member}']::uuid[], 1);"; }
for race in twice del_fix fix_del del_save save_del del_same del_leave leave_del del_remove remove_del del_hand hand_del del_archive archive_del del_cycle cycle_del del_alone alone_del shown barred; do
  declare "room_$race=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('dl-$race-$run_id', 'dl-$race');")"
  room_id="room_$race" me_id="me_$race" member_id="member_$race"
  declare "me_$race=$(psql_exec -q -c "SELECT id FROM public.memberships WHERE room_id = '${!room_id}';")"
  declare "member_$race=$(psql_exec -q -c "INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('${!room_id}', '90000000-0000-4000-8000-000000000002', 'Member') RETURNING id;")"
  declare "session_$race=$(psql_exec -q -c "$as_creator $(same $race)")"
done
alone() { local room="room_$1"; echo "SELECT viewing_id FROM public.record_solo_viewing('$series', ARRAY['$series_episode']::uuid[], 'dl-$1-$run_id', (SELECT id FROM public.collective_cycles WHERE room_id = '${!room}'));"; }
pids=()
for race in twice del_fix del_save del_same del_leave del_hand del_archive del_cycle del_alone; do
  hold "$as_creator" "$(drop_it $race)" & pids+=($!)
done
hold "$as_member" "$(drop_it del_remove)" & pids+=($!)
hold "$as_creator" "$(fix fix_del one)" & pids+=($!)
hold "$as_creator" "$(more save_del)" & pids+=($!)
hold "$as_member" "$(leave leave_del)" & pids+=($!)
hold "$as_creator" "$(remove "$room_remove_del" "$member_remove_del")" & pids+=($!)
hold "$as_creator" "$(hand hand_del)" & pids+=($!)
hold "" "$(archive archive_del)" & pids+=($!)
hold "$as_creator" "$(again "$room_cycle_del")" & pids+=($!)
hold "$as_member" "$(alone alone_del)" & pids+=($!)
hold "$as_creator" "$(more shown)" & pids+=($!)
held
expect_waited "$as_member $(drop_it twice)" >"$answers" & pids+=($!)
expect_refused "session_deleted" "$as_member $(fix del_fix one)" & pids+=($!)
expect_refused "session_changed" "$as_member $(drop_it fix_del)" & pids+=($!)
# The screen showed episode 2 next: the room is back at 1.
expect_refused "room_progress_changed" "$as_creator $(more del_save)" & pids+=($!)
expect_waited "$as_creator $(drop_it save_del)" >/dev/null & pids+=($!)
expect_refused "session_deleted" "$as_creator $(same del_same)" & pids+=($!)
expect_waited "$as_member $(leave del_leave)" >/dev/null & pids+=($!)
expect_waited "$as_creator $(drop_it leave_del)" >/dev/null & pids+=($!)
expect_waited "$as_creator $(remove "$room_del_remove" "$member_del_remove")" >/dev/null & pids+=($!)
expect_refused "room_unavailable" "$as_member $(drop_it remove_del)" & pids+=($!)
expect_waited "$as_creator $(hand del_hand)" >/dev/null & pids+=($!)
expect_refused "room_unavailable" "$as_creator $(drop_it hand_del)" & pids+=($!)
expect_waited "$(archive del_archive)" >/dev/null & pids+=($!)
expect_refused "room_archived" "$as_creator $(drop_it archive_del)" & pids+=($!)
expect_waited "$as_creator $(again "$room_del_cycle")" >/dev/null & pids+=($!)
expect_refused "cycle_closed" "$as_creator $(drop_it cycle_del)" & pids+=($!)
expect_waited "$as_member $(alone del_alone)" >/dev/null & pids+=($!)
expect_waited "$as_creator $(drop_it alone_del)" >/dev/null & pids+=($!)
# Episode 2 was confirmed meanwhile: the room is at the end, before and after.
shown=$(mktemp)
expect_waited "$as_member SELECT DISTINCT coalesce(resume_before, 0), coalesce(resume_after, 0), was_only_session FROM public.preview_session_deletion('$session_shown', 1);" >"$shown" & pids+=($!)
for pid in "${pids[@]}"; do wait "$pid"; done
if [ "$(cat "$answers") $(cat "$shown")" != "1|t 0|0|f" ]; then
  echo "FAIL: the second call should learn it was deleted, and the announcement see the last evening, got: $(cat "$answers" "$shown")"
  exit 1
fi
rm -f "$shown"
# Per room: revision, deleted or kept, evenings left, what the member has seen with the room, alone.
found=$(psql_exec -c "SELECT string_agg(substr(r.name, 4) || ':' || s.revision || ':' || CASE WHEN s.deleted_at IS NULL THEN 'kept' ELSE 'deleted' END || ':' || (SELECT count(*) FROM public.watch_sessions o WHERE o.room_id = r.id AND o.deleted_at IS NULL) || ':' || (SELECT count(*) FROM public.viewings v JOIN public.viewing_episode_coverage c ON c.viewing_id = v.id WHERE v.room_id = r.id AND v.member_id = '90000000-0000-4000-8000-000000000002') || ':' || (SELECT count(*) FROM public.viewings v JOIN public.viewings a ON a.catch_up_target_viewing_id = v.id JOIN public.viewing_episode_coverage c ON c.viewing_id = a.id WHERE v.room_id = r.id), ' ' ORDER BY r.name COLLATE \"C\") FROM public.rooms r JOIN public.watch_sessions s ON s.room_id = r.id AND s.confirmation_key = 'one' WHERE r.create_request_key LIKE 'dl-%-$run_id';")
if [ "$found" != "alone_del:2:deleted:0:0:1 archive_del:1:kept:1:1:0 barred:1:kept:1:1:0 cycle_del:1:kept:1:1:0 del_alone:2:deleted:0:0:1 del_archive:2:deleted:0:0:0 del_cycle:2:deleted:0:0:0 del_fix:2:deleted:0:0:0 del_hand:2:deleted:0:0:0 del_leave:2:deleted:0:0:0 del_remove:2:deleted:0:0:0 del_same:2:deleted:0:0:0 del_save:2:deleted:0:0:0 fix_del:2:kept:1:1:0 hand_del:1:kept:1:1:0 leave_del:2:deleted:0:1:0 remove_del:1:kept:1:1:0 save_del:2:deleted:1:0:0 shown:1:kept:2:1:0 twice:2:deleted:0:0:0" ]; then
  echo "FAIL: unexpected sessions: $found"
  exit 1
fi
hold "" "SELECT pg_advisory_xact_lock(public.cycle_lock_key('$room_shown', '$series')); SELECT 1 FROM public.rooms WHERE id = '$room_shown' FOR UPDATE;" 0 &
p1=$!
held
outside=$(psql_exec -c "SET lock_timeout = '200ms'; $as_guest $(drop_it shown)" 2>&1 || true)
wait "$p1"
case "$outside" in
  *room_unavailable*) ;;
  *) echo "FAIL: someone outside should be refused without waiting, got: $outside"; exit 1 ;;
esac
echo "PASS: a session is deleted once, for good, and what each person has seen follows it."

echo "[24/28] Test: an archive asked for, twenty-three races side by side..."
request() { local room="room_$1" me="me_$1"; echo "SELECT request_id FROM public.request_archive('${!room}', '${!me}', '$2');"; }
reply() { local asked="asked_$1"; echo "SELECT state FROM public.answer_archive_request('${!asked}', $2);"; }
undo() { local asked="asked_$1"; echo "SELECT state FROM public.cancel_archive_request('${!asked}');"; }
stay_alone() { local room="room_$1" me="me_$1"; echo "SELECT archived_at FROM public.archive_room('${!room}', '${!me}');"; }
# ar_<race>: what the first call does, then the second. The guest is in the room, waits to be
# let in, or is not there.
for race in yes_twice yes_no no_yes yes_yes yes_cancel cancel_yes yes_save save_yes yes_leave leave_yes yes_remove remove_yes yes_hand hand_yes yes_join join_yes ask_twice ask_ask alone_twice alone_join join_alone alone_close close_alone; do
  declare "room_$race=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('ar-$race-$run_id', 'ar-$race');")"
  room_id="room_$race"
  declare "me_$race=$(psql_exec -q -c "SELECT id FROM public.memberships WHERE room_id = '${!room_id}';")"
  case $race in
    *alone*) ;;
    *) declare "member_$race=$(psql_exec -q -c "INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('${!room_id}', '90000000-0000-4000-8000-000000000002', 'Member') RETURNING id;")" ;;
  esac
  case $race in
    *join*) declare "request_$race=$(psql_exec -q -c "$as_guest SELECT request_id FROM public.request_to_join('$(psql_exec -q -c "$as_creator SELECT token FROM public.create_invitation('${!room_id}');")');")" ;;
    *alone*|leave_yes) ;;
    *) declare "guest_$race=$(psql_exec -q -c "INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('${!room_id}', '90000000-0000-4000-8000-000000000003', 'Guest') RETURNING id;")" ;;
  esac
  case $race in
    *alone*|ask_*) ;;
    *) declare "asked_$race=$(psql_exec -q -c "$as_creator $(request $race one)")" ;;
  esac
done
first=$(mktemp)
pids=()
for race in yes_twice yes_no yes_yes yes_cancel yes_save yes_leave yes_remove yes_hand yes_join; do
  hold "$as_member" "$(reply $race true)" & pids+=($!)
done
hold "$as_member" "$(reply no_yes false)" & pids+=($!)
hold "$as_creator" "$(undo cancel_yes)" & pids+=($!)
hold "$as_creator" "$(save "$room_save_yes" "$me_save_yes")" & pids+=($!)
hold "$as_member" "$(leave leave_yes)" & pids+=($!)
hold "$as_creator" "$(remove "$room_remove_yes" "$member_remove_yes")" & pids+=($!)
hold "$as_creator" "$(hand hand_yes "$guest_hand_yes")" & pids+=($!)
hold "$as_creator" "$(answer "$request_join_yes" true)" & pids+=($!)
hold "$as_creator" "$(request ask_twice one)" & pids+=($!)
hold "$as_creator" "$(request ask_ask one)" & pids+=($!)
for race in alone_twice alone_join alone_close; do
  hold "$as_creator" "$(stay_alone $race)" & pids+=($!)
done
hold "$as_creator" "$(answer "$request_join_alone" true)" & pids+=($!)
hold "$as_creator" "$(close close_alone)" & pids+=($!)
held
expect_waited "$as_member $(reply yes_twice true)" >"$answers" & pids+=($!)
expect_refused "archive_request_closed" "$as_guest $(reply yes_no false)" & pids+=($!)
expect_refused "archive_request_closed" "$as_guest $(reply no_yes true)" & pids+=($!)
expect_refused "archive_request_closed" "$as_guest $(reply yes_yes true)" & pids+=($!)
expect_refused "archive_request_closed" "$as_creator $(undo yes_cancel)" & pids+=($!)
expect_refused "archive_request_closed" "$as_member $(reply cancel_yes true)" & pids+=($!)
expect_refused "room_archived" "$as_creator $(save "$room_yes_save" "$me_yes_save")" & pids+=($!)
expect_waited "$as_member $(reply save_yes true)" >/dev/null & pids+=($!)
expect_waited "$as_guest SELECT * FROM public.leave_room('$room_yes_leave', '$guest_yes_leave');" >/dev/null & pids+=($!)
expect_refused "room_unavailable" "$as_member $(reply leave_yes true)" & pids+=($!)
expect_refused "room_archived" "$as_creator $(remove "$room_yes_remove" "$guest_yes_remove")" & pids+=($!)
expect_refused "room_unavailable" "$as_member $(reply remove_yes true)" & pids+=($!)
expect_refused "room_archived" "$as_creator $(hand yes_hand)" & pids+=($!)
expect_refused "archive_request_closed" "$as_member $(reply hand_yes true)" & pids+=($!)
expect_refused "room_archived" "$as_creator $(answer "$request_yes_join" true)" & pids+=($!)
expect_waited "$as_member $(reply join_yes true)" >/dev/null & pids+=($!)
expect_waited "$as_creator $(request ask_twice one)" >"$first" & pids+=($!)
expect_refused "archive_request_open" "$as_creator $(request ask_ask two)" & pids+=($!)
expect_waited "$as_creator $(stay_alone alone_twice)" >/dev/null & pids+=($!)
expect_refused "room_archived" "$as_creator $(answer "$request_alone_join" true)" & pids+=($!)
expect_refused "members_remain" "$as_creator $(stay_alone join_alone)" & pids+=($!)
expect_refused "room_archived" "$as_creator $(close alone_close)" & pids+=($!)
expect_refused "room_unavailable" "$as_creator $(stay_alone close_alone)" & pids+=($!)
for pid in "${pids[@]}"; do wait "$pid"; done
if [ "$(cat "$answers")" != agreed ] || [ "$(cat "$first")" != "$(psql_exec -c "SELECT id FROM public.archive_requests WHERE room_id = '$room_ask_twice';")" ]; then
  echo "FAIL: a call sent twice should get the answer of the first, got: $(cat "$answers" "$first")"
  exit 1
fi
rm -f "$first"
# Per room: open or archived, people, the requests, who was told what.
found=$(psql_exec -c "SELECT string_agg(substr(r.name, 4) || ':' || CASE WHEN r.archived_at IS NULL THEN 'open' ELSE 'archived' END || ':' || (SELECT count(*) FROM public.memberships m WHERE m.room_id = r.id AND m.ended_at IS NULL) || ':' || coalesce((SELECT string_agg(coalesce(q.outcome, 'waiting'), '+') FROM public.archive_requests q WHERE q.room_id = r.id), 'none') || ':' || coalesce((SELECT string_agg(k.kind || k.n, '+' ORDER BY k.kind) FROM (SELECT n.kind, count(*) n FROM public.notifications n JOIN public.memberships m ON m.id = n.membership_id WHERE m.room_id = r.id GROUP BY n.kind) k), 'none'), ' ' ORDER BY r.name COLLATE \"C\") FROM public.rooms r WHERE r.create_request_key LIKE 'ar-%-$run_id';")
if [ "$found" != "alone_close:archived:1:none:none alone_join:archived:1:none:none alone_twice:archived:1:none:none ask_ask:open:3:waiting:archive_requested2 ask_twice:open:3:waiting:archive_requested2 cancel_yes:open:3:cancelled:none close_alone:archived:0:none:none hand_yes:open:2:cancelled:became_creator1 join_alone:open:2:none:none join_yes:archived:3:agreed:room_archived2 leave_yes:open:1:cancelled:none no_yes:open:3:refused:archive_refused1 remove_yes:open:2:waiting:archive_requested2+removed_from_room1 save_yes:archived:3:agreed:room_archived2 yes_cancel:archived:3:agreed:room_archived2 yes_hand:archived:3:agreed:room_archived2 yes_join:archived:2:agreed:room_archived1 yes_leave:archived:2:agreed:room_archived2 yes_no:archived:3:agreed:room_archived2 yes_remove:archived:3:agreed:room_archived2 yes_save:archived:3:agreed:room_archived2 yes_twice:archived:3:agreed:room_archived2 yes_yes:archived:3:agreed:room_archived2" ]; then
  echo "FAIL: unexpected rooms: $found"
  exit 1
fi
hold "" "SELECT 1 FROM public.rooms WHERE id IN ('$room_ask_ask', '$room_alone_twice') FOR UPDATE;" 0 &
p1=$!
held
asked_outside=$(psql_exec -c "SELECT id FROM public.archive_requests WHERE room_id = '$room_ask_ask';")
as_nobody="SET request.jwt.claims = '{\"sub\":\"90000000-0000-4000-8000-000000000004\"}'; SET request.jwt.claim.sub = '90000000-0000-4000-8000-000000000004'; SET lock_timeout = '200ms';"
for call in "$(reply outside true)" "$(undo outside)" "$(request ask_ask three)" "$(stay_alone alone_twice)"; do
  outside=$(psql_exec -c "$as_nobody $call" 2>&1 || true)
  case "$outside" in
    *room_unavailable*) ;;
    *) echo "FAIL: someone outside should be refused without waiting, got: $outside"; exit 1 ;;
  esac
done
wait "$p1"
echo "PASS: the first answer counts, and a room is archived whole or goes on."

echo "[25/28] Test: a title watched again, eighteen races side by side..."
both="ARRAY['$series_episode', '92000000-0000-4000-8000-000000000002']::uuid[]"
rewatch() { local room="room_$1" cycle="cycle_$1"; echo "SELECT cycle_id, already_started FROM public.start_room_rewatch('${!room}', '${!cycle}');"; }
# The evening of both episodes, corrected to the first one only.
shorten() { local session="session_$1" me="me_$1"; echo "SELECT revision FROM public.correct_watch_session('${!session}', ARRAY['$series_episode']::uuid[], ARRAY['${!me}']::uuid[], 1, 'short');"; }
late() { local room="room_$1" me="me_$1" cycle="cycle_$1"; echo "SELECT session_id FROM public.confirm_watch_session('${!room}', '$series', '${!cycle}', 'late', ARRAY['92000000-0000-4000-8000-000000000002']::uuid[], ARRAY['${!me}']::uuid[], 2);"; }
catch() { local cycle="cycle_$1"; echo "SELECT viewing_id FROM public.record_solo_viewing('$series', ARRAY['$series_episode']::uuid[], 'rw-$1-$run_id', '${!cycle}');"; }
# What the room has watched before: both episodes, or only the first one (ends), or nothing (begins).
for race in twice again_save ends_again begins_again again_fix fix_again again_del del_again again_catch catch_again again_hand hand_again again_archive archive_again again_start; do
  declare "room_$race=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('rw-$race-$run_id', 'rw-$race');")"
  room_id="room_$race" me_id="me_$race"
  declare "me_$race=$(psql_exec -q -c "SELECT id FROM public.memberships WHERE room_id = '${!room_id}';")"
  declare "member_$race=$(psql_exec -q -c "INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('${!room_id}', '90000000-0000-4000-8000-000000000002', 'Member') RETURNING id;")"
  watched="$both"
  if [ "$race" = ends_again ]; then watched="ARRAY['$series_episode']::uuid[]"; fi
  if [ "$race" = begins_again ]; then
    psql_exec -q -c "$(again "${!room_id}")" >/dev/null
  else
    declare "session_$race=$(psql_exec -q -c "$as_creator SELECT session_id FROM public.confirm_watch_session('${!room_id}', '$series', NULL, 'one', $watched, ARRAY['${!me_id}']::uuid[], 1);")"
  fi
  declare "cycle_$race=$(psql_exec -q -c "SELECT id FROM public.collective_cycles WHERE room_id = '${!room_id}';")"
done
entry_again_start=$(psql_exec -q -c "$as_creator SELECT entry_id FROM public.propose_title('$room_again_start', '$series');")
# Alone, each on their own title.   anew <title> <episode> <key>: after the viewing they have.
psql_exec -q -c "DELETE FROM public.viewing_episode_coverage WHERE viewing_id IN (SELECT id FROM public.viewings WHERE kind = 'solo' AND member_id::text LIKE '90000000-%' AND catch_up_target_viewing_id IS NULL);
  DELETE FROM public.viewings WHERE kind = 'solo' AND member_id::text LIKE '90000000-%' AND catch_up_target_viewing_id IS NULL;"
evening_alone() { echo "SELECT viewing_id FROM public.record_solo_viewing('$series', ARRAY['$series_episode']::uuid[], 'rw-$1-$run_id');"; }
for who in creator member guest; do
  as="as_$who"
  declare "first_$who=$(psql_exec -q -c "${!as} $(evening_alone old)")"
done
anew() { local first="first_$1"; echo "SELECT viewing_id, already_recorded FROM public.record_solo_viewing('$series', ARRAY['$series_episode']::uuid[], 'rw-$2-$run_id', NULL, '${!first}');"; }

pids=()
for race in twice again_save again_fix again_del again_catch again_hand again_archive again_start; do
  hold "$as_creator" "$(rewatch $race)" & pids+=($!)
done
hold "$as_creator" "$(late ends_again)" & pids+=($!)
hold "$as_creator" "SELECT session_id FROM public.confirm_watch_session('$room_begins_again', '$series', '$cycle_begins_again', 'first', ARRAY['$series_episode']::uuid[], ARRAY['$me_begins_again']::uuid[], 1);" & pids+=($!)
hold "$as_creator" "$(shorten fix_again)" & pids+=($!)
hold "$as_creator" "$(drop_it del_again)" & pids+=($!)
hold "$as_member" "$(catch catch_again)" & pids+=($!)
hold "$as_creator" "$(hand hand_again)" & pids+=($!)
hold "" "$(archive archive_again)" & pids+=($!)
hold "$as_creator" "$(anew creator one)" & pids+=($!)
hold "$as_member" "$(anew member one)" & pids+=($!)
hold "$as_guest" "$(anew guest one)" & pids+=($!)
held
second=$(mktemp)
expect_waited "$as_creator $(rewatch twice)" >"$answers" & pids+=($!)
expect_refused "cycle_closed" "$as_creator $(late again_save)" & pids+=($!)
expect_waited "$as_creator $(rewatch ends_again)" >/dev/null & pids+=($!)
expect_refused "episodes_left" "$as_creator $(rewatch begins_again)" & pids+=($!)
expect_refused "cycle_closed" "$as_creator $(shorten again_fix)" & pids+=($!)
expect_refused "episodes_left" "$as_creator $(rewatch fix_again)" & pids+=($!)
expect_refused "cycle_closed" "$as_creator $(drop_it again_del)" & pids+=($!)
expect_refused "episodes_left" "$as_creator $(rewatch del_again)" & pids+=($!)
expect_refused "cycle_closed" "$as_member $(catch again_catch)" & pids+=($!)
expect_waited "$as_creator $(rewatch catch_again)" >/dev/null & pids+=($!)
expect_waited "$as_creator $(hand again_hand)" >/dev/null & pids+=($!)
expect_refused "room_unavailable" "$as_creator $(rewatch hand_again)" & pids+=($!)
expect_waited "$(archive again_archive)" >/dev/null & pids+=($!)
expect_refused "room_archived" "$as_creator $(rewatch archive_again)" & pids+=($!)
# Finished until the rewatch is there: it starts only because it waited.
expect_waited "$as_creator $(start again_start)" >/dev/null & pids+=($!)
expect_waited "$as_creator $(anew creator two)" >/dev/null & pids+=($!)
expect_waited "$as_member $(anew member one)" >"$second" & pids+=($!)
expect_waited "$as_guest $(evening_alone late)" >/dev/null & pids+=($!)
for pid in "${pids[@]}"; do wait "$pid"; done
if [ "$(cat "$answers")" != "$(psql_exec -c "SELECT id FROM public.collective_cycles WHERE room_id = '$room_twice' AND closed_at IS NULL;")|t" ]; then
  echo "FAIL: the second call should get the viewing the first opened, got: $(cat "$answers")"
  exit 1
fi
if [ "$(cut -d'|' -f2 "$second")" != t ]; then
  echo "FAIL: a rewatch alone sent twice should be recognised, got: $(cat "$second")"
  exit 1
fi
rm -f "$second"
# Per room: viewings of the room, the open one, evenings kept.
found=$(psql_exec -c "SELECT string_agg(substr(r.name, 4) || ':' || (SELECT count(*) || ':' || string_agg(cc.cycle_number::text, '+') FILTER (WHERE cc.closed_at IS NULL) FROM public.collective_cycles cc WHERE cc.room_id = r.id) || ':' || (SELECT count(*) FROM public.watch_sessions s WHERE s.room_id = r.id AND s.deleted_at IS NULL), ' ' ORDER BY r.name COLLATE \"C\") FROM public.rooms r WHERE r.create_request_key LIKE 'rw-%-$run_id';")
if [ "$found" != "again_archive:2:2:1 again_catch:2:2:1 again_del:2:2:1 again_fix:2:2:1 again_hand:2:2:1 again_save:2:2:1 again_start:2:2:1 archive_again:1:1:1 begins_again:1:1:1 catch_again:2:2:1 del_again:1:1:0 ends_again:2:2:2 fix_again:1:1:1 hand_again:1:1:1 twice:2:2:1" ]; then
  echo "FAIL: unexpected viewings of the rooms: $found"
  exit 1
fi
# Per person: viewings alone, with the recordings of each.
found=$(psql_exec -c "SELECT string_agg(n, ' ' ORDER BY who) FROM (SELECT who, string_agg(k::text, '+' ORDER BY created_at) AS n FROM (SELECT right(v.member_id::text, 1) AS who, v.created_at, (SELECT count(*) FROM public.solo_recordings s WHERE s.viewing_id = v.id) AS k FROM public.viewings v WHERE v.kind = 'solo' AND v.catch_up_target_viewing_id IS NULL AND v.member_id::text LIKE '90000000-%' AND v.work_id = '$series') x GROUP BY who) y;")
if [ "$found" != "1+2 1+1 1+2" ]; then
  echo "FAIL: each person should have two viewings alone, got: $found"
  exit 1
fi
hold "" "SELECT pg_advisory_xact_lock(public.cycle_lock_key('$room_twice', '$series')); SELECT 1 FROM public.rooms WHERE id = '$room_twice' FOR UPDATE;" 0 &
p1=$!
held
for who in "$as_guest" "$as_member"; do
  outside=$(psql_exec -c "SET lock_timeout = '200ms'; $who $(rewatch twice)" 2>&1 || true)
  case "$outside" in
    *room_unavailable*) ;;
    *) echo "FAIL: someone who does not run the room should be refused without waiting, got: $outside"; exit 1 ;;
  esac
done
wait "$p1"
echo "PASS: one rewatch at a time, nothing left behind, and the earlier viewing is closed once."

echo "[26/28] Test: a playlist frozen, nineteen races side by side..."
# As in group 13: group 22 gave it another form.
start() { local room="room_$1" entry="$2_$1"; echo "SELECT already_started FROM public.start_title('${!room}', '${!entry}');"; }
# freeze <race>: for someone who saw the titles that wait in that room before the race.
freeze() { local room="room_$1" base="base_$1"; echo "SELECT public.freeze_playlist('${!room}', '${!base}');"; }
unfreeze() { local room="room_$1" id="freeze_$1"; echo "SELECT public.unfreeze_playlist('${!room}', '${!id}');"; }
for race in freeze_move move_freeze freeze_order order_freeze freeze_propose propose_freeze freeze_start start_freeze \
  freeze_withdraw withdraw_freeze freeze_front front_freeze freeze_unfreeze unfreeze_freeze freeze_archive archive_freeze \
  two_freezes two_unfreezes removed_freeze; do
  declare "room_$race=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('fr-$race-$run_id', 'fr-$race');")"
  room_id="room_$race"
  row=$(psql_exec -q <<SQL
INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('${!room_id}', '90000000-0000-4000-8000-000000000002', 'Member');
SELECT string_agg(id::text, ' ' ORDER BY role) FROM public.memberships WHERE room_id = '${!room_id}';
SQL
)
  declare "me_$race=${row% *}" "member_$race=${row#* }"
  declare "series_$race=$(psql_exec -q -c "$as_member SELECT entry_id FROM public.propose_title('${!room_id}', '$series');")"
  declare "film_$race=$(psql_exec -q -c "$as_member SELECT entry_id FROM public.propose_title('${!room_id}', '$film');")"
  case $race in
    freeze_propose|propose_freeze) ;;
    *) declare "third_$race=$(psql_exec -q -c "$as_member SELECT entry_id FROM public.propose_title('${!room_id}', '$third');")" ;;
  esac
  case $race in
    *front*) psql_exec -q -c "$as_member $(start $race film)" >/dev/null ;;
  esac
  declare "base_$race=$(psql_exec -q -c "SELECT array_agg(id ORDER BY position) FROM public.playlist_entries WHERE room_id = '${!room_id}' AND position IS NOT NULL;")"
  case $race in
    *unfreeze*)
      psql_exec -q -c "$as_member $(freeze $race)" >/dev/null
      declare "freeze_$race=$(psql_exec -q -c "SELECT id FROM public.playlist_freezes WHERE room_id = '${!room_id}';")" ;;
  esac
done
entry_freeze_withdraw=$film_freeze_withdraw
entry_withdraw_freeze=$film_withdraw_freeze

pids=()
: > "$answers"
for race in freeze_move freeze_order freeze_propose freeze_start freeze_withdraw freeze_front freeze_unfreeze freeze_archive two_freezes; do
  hold "$as_creator" "$(freeze $race)" & pids+=($!)
done
hold "$as_creator" "$(move move_freeze third)" & pids+=($!)
hold "$as_creator" "$(reorder order_freeze)" & pids+=($!)
hold "$as_creator" "$(propose propose_freeze "$third")" & pids+=($!)
hold "$as_creator" "$(start start_freeze film)" & pids+=($!)
hold "$as_member" "$(withdraw withdraw_freeze)" & pids+=($!)
hold "$as_creator" "$(stop front_freeze film)" & pids+=($!)
hold "$as_creator" "$(unfreeze unfreeze_freeze)" & pids+=($!)
hold "$as_creator" "$(unfreeze two_unfreezes)" & pids+=($!)
hold "" "$(archive archive_freeze)" & pids+=($!)
hold "$as_creator" "$(remove "$room_removed_freeze" "$member_removed_freeze")" & pids+=($!)
held
expect_refused "playlist_frozen" "$as_member $(move freeze_move third)" & pids+=($!)
expect_refused "playlist_frozen" "$as_member $(reorder freeze_order)" & pids+=($!)
expect_waited "$as_member $(propose freeze_propose "$third")" >/dev/null & pids+=($!)
expect_waited "$as_member $(start freeze_start film)" >/dev/null & pids+=($!)
expect_waited "$as_member $(withdraw freeze_withdraw)" >/dev/null & pids+=($!)
expect_waited "$as_member $(stop freeze_front film)" >/dev/null & pids+=($!)
expect_waited "$as_member $(unfreeze freeze_unfreeze)" >/dev/null & pids+=($!)
expect_waited "$(archive freeze_archive)" >/dev/null & pids+=($!)
expect_waited "$as_member $(freeze two_freezes)" >/dev/null & pids+=($!)
for race in move_freeze order_freeze propose_freeze start_freeze withdraw_freeze front_freeze; do
  expect_refused "playlist_changed" "$as_member $(freeze $race)" & pids+=($!)
done
expect_waited "$as_member $(freeze unfreeze_freeze)" >/dev/null & pids+=($!)
expect_waited "$as_member $(unfreeze two_unfreezes)" > "$answers" & pids+=($!)
expect_refused "room_archived" "$as_member $(freeze archive_freeze)" & pids+=($!)
expect_refused "room_unavailable" "$as_member $(freeze removed_freeze)" & pids+=($!)
for pid in "${pids[@]}"; do wait "$pid"; done
hold "" "SELECT 1 FROM public.rooms WHERE id = '$room_two_unfreezes' FOR UPDATE;" 0 &
p1=$!
held
outside=$(psql_exec -c "SET lock_timeout = '200ms'; $as_guest $(freeze two_unfreezes)" 2>&1 || true)
outside_undo=$(psql_exec -c "SET lock_timeout = '200ms'; $as_guest $(unfreeze two_unfreezes)" 2>&1 || true)
wait "$p1"
case "$outside$outside_undo" in
  *room_unavailable*room_unavailable*) ;;
  *) echo "FAIL: someone outside should be refused at once, got: $outside $outside_undo"; exit 1 ;;
esac
# Per room: the title in progress, then the waiting ones, a star on the frozen ones; who froze; who unfroze.
found=$(psql_exec -c "SELECT string_agg(substr(r.name, 4) || ':' || (SELECT string_agg(right(e.work_id::text, 1) || CASE WHEN e.position IS NULL THEN 'now' WHEN e.frozen THEN '*' ELSE '' END, ',' ORDER BY e.position NULLS FIRST) FROM public.playlist_entries e WHERE e.room_id = r.id) || COALESCE('/' || f.frozen_by_name, '') || COALESCE('/' || f.unfrozen_by_name, ''), ' ' ORDER BY r.name COLLATE \"C\") FROM public.rooms r LEFT JOIN public.playlist_freezes f ON f.room_id = r.id WHERE r.create_request_key LIKE 'fr-%-$run_id';")
if [ "$found" != "archive_freeze:1,2,3 freeze_archive:1*,2*,3*/Creator freeze_front:2*,1*,3*/Creator freeze_move:1*,2*,3*/Creator freeze_order:1*,2*,3*/Creator freeze_propose:1*,2*,3/Creator freeze_start:2now,1*,3*/Creator freeze_unfreeze:1,2,3/Member/Member freeze_withdraw:1*,3*/Creator front_freeze:2,1,3 move_freeze:3,1,2 order_freeze:3,1,2 propose_freeze:1,2,3 removed_freeze:1,2,3 start_freeze:2now,1,3 two_freezes:1*,2*,3*/Creator two_unfreezes:1,2,3/Member/Creator unfreeze_freeze:1*,2*,3*/Member withdraw_freeze:1,3" ] || [ "$(cat "$answers")" != f ]; then
  echo "FAIL: unexpected sequences: $found; second unfreeze: $(cat "$answers")"
  exit 1
fi
echo "PASS: one freeze at a time, no frozen title moved, and every call saw what came before it."

echo "[27/28] Test: a rating against an archive, a departure, a removal, a deletion and another rating, side by side..."
wipe() { local room="room_$1"; echo "SELECT already_deleted FROM public.delete_watch_session((SELECT id FROM public.watch_sessions WHERE room_id = '${!room}'), 1);"; }
rate() { local viewing="viewing_$1"; echo "SELECT public.rate_viewing('${!viewing}', $2);"; }
for race in rate_archive archive_rate rate_leave leave_rate remove_rate rate_delete delete_rate two_rates bl_rate; do
  declare "room_$race=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('rt-$race-$run_id', 'rt-$race');")"
  room_id="room_$race" member_id="member_$race"
  declare "member_$race=$(psql_exec -q -c "INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('${!room_id}', '90000000-0000-4000-8000-000000000002', 'Member') RETURNING id;")"
  psql_exec -q -c "$as_member SELECT session_id FROM public.confirm_watch_session('${!room_id}', '$series', NULL, 'one', ARRAY['$series_episode']::uuid[], ARRAY['${!member_id}']::uuid[], 1);" >/dev/null
  declare "viewing_$race=$(psql_exec -q -c "SELECT id FROM public.viewings WHERE membership_id = '${!member_id}';")"
done
pids=()
hold "$as_member" "$(rate rate_archive 7)" & pids+=($!)
hold "" "$(archive archive_rate)" & pids+=($!)
hold "$as_member" "$(rate rate_leave 7)" & pids+=($!)
hold "$as_member" "$(leave leave_rate)" & pids+=($!)
hold "$as_creator" "$(remove "$room_remove_rate" "$member_remove_rate")" & pids+=($!)
hold "$as_member" "$(rate rate_delete 7)" & pids+=($!)
hold "$as_member" "$(wipe delete_rate)" & pids+=($!)
hold "$as_member" "$(rate two_rates 7)" & pids+=($!)
held
expect_waited "$(archive rate_archive)" >/dev/null & pids+=($!)
expect_refused "room_archived" "$as_member $(rate archive_rate 7)" & pids+=($!)
expect_waited "$as_member $(leave rate_leave)" >/dev/null & pids+=($!)
expect_refused "room_unavailable" "$as_member $(rate leave_rate 7)" & pids+=($!)
expect_refused "room_unavailable" "$as_member $(rate remove_rate 7)" & pids+=($!)
expect_waited "$as_member $(wipe rate_delete)" >/dev/null & pids+=($!)
expect_refused "viewing_unavailable" "$as_member $(rate delete_rate 7)" & pids+=($!)
expect_waited "$as_member $(rate two_rates 8)" >/dev/null & pids+=($!)
for pid in "${pids[@]}"; do wait "$pid"; done
found=$(psql_exec -c "SELECT string_agg(substr(r.name, 4) || ':' || coalesce(v.rating::text, '-'), ' ' ORDER BY r.name COLLATE \"C\") FROM public.rooms r JOIN public.viewings v ON v.room_id = r.id WHERE r.create_request_key LIKE 'rt-%-$run_id';")
if [ "$found" != "archive_rate:- bl_rate:- delete_rate:- leave_rate:- rate_archive:7 rate_delete:7 rate_leave:7 remove_rate:- two_rates:8" ]; then
  echo "FAIL: unexpected ratings: $found"
  exit 1
fi
echo "PASS: no rating moves once the room is archived or left, none is given to an empty viewing, and the last of two stays."

echo "[28/28] Test: a block set while a call waits..."
# Last: the member stays blocked until cleanup removes the account.
room_block=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('bl-$run_id', 'bl');")
psql_exec -q -c "INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('$room_block', '90000000-0000-4000-8000-000000000002', 'Member');" >/dev/null
entry_block=$(psql_exec -q -c "$as_creator SELECT entry_id FROM public.propose_title('$room_block', '$series');")
# The member would freeze one room, and unfreeze another.
for race in bl_freeze bl_unfreeze; do
  declare "room_$race=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('$race-$run_id', '$race');")"
  room_id="room_$race"
  psql_exec -q -c "INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('${!room_id}', '90000000-0000-4000-8000-000000000002', 'Member');" >/dev/null
  declare "base_$race={$(psql_exec -q -c "$as_creator SELECT entry_id FROM public.propose_title('${!room_id}', '$series');")}"
done
psql_exec -q -c "$as_creator $(freeze bl_unfreeze)" >/dev/null
freeze_bl_unfreeze=$(psql_exec -q -c "SELECT id FROM public.playlist_freezes WHERE room_id = '$room_bl_unfreeze';")
hold "" "SELECT 1 FROM public.rooms WHERE id IN ('$room_block', '$room_blocked', '$room_barred', '$room_bl_freeze', '$room_bl_unfreeze', '$room_bl_rate') FOR UPDATE; UPDATE auth.users SET banned_until = 'infinity' WHERE id = '90000000-0000-4000-8000-000000000002';" 6 &
p1=$!
held
expect_refused "room_unavailable" "$as_member $(fix blocked one)" & p2=$!
expect_refused "room_unavailable" "$as_member $(drop_it barred)" & p3=$!
expect_refused "room_unavailable" "$as_member $(freeze bl_freeze)" & p4=$!
expect_refused "room_unavailable" "$as_member $(unfreeze bl_unfreeze)" & p5=$!
expect_refused "room_unavailable" "$as_member $(rate bl_rate 7)" & p6=$!
expect_refused "proposal_not_yours" "$as_member SELECT public.withdraw_title('$room_block', '$entry_block');"
wait "$p1"
wait "$p2"
wait "$p3"
wait "$p4"
wait "$p5"
wait "$p6"
if [ "$(psql_exec -c "SELECT count(rating) FROM public.viewings WHERE id = '$viewing_bl_rate';")" != 0 ]; then
  echo "FAIL: someone blocked rated a viewing"
  exit 1
fi
frozen=$(psql_exec -c "SELECT string_agg(r.name || ':' || e.frozen || COALESCE('/' || f.frozen_by_name, '') || COALESCE('/' || f.unfrozen_by_name, ''), ' ' ORDER BY r.name) FROM public.rooms r JOIN public.playlist_entries e ON e.room_id = r.id LEFT JOIN public.playlist_freezes f ON f.room_id = r.id WHERE r.id IN ('$room_bl_freeze', '$room_bl_unfreeze');")
if [ "$frozen" != "bl_freeze:false bl_unfreeze:true/Creator" ]; then
  echo "FAIL: someone blocked froze or unfroze a playlist: $frozen"
  exit 1
fi
if [ "$(psql_exec -c "SELECT revision FROM public.watch_sessions WHERE id = '$session_blocked';") $(psql_exec -c "SELECT revision FROM public.watch_sessions WHERE id = '$session_barred';")" != "1 1" ]; then
  echo "FAIL: someone blocked corrected or deleted a session"
  exit 1
fi
if [ "$(psql_exec -c "SELECT count(*) FROM public.playlist_entries WHERE id = '$entry_block';")" != 1 ]; then
  echo "FAIL: someone blocked withdrew a title that is not theirs"
  exit 1
fi
room_chosen=$(psql_exec -q -c "$as_creator SELECT id FROM public.create_room('bc-$run_id', 'bc');")
me_chosen=$(psql_exec -q -c "SELECT id FROM public.memberships WHERE room_id = '$room_chosen';")
guest_chosen=$(psql_exec -q -c "INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES ('$room_chosen', '90000000-0000-4000-8000-000000000003', 'Guest') RETURNING id;")
hold "" "SELECT 1 FROM public.rooms WHERE id = '$room_chosen' FOR UPDATE; UPDATE auth.users SET banned_until = 'infinity' WHERE id = '90000000-0000-4000-8000-000000000003';" &
p1=$!
held
expect_refused "member_unavailable" "$as_creator $(hand chosen "$guest_chosen")"
wait "$p1"
echo "PASS: someone blocked during a call loses their rights, and gains none."

echo "ALL TWO-CONNECTION TESTS PASSED."
