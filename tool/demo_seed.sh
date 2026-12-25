#!/usr/bin/env bash
# Fills a local Supabase stack with the demo people, rooms and history of #74.
#
#   tool/demo_seed.sh tied-test     the disposable stack
#   tool/demo_seed.sh tied-local    the regular local stack
#
# It adds, and never deletes: on a stack that already has the demo accounts it stops
# and changes nothing. It only knows the database container of these two stacks in
# the current Docker context, so there is no way to point it at a hosted project.
set -euo pipefail
cd "$(dirname "$0")/.."

case "${1:-}" in
  tied-test | tied-local) container="supabase_db_$1" ;;
  *) echo "Usage: tool/demo_seed.sh tied-test|tied-local" >&2; exit 2 ;;
esac
if [ -z "$(docker ps -q --filter "name=^${container}$")" ]; then
  echo "The stack $1 is not running on this machine. Nothing was changed." >&2
  exit 2
fi
docker exec -i "$container" psql -U postgres -X -q -v ON_ERROR_STOP=1 < supabase/demo/seed.sql > /dev/null
echo "Demo data added to $1. Sign in as lina@example.test, noah@, phil@, sami@ or zoe@."
