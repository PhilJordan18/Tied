#!/usr/bin/env python3
"""Checks the build values, makes the Android bundle, then checks the result.

Usage: python3 tool/ci/android_publication.py config/supabase.<name>.json
The only bundle to upload is the one this command makes (decision record 0004,
#85). It uploads nothing. It names what it refuses, never the value.
"""
import json, pathlib, struct, subprocess, sys, zipfile

import web_publication

ROOT = pathlib.Path(__file__).resolve().parents[2]
BUNDLE = ROOT / 'build' / 'app' / 'outputs' / 'bundle' / 'release' / 'app-release.aab'
PAGE = 16 * 1024


def values_problems(values):
    found = web_publication.values_problems(values)
    # A phone cannot guess the address that invitation links start with.
    if isinstance(values, dict) and 'TIED_PUBLIC_ADDRESS' not in values:
        found.append('TIED_PUBLIC_ADDRESS: is missing')
    return found


def signer(bundle):
    """The owner written in the signing certificate, or None when nothing signed it."""
    shown = subprocess.run(['keytool', '-J-Duser.language=en', '-printcert', '-jarfile', str(bundle)],
                           stdout=subprocess.PIPE, text=True, check=True).stdout
    return next((line[len('Owner: '):] for line in shown.splitlines() if line.startswith('Owner: ')), None)


def has_large_pages(library):
    """Whether each loaded part of a 64-bit ELF library is aligned to 16 KB."""
    start, = struct.unpack_from('<Q', library, 32)
    size, count = struct.unpack_from('<HH', library, 54)
    parts = [start + size * i for i in range(count)]
    return all(struct.unpack_from('<Q', library, part + 48)[0] >= PAGE
               for part in parts if struct.unpack_from('<I', library, part)[0] == 1)


def bundle_problems(bundle, supabase_url):
    with zipfile.ZipFile(bundle) as archive:
        contents = {name: archive.read(name) for name in archive.namelist()}
    texts = {name: content.decode('latin-1') for name, content in contents.items()}
    found = web_publication.content_problems(texts)
    if not any(supabase_url in text for name, text in texts.items() if name.endswith('/libapp.so')):
        found.append('the bundle does not contain SUPABASE_URL')
    for name, content in contents.items():
        if name.endswith('.so') and '/lib/' in name and content[4] == 2 and not has_large_pages(content):
            found.append('%s: is not aligned to 16 KB' % name)
    owner = signer(bundle)
    if owner is None:
        found.append('the bundle is not signed')
    elif 'CN=Android Debug' in owner:
        found.append('the bundle is signed with the debug key')
    return found


def main(argv):
    if len(argv) != 1:
        print(__doc__, file=sys.stderr)
        return 2
    # First of all: whatever happens next, an earlier bundle is no longer there to upload.
    BUNDLE.unlink(missing_ok=True)
    values_file = pathlib.Path(argv[0]).resolve()
    try:
        values = json.loads(values_file.read_text(encoding='utf-8'))
    except (OSError, ValueError):
        return web_publication.refuse(['the values file cannot be read as JSON'])
    found = values_problems(values)
    if not (ROOT / 'android' / 'key.properties').exists():
        found.append('android/key.properties: is missing, so the debug key would sign the bundle')
    if found:
        return web_publication.refuse(found)

    found = ['the build or its checks did not finish']
    try:
        subprocess.run(['flutter', 'build', 'appbundle', '--release', '--dart-define-from-file=%s' % values_file],
                       cwd=ROOT, check=True)
        found = bundle_problems(BUNDLE, values['SUPABASE_URL'])
    finally:
        # Also when the build fails after writing it: only a checked bundle stays.
        if found:
            BUNDLE.unlink(missing_ok=True)
    if found:
        return web_publication.refuse(found)
    print('Ready: %s. Nothing was uploaded.' % BUNDLE.relative_to(ROOT))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
