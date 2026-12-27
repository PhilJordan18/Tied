#!/usr/bin/env bash
# A first complete evening for two, in the real app on a disposable stack (#79).
#
#   tool/first_evening.sh ios    on a simulator created for the run
#   tool/first_evening.sh web    in Chromium, through chromedriver
#
# For the web, CHROMEDRIVER and CHROME give the two programs, of the same version;
# without them, those that the machine finds by itself are used.
#
# It starts the stack `tied-test`, fills it (#74), launches the app three times on the
# same device storage, and removes everything it made, also after a failure. It stops
# at once if `tied-test` is already there, and knows no other stack.
# It shows no key and no code.
set -euo pipefail
cd "$(dirname "$0")/.."

target=${1:-}
case "$target" in ios | web) ;; *) echo "Usage: tool/first_evening.sh ios|web" >&2; exit 2 ;; esac
project=tied-test
api=http://127.0.0.1:55321
mail=http://127.0.0.1:55324
codes_port=55329
web_port=55330
driver_port=55331
app_id=dev.nexusvault.tied

chromedriver=${CHROMEDRIVER:-chromedriver}
if [ "$target" = web ] && ! command -v "$chromedriver" > /dev/null; then
  echo "chromedriver was not found: set CHROMEDRIVER. Nothing was started." >&2
  exit 2
fi
if [ -n "$(docker ps -a -q --filter "name=$project")" ]; then
  echo "Containers of $project already exist: stop that stack first. Nothing was changed." >&2
  exit 2
fi
cli=$(grep -o 'supabase@[0-9][0-9.]*' README.md | sort -u)

work=$(mktemp -d)
log="$work/run.log"
stack='' codes='' driver='' simulator=''
cleanup() {
  for helper in $codes $driver; do
    kill "$helper" 2> /dev/null || true
    wait "$helper" 2> /dev/null || true
  done
  [ -z "$simulator" ] || xcrun simctl delete "$simulator" || true
  if [ -n "$stack" ]; then
    npx --yes "$cli" --workdir "$work" stop --project-id "$project" --no-backup > /dev/null 2>&1 || true
    [ -z "$(docker ps -a -q --filter "name=$project")" ] || echo "Containers of $project are left." >&2
  fi
  rm -rf "$work"
}
trap cleanup EXIT

failed() {
  echo "First evening ($target): $1 failed." >&2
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

key=$(docker exec "supabase_kong_$project" cat /home/kong/kong.yml | grep -oE 'sb_publishable_[A-Za-z0-9_-]+' | head -1)
titles=$(docker exec "supabase_db_$project" psql -U postgres -X -At -c "
  SELECT string_agg(w.id::text, ',' ORDER BY t.place)
  FROM (VALUES ('Haikyu!!', 1), ('I Want to Eat Your Pancreas', 2), ('Haikyu!! The Dumpster Battle', 3)) t (title, place)
  JOIN public.works w USING (title)")

echo 1 > "$work/launch"
python3 tool/first_evening_codes.py "$codes_port" "$mail" "$work/launch" \
  warm-up@example.test zoe@example.test basile@example.test > "$log" 2>&1 &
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

cat > "$work/defines.json" <<JSON
{
  "SUPABASE_URL": "$api",
  "SUPABASE_PUBLISHABLE_KEY": "$key",
  "TIED_DATA_SOURCE": "supabase",
  "TIED_PLAYLIST": "true",
  "TIED_PUBLIC_ADDRESS": "https://tied.example",
  "EVENING_HELPER": "http://127.0.0.1:$codes_port",
  "EVENING_TITLES": "$titles"
}
JSON

if [ "$target" = ios ]; then
  simulator=$(xcrun simctl create tied-first-evening "iPhone 17")
  xcrun simctl boot "$simulator"
  xcrun simctl bootstatus "$simulator" > /dev/null
  # Left running, the app is not uninstalled: the next launch finds its storage.
  options=(-d "$simulator" --keep-app-running)
else
  "$chromedriver" --port="$driver_port" > "$work/driver.log" 2>&1 &
  driver=$!
  # The same address and the same profile: the next launch finds its storage.
  options=(-d web-server --web-port="$web_port" --browser-name=chrome --headless
    --driver-port="$driver_port" --web-browser-flag="--user-data-dir=$work/browser")
  if [ -n "${CHROME:-}" ]; then
    # Given a profile, chromedriver asks for no first page, and headless Chromium then
    # opens none: the session would never start.
    printf '#!/bin/sh\nexec "%s" "$@" about:blank\n' "$CHROME" > "$work/chrome"
    chmod +x "$work/chrome"
    options+=(--chrome-binary="$work/chrome")
  fi
fi

for launch in 1 2 3; do
  echo "$launch" > "$work/launch"
  echo "Launch $launch."
  flutter drive --driver=test_driver/integration_test.dart \
    --target=integration_test/first_evening_test.dart \
    --dart-define-from-file="$work/defines.json" "${options[@]}" > "$log" 2>&1 \
    || failed "launch $launch"
  # An exit code of 0 is not enough: the output has to say that the launch ended.
  grep -q "First evening: launch $launch passed" "$log" || failed "launch $launch"
  grep -o 'First evening: .*' "$log"
  # The next launch must be a new process: only the device storage may stay.
  if [ "$target" = ios ]; then
    app=$(xcrun simctl spawn "$simulator" launchctl list | awk -v id="UIKitApplication:$app_id" 'index($3, id) { print $1 }')
    xcrun simctl terminate "$simulator" "$app_id"
    # iOS writes the storage of a closed app a few seconds later, and flutter drive
    # installs the app again, which a person does not: what is not written is lost.
    case "$launch" in 1) kept=zoe@example.test ;; 2) kept=basile@example.test ;; *) kept= ;; esac
    storage="$(xcrun simctl get_app_container "$simulator" "$app_id" data)/Library/Preferences/$app_id.plist"
    for _ in $(seq 30); do
      if [ -z "$kept" ] || plutil -convert xml1 -o - "$storage" 2> /dev/null | grep -F "$kept" > /dev/null; then
        kept=
        break
      fi
      sleep 1
    done
    [ -z "$kept" ] || failed "the storage of the session of $kept"
    [ "$launch" != 1 ] || options+=(--use-application-binary=build/ios/iphonesimulator/Runner.app)
  else
    app=$(pgrep -f "user-data-dir=$work/browser" | tr '\n' ' ' || true)
    [ -z "$app" ] || failed "the end of the browser"
  fi
  echo "Launch $launch ended${app:+, process $app}."
done
echo "First evening ($target): the six steps passed."
