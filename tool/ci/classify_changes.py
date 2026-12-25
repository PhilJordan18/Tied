#!/usr/bin/env python3
"""Maps changed paths to CI categories.

Usage: git diff --name-only --no-renames A B | python3 tool/ci/classify_changes.py [--all]
Prints one `name=true|false` line per category, in the GITHUB_OUTPUT format.
`--all` is used when no diff can be trusted (new branch, forced push).

Which job each category starts is decided in .github/workflows/ci.yml.
A path that matches no rule is `dart`: an unknown file gets the full check.
"""
import sys

CATEGORIES = ('ci', 'docs', 'functions', 'supabase', 'android', 'ios', 'dart', 'lock')

RULES = (
    ('ci', ('.github/workflows/', '.github/actions/', 'tool/ci/')),
    # Before `supabase`: the replay of the migrations does not read the functions.
    ('functions', ('supabase/functions/',)),
    ('supabase', ('supabase/', 'tool/demo_seed.sh')),
    ('android', ('android/',)),
    ('ios', ('ios/',)),
    ('docs', ('docs/', '.github/', '.claude/', '.agents/', '.codex/', 'tool/check_design_docs.py')),
)


def category(path):
    for name, prefixes in RULES:
        if any(path == p or path.startswith(p) for p in prefixes):
            return name
    if path.endswith('.md'):
        return 'docs'
    return 'dart'


def classify(paths):
    found = {name: False for name in CATEGORIES}
    for path in paths:
        path = path.strip()
        if not path:
            continue
        found[category(path)] = True
        if path == 'pubspec.lock':
            found['lock'] = True
    return found


def everything():
    """New branch or forced push: every Linux check runs; `ios` keeps its own triggers."""
    found = {name: True for name in CATEGORIES}
    found['ios'] = False
    return found


def main(argv, stdin):
    found = everything() if '--all' in argv else classify(stdin.read().splitlines())
    for name in CATEGORIES:
        print('%s=%s' % (name, 'true' if found[name] else 'false'))


if __name__ == '__main__':
    main(sys.argv[1:], sys.stdin)
