#!/usr/bin/env python3
"""Says whether a failed Supabase CLI command is the project or the runner.

Usage: python3 tool/ci/replay_failure.py < OUTPUT
Prints `project` when the output shows an SQL error or the result of a test
run; otherwise nothing of ours was reached (an image that cannot be pulled, a
container that does not become healthy) and it prints `infrastructure`.
"""
import re, sys

PROJECT = re.compile(r'SQLSTATE|^\s*Result: |^\s*not ok \d|psql:.*ERROR:', re.M)


def kind(output):
    return 'project' if PROJECT.search(output) else 'infrastructure'


if __name__ == '__main__':
    print(kind(sys.stdin.read()))
