#!/usr/bin/env python3
"""The sign-in e-mail in both languages (#129), and what a request and a code open (#239),
on the disposable stack.

By hand, not in CI: start `tied-test` with its mail catcher, then
    npx supabase@3.4.0 --workdir <the copy> status -o json | python3 supabase/tests/sign_in_email.py
Invented addresses, local mail catcher only. Prints counts, never a code or a key.
"""
import json
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request

FR, EN = 'Ton code Tied', 'Your Tied code'
NOTHING = object()
CASES = {
    'fr': 'fr', 'en': 'en', 'de': 'de', 'upper': 'EN', 'empty': '', 'none': NOTHING, 'null': None, 'number': 7,
    'true': True, 'list': ['en'], 'object': {'en': 'en'}, 'html': '<b>x</b>{{ .Token }}',
}

status = json.loads(re.search(r'\{.*\}', sys.stdin.read(), re.S).group())
api, key = status['API_URL'], status.get('ANON_KEY') or status['PUBLISHABLE_KEY']
box = re.sub(r':\d+$', ':55324', api)  # The mail catcher of config.test.jsonc.
assert api == 'http://127.0.0.1:55321', 'only on the disposable stack tied-test'


def call(url, body=None, token=None):
    data = None if body is None else json.dumps(body).encode()
    request = urllib.request.Request(url, data, {'Content-Type': 'application/json', 'apikey': key})
    if token:
        request.add_header('Authorization', f'Bearer {token}')
    try:
        with urllib.request.urlopen(request) as answer:
            return answer.status, json.loads(answer.read() or b'{}')
    except urllib.error.HTTPError as error:
        return error.code, {}


def ask(address, language):
    """Asks for a code; returns the status and the new e-mail, or None."""
    def ids():
        return [m['ID'] for m in call(f'{box}/api/v1/messages?limit=500')[1]['messages'] if m['To'][0]['Address'] == address]
    before = ids()
    data = {} if language is NOTHING else {'data': {'language': language}}
    code, _ = call(f'{api}/auth/v1/otp', {'email': address, 'create_user': True, **data})
    for _ in range(20 if code == 200 else 1):
        new = [i for i in ids() if i not in before]
        if new:
            return code, call(f'{box}/api/v1/message/{new[0]}')[1]
        time.sleep(.25)
    return code, None


def account(address):
    """What Auth holds for an address: accounts, confirmed ones, open sessions."""
    answer = subprocess.run(
        ['docker', 'exec', '-i', 'supabase_db_tied-test', 'psql', '-U', 'postgres', '-qAt', '-v', 'ON_ERROR_STOP=1', '-v', f'address={address}'],
        input="""SELECT count(DISTINCT u.id), count(DISTINCT u.id) FILTER (WHERE u.email_confirmed_at IS NOT NULL), count(s.id)
          FROM auth.users u LEFT JOIN auth.sessions s ON s.user_id = u.id WHERE u.email = :'address';""",
        capture_output=True, text=True, check=True)
    return tuple(int(n) for n in answer.stdout.split('|'))


def differs(when, address, confirmed, sessions):
    got = account(address)
    return [] if got == (1, confirmed, sessions) else [
        f'{when}: {got[0]} account, {got[1]} confirmed, {got[2]} session(s), expected 1, {confirmed}, {sessions}']


def problem(address, mail, english, new=False):
    if mail is None:
        return 'no e-mail'
    text = mail['HTML']
    codes = re.findall(r'\b\d{8}\b', text)
    if mail['Subject'] != (EN if english else FR):
        return 'subject: ' + mail['Subject']
    if f'lang="{"en" if english else "fr"}"' not in text or ('Your code' in text) != english or ('Ton code' in text) == english:
        return 'text in the wrong language'
    if len(codes) != 1 or '{{' in text or 'no value' in text or '<b>' in text:
        return 'text not as expected'
    wrong = differs('before the code', address, 0 if new else 1, 0)
    status, session = call(f'{api}/auth/v1/verify', {'type': 'email', 'email': address, 'token': codes[0]})
    if status != 200:
        return '; '.join([*wrong, 'the code does not sign in'])
    wrong += differs('after the code', address, 1, 1)
    call(f'{api}/auth/v1/logout?scope=local', {}, session['access_token'])
    return '; '.join(wrong + differs('after signing out', address, 1, 0))


run, failed = int(time.time()), 0
for name, language in CASES.items():
    address = f'{name}-{run}@example.test'
    for kind in ('new', 'existing'):
        code, mail = ask(address, language)
        wrong = problem(address, mail, language == 'en', kind == 'new')
        failed += bool(wrong)
        print(f'{name:7}{kind:9}HTTP {code}  {"FAIL: " + wrong if wrong else "ok"}')
        time.sleep(1.1)  # Auth sends one code per second to an address.
_, mail = ask(f'fr-{run}@example.test', 'en')
wrong = problem(f'fr-{run}@example.test', mail, False)
failed += bool(wrong)
print('An account made in French that asks in English:', wrong or 'still French, as documented')

# Asks in French, then in English before using a code: the second one signs in, not the first.
# Auth keeps the language of the first request until the person is signed in.
address = f'twice-{run}@example.test'
_, first = ask(address, 'fr')
time.sleep(1.1)
_, mail = ask(address, 'en')
old = re.findall(r'\b\d{8}\b', first['HTML'])[0]
wrong = [] if call(f'{api}/auth/v1/verify', {'type': 'email', 'email': address, 'token': old})[0] != 200 else ['the first code still signs in']
wrong = '; '.join(filter(None, [*wrong, problem(address, mail, False, new=True)]))
failed += bool(wrong)
print('A new person who asks twice, in French then in English:', f'FAIL: {wrong}' if wrong else 'still French, the second code signs in, the first is refused')

# Never types the code, and comes back as a new person.
address = f'never-{run}@example.test'
ask(address, 'fr')
time.sleep(1.1)
ask(address, 'fr')
wrong = '; '.join(differs('after two requests', address, 0, 0))
failed += bool(wrong)
print('A new person who never types a code:', f'FAIL: {wrong}' if wrong else 'one account, not confirmed, no session')
print(f'{failed} FAILED' if failed else 'ALL PASSED')
sys.exit(bool(failed))
