#!/usr/bin/env python3
"""Checks the build values, makes the web build, then checks the result.

Usage: python3 tool/ci/web_publication.py config/supabase.<name>.json
The only build to publish is the one this command makes (decision record 0004,
#77). It publishes nothing. It names what it refuses, never the value.
"""
import base64, ipaddress, json, pathlib, re, shutil, subprocess, sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
BUILD = ROOT / 'build' / 'web'
NAMES = {'SUPABASE_URL', 'SUPABASE_PUBLISHABLE_KEY', 'TIED_DATA_SOURCE', 'TIED_PUBLIC_ADDRESS'}
PLACEHOLDER = '{SUPABASE_ORIGIN}'
TOKEN = re.compile(r'\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+')
SECRET_KEY = re.compile(r'\bsb_secret_[A-Za-z0-9_-]{8,}')
# Identifiers of lib/data/fixtures/: one left in the build means that the sample data is still in it.
SAMPLES = ('fx-member-phil', 'fx-room-les-corbeaux', 'fx-title-haikyu', 'fx-request-lina')


def role(token):
    """The role written in a signed token, or None when it has none."""
    payload = token.split('.')[1]
    try:
        content = json.loads(base64.urlsafe_b64decode(payload + '=' * (-len(payload) % 4)))
    except ValueError:
        return None
    return content.get('role') if isinstance(content, dict) else None


def is_public_key(key):
    if re.fullmatch(r'sb_publishable_[A-Za-z0-9_-]+', key):
        return True
    return bool(TOKEN.fullmatch(key)) and role(key) == 'anon'


def is_public_address(value):
    """An https origin on a public host name; stricter than the app, which accepts this machine."""
    # The whole text is matched, not parsed: it is copied into a security header.
    match = re.fullmatch(r'https://([a-z0-9.-]+)(:[0-9]{1,5})?/?', value)
    if not match:
        return False
    host = match.group(1)
    try:
        ipaddress.ip_address(host)
        return False
    except ValueError:
        return '.' in host and not host.endswith(('.localhost', '.local', '.internal', '.test', '.'))


def values_problems(values):
    if not isinstance(values, dict) or not all(isinstance(v, str) for v in values.values()):
        return ['the file must be one JSON object of text values']
    # A name of an unusual form may be a key put in the wrong place: it is not shown.
    found = ['%s: this name is not a known build value' % (name if re.fullmatch('[A-Z_]{1,40}', name) else 'a name')
             for name in sorted(set(values) - NAMES)]
    if values.get('TIED_DATA_SOURCE') != 'supabase':
        found.append('TIED_DATA_SOURCE: must be "supabase"')
    if not is_public_address(values.get('SUPABASE_URL', '')):
        found.append('SUPABASE_URL: must be the https address of a hosted project')
    if not is_public_key(values.get('SUPABASE_PUBLISHABLE_KEY', '')):
        found.append('SUPABASE_PUBLISHABLE_KEY: must be a public key')
    if not is_public_address(values.get('TIED_PUBLIC_ADDRESS', 'https://not.given')):
        found.append('TIED_PUBLIC_ADDRESS: must be an https address, or be left out')
    return found


def content_problems(texts):
    """What no published file may contain, on the web or in the Android bundle."""
    found = []
    for name, text in texts.items():
        if SECRET_KEY.search(text):
            found.append('%s: contains a secret Supabase key' % name)
        if any(role(token) != 'anon' for token in TOKEN.findall(text)):
            found.append('%s: contains a signed token that is not the public key' % name)
    if any(sample in text for text in texts.values() for sample in SAMPLES):
        found.append('the build contains the sample data')
    return found


def build_problems(folder, supabase_url):
    texts = {path.relative_to(folder).as_posix(): path.read_bytes().decode('latin-1')
             for path in sorted(p for p in folder.rglob('*') if p.is_file())}
    found = content_problems(texts)
    if any('A new Flutter project' in text for text in texts.values()):
        found.append('the build still has the description of the Flutter template')
    if not any(supabase_url in text for name, text in texts.items() if name.endswith('.js')):
        found.append('the build does not contain SUPABASE_URL')
    if 'index.html' not in texts:
        found.append('index.html is missing')
    if '_redirects' not in texts:
        found.append('_redirects is missing')
    if PLACEHOLDER in texts.get('_headers', PLACEHOLDER):
        found.append('_headers is missing or not filled in')
    return found


def refuse(found):
    print('\n'.join(['Not publishable:'] + ['  - ' + problem for problem in found]), file=sys.stderr)
    return 1


def main(argv):
    if len(argv) != 1:
        print(__doc__, file=sys.stderr)
        return 2
    # First of all: whatever happens next, an earlier build is no longer there to publish.
    if BUILD.exists():
        shutil.rmtree(BUILD)
    values_file = pathlib.Path(argv[0]).resolve()
    try:
        values = json.loads(values_file.read_text(encoding='utf-8'))
    except (OSError, ValueError):
        return refuse(['the values file cannot be read as JSON'])
    found = values_problems(values)
    if found:
        return refuse(found)

    subprocess.run(['flutter', 'build', 'web', '--release', '--web-content-hash', '--no-web-resources-cdn', '--csp',
                    '--dart-define-from-file=%s' % values_file], cwd=ROOT, check=True)
    headers = BUILD / '_headers'
    url = values['SUPABASE_URL']
    if headers.exists():
        headers.write_text(headers.read_text(encoding='utf-8').replace(PLACEHOLDER, url.rstrip('/')), encoding='utf-8')

    found = build_problems(BUILD, url)
    if found:
        shutil.rmtree(BUILD)
        return refuse(found)
    print('Ready in %s. Nothing was published.' % BUILD.relative_to(ROOT))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
