#!/usr/bin/env python3
"""Fails when the Flutter version used by CI is not the same everywhere.

Usage: python3 tool/ci/check_flutter_version.py [ROOT]
The reference is `FLUTTER_VERSION` and `FLUTTER_COMMIT` in ci.yml. The README
must name the same version, and every workflow that writes a version or a
commit literally (native-on-demand.yml cannot read the `env` of ci.yml) must
write the same ones.
"""
import glob, os, re, sys

LITERALS = (
    ('version', r'^\s*flutter-version:\s*["\']?(\d+\.\d+\.\d+)'),
    ('commit', r'^\s*flutter-commit:\s*["\']?([0-9a-f]{40})\b'),
)


def read(path):
    with open(path, encoding='utf-8') as handle:
        return handle.read()


def versions(root):
    readme = re.search(r'Requires Flutter (\d+\.\d+\.\d+)', read(os.path.join(root, 'README.md')))
    workflow = re.search(r'^\s*FLUTTER_VERSION:\s*["\']?(\d+\.\d+\.\d+)',
                         read(os.path.join(root, '.github', 'workflows', 'ci.yml')), re.M)
    return (readme.group(1) if readme else None, workflow.group(1) if workflow else None)


def problems(root):
    found = []
    readme, version = versions(root)
    if not readme or readme != version:
        found.append('README.md says %s, .github/workflows/ci.yml says %s' % (readme, version))
    commit = re.search(r'^\s*FLUTTER_COMMIT:\s*["\']?([0-9a-f]{40})\b',
                       read(os.path.join(root, '.github', 'workflows', 'ci.yml')), re.M)
    expected = {'version': version, 'commit': commit.group(1) if commit else None}
    for path in sorted(glob.glob(os.path.join(root, '.github', 'workflows', '*.yml'))):
        text = read(path)
        for name, pattern in LITERALS:
            for value in sorted(set(re.findall(pattern, text, re.M))):
                if value != expected[name]:
                    found.append('%s writes the Flutter %s %s, ci.yml says %s'
                                 % (os.path.relpath(path, root), name, value, expected[name]))
    return found


if __name__ == '__main__':
    root = sys.argv[1] if len(sys.argv) > 1 else '.'
    found = problems(root)
    for problem in found:
        print('::error::Flutter version differs: %s.' % problem)
    if not found:
        print('Flutter %s in the README and in every workflow.' % versions(root)[1])
    sys.exit(1 if found else 0)
