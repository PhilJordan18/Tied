#!/usr/bin/env python3
"""Checks the migration files before any database is started.

Usage: python3 tool/ci/check_migrations.py [DIRECTORY]
Rule of README.md: UTC `YYYYMMDDHHMMSS_description.sql`, snake_case
description. Two files must not share a version: the second would never apply.
A migration that creates a table needs a test: at least one `.sql` file in the
`tests` folder next to the migrations. What the tests cover is for the reviewer.
"""
import datetime, os, re, sys

TABLE = re.compile(r'^[^-\n]*\bcreate\s+(?:unlogged\s+)?table\b', re.I | re.M)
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


def untested(migrations, tests):
    """`migrations` maps a file name to its SQL; `tests` lists the test files."""
    if any(name.endswith('.sql') for name in tests):
        return []
    return ['%s: creates a table, but supabase/tests/ has no .sql test' % name
            for name in sorted(migrations) if TABLE.search(migrations[name])]


def read(path):
    with open(path, encoding='utf-8') as handle:
        return handle.read()


if __name__ == '__main__':
    directory = sys.argv[1] if len(sys.argv) > 1 else os.path.join('supabase', 'migrations')
    names = [name for name in os.listdir(directory) if not name.startswith('.')]
    tests = os.path.join(os.path.dirname(os.path.normpath(directory)), 'tests')
    found = problems(names) + untested({name: read(os.path.join(directory, name)) for name in names},
                                       os.listdir(tests) if os.path.isdir(tests) else [])
    for problem in found:
        print('::error::Migration file %s.' % problem)
    if not found:
        print('%d migration file(s), names valid, tests present if a table is created.' % len(names))
    sys.exit(1 if found else 0)
