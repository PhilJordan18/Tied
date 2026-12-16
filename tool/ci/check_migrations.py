#!/usr/bin/env python3
"""Checks the names of the migration files before any database is started.

Usage: python3 tool/ci/check_migrations.py [DIRECTORY]
Rule of README.md: UTC `YYYYMMDDHHMMSS_description.sql`, snake_case
description. Two files must not share a version: the second would never apply.
"""
import datetime, os, re, sys

NAME = re.compile(r'^(\d{14})_[a-z0-9]+(?:_[a-z0-9]+)*\.sql$')


def problems(names):
    found, seen = [], {}
    for name in sorted(names):
        match = NAME.match(name)
        if not match:
            found.append('%s: expected YYYYMMDDHHMMSS_snake_case.sql' % name)
            continue
        version = match.group(1)
        try:
            datetime.datetime.strptime(version, '%Y%m%d%H%M%S')
        except ValueError:
            found.append('%s: %s is not a date and time' % (name, version))
        if version in seen:
            found.append('%s: same version as %s' % (name, seen[version]))
        seen.setdefault(version, name)
    return found


if __name__ == '__main__':
    directory = sys.argv[1] if len(sys.argv) > 1 else os.path.join('supabase', 'migrations')
    names = [name for name in os.listdir(directory) if not name.startswith('.')]
    found = problems(names)
    for problem in found:
        print('::error::Migration file %s.' % problem)
    if not found:
        print('%d migration file(s), names valid.' % len(names))
    sys.exit(1 if found else 0)
