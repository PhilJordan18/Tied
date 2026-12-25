#!/usr/bin/env python3
"""The sign-in e-mail in both languages (#129), on the disposable stack.

By hand, not in CI: start `tied-test` with its mail catcher, then
    npx supabase@3.4.0 --workdir <the copy> status -o json | python3 supabase/tests/sign_in_email.py
Invented addresses, local mail catcher only. Prints no code.
"""
import json
import re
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


def call(url, body=None):
    data = None if body is None else json.dumps(body).encode()
    request = urllib.request.Request(url, data, {'Content-Type': 'application/json', 'apikey': key})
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


def problem(address, mail, english):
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
    if call(f'{api}/auth/v1/verify', {'type': 'email', 'email': address, 'token': codes[0]})[0] != 200:
        return 'the code does not sign in'


run, failed = int(time.time()), 0
for name, language in CASES.items():
    address = f'{name}-{run}@example.test'
    for account in ('new', 'existing'):
        code, mail = ask(address, language)
        wrong = problem(address, mail, language == 'en')
        failed += bool(wrong)
        print(f'{name:7}{account:9}HTTP {code}  {"FAIL: " + wrong if wrong else "ok"}')
        time.sleep(1.1)  # Auth sends one code per second to an address.
_, mail = ask(f'fr-{run}@example.test', 'en')
wrong = problem(f'fr-{run}@example.test', mail, False)
failed += bool(wrong)
print('An account made in French that asks in English:', wrong or 'still French, as documented')
print(f'{failed} FAILED' if failed else 'ALL PASSED')
sys.exit(bool(failed))
