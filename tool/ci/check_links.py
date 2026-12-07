#!/usr/bin/env python3
"""Checks that relative links in tracked Markdown files point to existing files.

Usage: python3 tool/ci/check_links.py [ROOT]
Anchors and external links are not checked. docs/design has its own, stricter
check: tool/check_design_docs.py.
"""
import os, re, subprocess, sys

LINK = re.compile(r'\]\(([^)\s]+)\)')
SKIP = ('http://', 'https://', 'mailto:', '#')


def broken_links(root, files):
    errors, count = [], 0
    for name in files:
        with open(os.path.join(root, name), encoding='utf-8') as handle:
            text = re.sub(r'```.*?```', '', handle.read(), flags=re.S)
        for target in LINK.findall(text):
            if target.startswith(SKIP):
                continue
            count += 1
            path = target.split('#', 1)[0]
            if path and not os.path.exists(os.path.join(root, os.path.dirname(name), path)):
                errors.append('%s: broken link %s' % (name, target))
    return errors, count


def tracked_markdown(root):
    out = subprocess.run(['git', 'ls-files', '*.md'], cwd=root, check=True, capture_output=True, text=True)
    return [line for line in out.stdout.splitlines() if line]


if __name__ == '__main__':
    root = sys.argv[1] if len(sys.argv) > 1 else '.'
    files = tracked_markdown(root)
    errors, count = broken_links(root, files)
    print('\n'.join(errors) if errors else 'Markdown links: %d relative links in %d files, none broken.' % (count, len(files)))
    sys.exit(1 if errors else 0)
