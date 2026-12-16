#!/usr/bin/env python3
"""Fails when a translation is missing.

`flutter gen-l10n` exits 0 when a key is missing in a language and only lists
it in the file named by `untranslated-messages-file` (docs/decisions/0002).
Run after generation. Usage: python3 tool/ci/check_l10n.py [PROJECT_DIR]
"""
import json, os, re, sys


def check(project):
    config = os.path.join(project, 'l10n.yaml')
    if not os.path.exists(config):
        return 0, ['Localisation: not configured (no l10n.yaml); nothing to check.']
    with open(config, encoding='utf-8') as handle:
        match = re.search(r'^untranslated-messages-file:\s*["\']?([^"\'#\n]+?)["\']?\s*(#.*)?$', handle.read(), re.M)
    if not match:
        return 1, ['l10n.yaml does not set `untranslated-messages-file`: missing translations cannot be detected.']
    report = os.path.join(project, match.group(1))
    if not os.path.exists(report):
        return 1, ['%s was not generated. Run `flutter gen-l10n` first.' % match.group(1)]
    with open(report, encoding='utf-8') as handle:
        missing = json.load(handle)
    if not missing:
        return 0, ['Localisation: every key is translated.']
    lines = ['Missing translations:']
    for locale in sorted(missing):
        lines += ['  %s: %s' % (locale, key) for key in missing[locale]]
    return 1, lines


if __name__ == '__main__':
    code, lines = check(sys.argv[1] if len(sys.argv) > 1 else '.')
    print('\n'.join(lines))
    sys.exit(code)
