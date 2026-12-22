#!/usr/bin/env bash
# Checks every Edge Function of supabase/functions/ with Deno. Used by the
# `functions` job of ci.yml; runs the same way wherever Deno is installed.
#
#   tool/ci/functions_check.sh --list   prints `present=true|false` for the job
#   tool/ci/functions_check.sh          format, lint, types and tests
#
# The tests get no permission: neither the network nor the environment. That is
# a safety net only; the tests themselves inject the upstream call and count it.
set -euo pipefail

cd "$(dirname "$0")/../.."
root=supabase/functions

sources=$(git ls-files "$root/*.ts")
if [ "${1:-}" = "--list" ]; then
  if [ -z "$sources" ]; then
    echo "No Edge Function yet." >&2
    echo "present=false"
  elif [ ! -s "$root/.dvmrc" ]; then
    echo "::error::$root/.dvmrc is missing: it holds the Deno version, for CI and for local runs." >&2
    exit 1
  else
    echo "present=true"
  fi
  exit 0
fi

failed=0
step() {
  echo "+ $folder: deno $*"
  (cd "$root/$folder" && deno "$@") || { echo "::error::$folder: deno $1 failed."; failed=1; }
}

# In the folder of each function: that is where its deno.json is found.
for folder in $(printf '%s\n' "$sources" | cut -d/ -f3 | sort -u); do
  step fmt --check
  step lint
  # Supabase convention: a folder in `_` holds shared code and is not deployed.
  # Its types and behaviour are checked through the functions that import it.
  case "$folder" in _*) continue ;; esac
  if [ ! -f "$root/$folder/index.ts" ]; then
    echo "::error::$folder has no index.ts: it is not a function, and shared code goes in a folder named _something."
    failed=1
    continue
  fi
  frozen=""
  if [ -f "$root/$folder/deno.lock" ]; then frozen="--frozen"; fi
  # The entry file is what gets deployed, and no test has to import it.
  step check $frozen index.ts
  # Fails when there is no test at all.
  step test $frozen
done
exit "$failed"
