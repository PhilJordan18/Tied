#!/usr/bin/env python3
"""Compares the native plugins of two checkouts, per platform, by name and version.

Usage: python3 tool/ci/plugin_sets.py BASE_DIR HEAD_DIR
Reads `.flutter-plugins-dependencies`, written by `flutter pub get`, in each
directory. A missing file means no plugin. Prints `android_plugins=true|false`
and `ios_plugins=true|false` (GITHUB_OUTPUT format), then what changed.

Only plugins with native code count (`native_build` true). The version comes
from the package directory name, so the location of the pub cache is irrelevant.
"""
import json, os, re, sys

PLATFORMS = ('android', 'ios')


def identity(plugin):
    folder = os.path.basename(plugin['path'].rstrip('/'))
    match = re.match(r'^(.*)-(\d[^/]*)$', folder)
    if match and match.group(1) == plugin['name']:
        return '%s@%s' % (plugin['name'], match.group(2))
    return '%s@%s' % (plugin['name'], plugin['path'])  # path or git dependency


def native_sets(document):
    plugins = document.get('plugins', {})
    return {
        platform: {identity(p) for p in plugins.get(platform, []) if p.get('native_build')}
        for platform in PLATFORMS
    }


def load(directory):
    path = os.path.join(directory, '.flutter-plugins-dependencies')
    if not os.path.exists(path):
        return native_sets({})
    with open(path, encoding='utf-8') as handle:
        return native_sets(json.load(handle))


def compare(base, head):
    return {p: sorted(base[p] ^ head[p]) for p in PLATFORMS}


def main(argv):
    difference = compare(load(argv[0]), load(argv[1]))
    for platform in PLATFORMS:
        print('%s_plugins=%s' % (platform, 'true' if difference[platform] else 'false'))
    for platform in PLATFORMS:
        print('# %s: %s' % (platform, ', '.join(difference[platform]) or 'unchanged'), file=sys.stderr)


if __name__ == '__main__':
    main(sys.argv[1:])
