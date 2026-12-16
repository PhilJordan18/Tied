#!/usr/bin/env bash
# Replays the migrations on the disposable Supabase stack `tied-test`, with the
# commands of README.md, "Disposable database reset" (owner: #71). Used by the
# `supabase` job of ci.yml; runs the same way on a Mac with Docker.
#
#   tool/ci/supabase_replay.sh --environment   prints the tool versions
#   tool/ci/supabase_replay.sh                 start, check, reset, check, stop
#
# Local only: a temporary work directory with no linked project, no secret.
# The CLI prints local keys and database URLs: its output goes to a file, and
# on failure it is shown with those values replaced (tool/ci/redact.py).
set -euo pipefail

cd "$(dirname "$0")/../.."
project=tied-test

# The CLI version is the one the README pins: one source, owned by #71.
cli=$(grep -o 'supabase@[0-9][0-9.]*' README.md | sort -u)
if [ "$(printf '%s\n' "$cli" | grep -c .)" != 1 ]; then
  echo "::error::README.md must pin exactly one Supabase CLI version, found: $(echo $cli)"
  exit 2
fi

if [ "${1:-}" = "--environment" ]; then
  echo "Runner image: ${ImageOS:-local} ${ImageVersion:-}"
  docker --version
  docker info --format 'Docker server {{.ServerVersion}}'
  echo "Node $(node --version)"
  [ "$(node -p 'process.versions.node.split(".")[0]')" -ge 20 ] || { echo "::error::Node 20 or newer is required."; exit 2; }
  echo "Supabase CLI $(npx --yes "$cli" --version 2>/dev/null | head -1) (pinned as $cli in README.md)"
  df -h . | tail -1
  exit 0
fi

# Never touch a stack that is already there: it may be someone's work.
if [ -n "$(docker ps -a -q --filter "name=$project")" ]; then
  echo "::error::Containers of $project already exist. Stop that stack first; nothing was changed."
  exit 2
fi

work=$(mktemp -d)
log="$work/cli.log"
cleanup() {
  npx --yes "$cli" --workdir "$work" stop --project-id "$project" --no-backup > /dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT

run() {
  echo "+ supabase $*"
  if ! npx --yes "$cli" --workdir "$work" "$@" > "$log" 2>&1; then
    python3 tool/ci/redact.py < "$log"
    # The CLI applies the migrations inside `start` and `db reset`. An SQL
    # error is the project; anything else (an image that cannot be pulled, a
    # container that does not become healthy) is infrastructure: run again.
    if grep -q 'SQLSTATE' "$log"; then
      echo "::error::supabase $1 failed on a migration: project."
    else
      echo "::error::supabase $1 failed outside the migrations: infrastructure, run the job again."
    fi
    return 1
  fi
}

expected=$(ls supabase/migrations | sed -n 's/^\([0-9]\{14\}\)_.*\.sql$/\1/p' | sort)
applied() {
  docker exec "supabase_db_$project" psql -U postgres -At \
    -c 'select version from supabase_migrations.schema_migrations order by version'
}
check() {
  local got
  got=$(applied)
  if [ "$got" != "$expected" ]; then
    echo "::error::$1: applied migrations differ from the files."
    echo "Files:";   printf '%s\n' "$expected"
    echo "Applied:"; printf '%s\n' "$got"
    return 1
  fi
  echo "$1: $(printf '%s\n' "$expected" | grep -c .) migration(s) applied, same versions as the files."
}

mkdir "$work/supabase"
cp -R supabase/migrations "$work/supabase/"
cp supabase/config.test.jsonc "$work/supabase/config.jsonc"

run start
docker ps --filter "name=$project" --format '{{.Names}} {{.Status}}'
check "After start"
run db reset
check "After reset"
run stop --project-id "$project" --no-backup
echo "Stack $project stopped and removed."
