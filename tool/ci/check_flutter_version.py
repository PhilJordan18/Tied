#!/usr/bin/env python3
"""Fails when the Flutter version used by CI differs from the one in the README.

Usage: python3 tool/ci/check_flutter_version.py [ROOT]
"""
import os, re, sys


def versions(root):
    with open(os.path.join(root, 'README.md'), encoding='utf-8') as handle:
        readme = re.search(r'Requires Flutter (\d+\.\d+\.\d+)', handle.read())
    with open(os.path.join(root, '.github', 'workflows', 'ci.yml'), encoding='utf-8') as handle:
        workflow = re.search(r'^\s*FLUTTER_VERSION:\s*["\']?(\d+\.\d+\.\d+)', handle.read(), re.M)
    return (readme.group(1) if readme else None, workflow.group(1) if workflow else None)


if __name__ == '__main__':
    readme, workflow = versions(sys.argv[1] if len(sys.argv) > 1 else '.')
    if readme and readme == workflow:
        print('Flutter %s in both the README and the workflow.' % readme)
        sys.exit(0)
    print('::error::Flutter version differs: README says %s, .github/workflows/ci.yml says %s.' % (readme, workflow))
    sys.exit(1)
