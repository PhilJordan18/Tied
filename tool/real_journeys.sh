#!/usr/bin/env bash
# Journeys first built on fixtures, in the real app on a disposable stack (#11).
#
#   tool/real_journeys.sh web sessions   confirm, correct, delete an evening; one whose answer is lost (#50)
#   tool/real_journeys.sh web home       Home, À rattraper, watched alone, a notification
#   tool/real_journeys.sh web endings    archive asked, declined, accepted; leave, hand over, close
#   tool/real_journeys.sh web catalog    a very long title 360 px wide, then a real search
#
# The catalog group reads TMDB, with the token of ~/.config/tied/tmdb-read-token, and
# fails past 12 calls. The token goes to a mode-600 file of the work directory only.
#
# Each group starts `tied-test`, adds the demo data (#74), drives a debug web build in
# headless Chromium through chromedriver, and removes everything it made, also after a
# failure. It stops at once if `tied-test` is already there, and knows no other stack.
# CHROMEDRIVER and CHROME give the two programs, as for tool/first_evening.sh.
# A debug build: in a release build the test cannot type in a field (tried at 5181a25).
# It carries TIED_PLAYLIST too: it is not the published build, which
# tool/ci/web_publication.py checks apart.
set -euo pipefail
cd "$(dirname "$0")/.."

target=${1:-}
group=${2:-}
usage="Usage: tool/real_journeys.sh web sessions|home|catalog|endings"
[ "$target" = web ] || { echo "$usage" >&2; exit 2; }
case "$group" in sessions | home | catalog | endings) ;; *) echo "$usage" >&2; exit 2 ;; esac
token_file=~/.config/tied/tmdb-read-token
if [ "$group" = catalog ] && [ ! -s "$token_file" ]; then
  echo "No TMDB token in $token_file. Nothing was started." >&2
  exit 2
fi
project=tied-test
api=http://127.0.0.1:55321
mail=http://127.0.0.1:55324
codes_port=55329
web_port=55330
driver_port=55331
relay_port=55332

chromedriver=${CHROMEDRIVER:-chromedriver}
command -v "$chromedriver" > /dev/null || { echo "chromedriver was not found: set CHROMEDRIVER. Nothing was started." >&2; exit 2; }
if [ -n "$(docker ps -a -q --filter "name=$project")" ] || [ -n "$(docker volume ls -q --filter "name=_$project")" ]; then
  echo "Containers or volumes of $project already exist: nothing was changed." >&2
  exit 2
fi
cli=$(grep -o 'supabase@[0-9][0-9.]*' README.md | sort -u)

work=$(mktemp -d)
log="$work/run.log"
stack='' codes='' driver='' serve='' relay=''
started=$(date +%s)
cleanup() {
  for helper in $codes $driver $serve $relay; do
    kill "$helper" 2> /dev/null || true
    wait "$helper" 2> /dev/null || true
  done
  # Only the browser of this run: its profile is in the work directory.
  pkill -f "user-data-dir=$work/browser" 2> /dev/null || true
  if [ -n "$stack" ]; then
    npx --yes "$cli" --workdir "$work" stop --project-id "$project" --no-backup > /dev/null 2>&1 || true
    [ -z "$(docker ps -a -q --filter "name=$project")" ] || echo "Containers of $project are left." >&2
    [ -z "$(docker volume ls -q --filter "name=_$project")" ] || echo "Volumes of $project are left." >&2
  fi
  # Counted also after a failure.
  [ ! -f "$work/serve.log" ] || echo "Real journeys ($group): $(grep -c 'catalog tmdb call' "$work/serve.log") TMDB calls."
  rm -rf "$work"
  echo "Real journeys ($group): $(($(date +%s) - started)) s in all."
}
trap cleanup EXIT

failed() {
  echo "Real journeys ($group): $1 failed." >&2
  python3 tool/ci/redact.py < "$log" | tail -60 >&2
  exit 1
}

echo "Starting $project."
mkdir "$work/supabase"
cp -R supabase/migrations supabase/templates "$work/supabase/"
cp supabase/config.test.jsonc "$work/supabase/config.jsonc"
stack=started
npx --yes "$cli" --workdir "$work" start > "$log" 2>&1 || failed "the start of the stack"
tool/demo_seed.sh "$project" > "$log" 2>&1 || failed "the demo data"
if [ "$group" = catalog ]; then
  docker exec -i "supabase_db_$project" psql -U postgres -X -q -v ON_ERROR_STOP=1 \
    < tool/real_journeys_catalog.sql > "$log" 2>&1 || failed "the long title"
  mkdir -p "$work/supabase/functions"
  cp -R supabase/functions/catalog supabase/functions/_catalog "$work/supabase/functions/"
  # In this copy only, one log line for each TMDB call, to count them: the
  # function of the repository stays as deployed.
  python3 - "$work/supabase/functions/catalog/index.ts" > "$log" 2>&1 <<'PY' || failed "the copy of the function"
import sys
path = sys.argv[1]
text = open(path).read()
old = "Deno.serve(createHandler({\n  fetch,\n"
new = ("Deno.serve(createHandler({\n"
       "  fetch: (input, init) => {\n"
       "    console.log(\"catalog tmdb call\");\n"
       "    return fetch(input, init);\n"
       "  },\n")
if text.count(old) != 1:
    sys.exit("catalog/index.ts changed: the counting line has no place.")
open(path, "w").write(text.replace(old, new))
PY
  (umask 077; { printf 'TMDB_READ_TOKEN='; cat "$token_file"; } > "$work/env")
  npx --yes "$cli" --workdir "$work" functions serve --env-file "$work/env" > "$work/serve.log" 2>&1 &
  serve=$!
  answered=''
  for _ in $(seq 60); do
    if curl -s -o /dev/null -w '%{http_code}' "$api/functions/v1/catalog" | grep -qE '400|401'; then
      answered=yes
      break
    fi
    sleep 1
  done
  [ -n "$answered" ] || failed "the start of the function"
fi

key=$(docker exec "supabase_kong_$project" cat /home/kong/kong.yml | grep -oE 'sb_publishable_[A-Za-z0-9_-]+' | head -1)
titles=$(docker exec "supabase_db_$project" psql -U postgres -X -At -c "
  SELECT string_agg(w.id::text, ',' ORDER BY t.place)
  FROM (VALUES ('Haikyu!!', 1), ('86 EIGHTY-SIX', 2), ('I Want to Eat Your Pancreas', 3)) t (title, place)
  JOIN public.works w USING (title)")
[ "$group" != catalog ] || titles="$titles,$(docker exec "supabase_db_$project" psql -U postgres -X -At -c "
  SELECT w.id FROM public.works w WHERE w.title LIKE 'The Extraordinarily Long%'")"

# One launch: the helper of #79 answers 1 to /launch.
echo 1 > "$work/launch"
python3 tool/first_evening_codes.py "$codes_port" "$mail" "$work/launch" warm-up@example.test \
  lina@example.test noah@example.test phil@example.test zoe@example.test > "$log" 2>&1 &
codes=$!

# For its first seconds Auth sends its default mail, a link without a code (#129).
warm=
for _ in 1 2 3 4 5 6; do
  curl -s -o /dev/null -X POST "$api/auth/v1/otp" -H "apikey: $key" \
    -H 'Content-Type: application/json' -d '{"email":"warm-up@example.test"}' || true
  if curl -sf -o /dev/null "http://127.0.0.1:$codes_port/code?to=warm-up@example.test"; then
    warm=yes
    break
  fi
done
[ -n "$warm" ] || failed "the first mail with a code"

# Only here, the app speaks to the server through a relay that can lose an answer.
app_api=$api
if [ "$group" = sessions ]; then
  python3 tool/lost_answer.py "$relay_port" "$api" > "$log" 2>&1 &
  relay=$!
  app_api=http://127.0.0.1:$relay_port
  curl -s -o /dev/null --retry 10 --retry-connrefused --retry-delay 1 "$app_api/relay/release" || failed "the relay"
fi

cat > "$work/defines.json" <<JSON
{
  "SUPABASE_URL": "$app_api",
  "SUPABASE_PUBLISHABLE_KEY": "$key",
  "TIED_DATA_SOURCE": "supabase",
  "TIED_PLAYLIST": "true",
  "TIED_PUBLIC_ADDRESS": "https://tied.example",
  "EVENING_HELPER": "http://127.0.0.1:$codes_port",
  "JOURNEY_RELAY": "$app_api",
  "JOURNEY_TITLES": "$titles",
  "JOURNEY_GROUP": "$group"
}
JSON

"$chromedriver" --port="$driver_port" > "$work/driver.log" 2>&1 &
driver=$!
options=(-d web-server --web-port="$web_port" --browser-name=chrome --headless
  --driver-port="$driver_port" --web-browser-flag="--user-data-dir=$work/browser")
if [ -n "${CHROME:-}" ]; then
  # Given a profile, chromedriver asks for no first page, and headless Chromium then
  # opens none: the session would never start.
  printf '#!/bin/sh\nexec "%s" "$@" about:blank\n' "$CHROME" > "$work/chrome"
  chmod +x "$work/chrome"
  options+=(--chrome-binary="$work/chrome")
fi

echo "Driving the debug build: $group."
flutter drive --driver=test_driver/real_journeys.dart \
  --target=integration_test/real_journeys_test.dart \
  --dart-define-from-file="$work/defines.json" "${options[@]}" > "$log" 2>&1 \
  || failed "the journeys"
# An exit code of 0 is not enough: the output has to say that the group ended.
grep -q "Real journeys: $group passed" "$log" || failed "the journeys"
grep -o 'Real journeys: .*' "$log"
if [ "$group" = catalog ]; then
  calls=$(grep -c 'catalog tmdb call' "$work/serve.log" || true)
  [ "$calls" -le 12 ] || { echo "More than 12 TMDB calls." >&2; exit 1; }
fi
