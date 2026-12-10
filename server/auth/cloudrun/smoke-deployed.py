#!/usr/bin/env python3
"""Smoke test against the DEPLOYED auth server (native API flows, like the app).
Usage: smoke-deployed.py https://v2-auth-....run.app EMAIL_BASE [--code]
EMAIL_BASE like info@veromaps.com: test accounts use plus-addresses of it, so any
verification mail stays in the owner's own mailbox. Prints no tokens or secrets."""
import json, secrets, sys, urllib.request, urllib.error
from datetime import date

base, email_base = sys.argv[1].rstrip('/'), sys.argv[2]
want_code = '--code' in sys.argv
local, domain = email_base.split('@')
ok = fail = 0

def req(method, path, body=None, token=None):
    data = json.dumps(body).encode() if body is not None else None
    r = urllib.request.Request(base + path, data=data, method=method,
                               headers={'Content-Type': 'application/json', 'Accept': 'application/json',
                                        **({'X-Session-Token': token} if token else {})})
    try:
        with urllib.request.urlopen(r, timeout=30) as res:
            return res.status, json.loads(res.read() or b'{}')
    except urllib.error.HTTPError as e:
        raw = e.read()
        try: return e.code, json.loads(raw or b'{}')
        except ValueError: return e.code, {}

def check(name, cond):
    global ok, fail
    print(('PASS ' if cond else 'FAIL ') + name)
    ok, fail = ok + bool(cond), fail + (not cond)

def errors(body):
    out = [m.get('text', '') for m in body.get('ui', {}).get('messages', [])]
    for n in body.get('ui', {}).get('nodes', []):
        out += [m.get('text', '') for m in n.get('messages', []) if m.get('type') == 'error']
    return out

def traits(email, born):
    return {'email': email, 'birthdate': born, 'terms_accepted_at': '2026-12-10T08:00:00Z', 'terms_version': '2026-12-09'}

tag = secrets.token_hex(4)
email = f'{local}+v2test-{tag}@{domain}'
pw = 'Vm-' + secrets.token_urlsafe(18)
adult = f'{date.today().year - 30}-05-05'
kid = f'{date.today().year - 15}-01-01'

s, b = req('GET', '/health/ready'); check('health ready', s == 200)

_, f = req('GET', '/self-service/registration/api')
s, b = req('POST', f"/self-service/registration?flow={f['id']}", {'method': 'password', 'password': pw, 'traits': traits(email, kid)})
check('under-16 registration is refused', s == 400 and any('16' in t for t in errors(b)))

_, f = req('GET', '/self-service/registration/api')
s, b = req('POST', f"/self-service/registration?flow={f['id']}", {'method': 'password', 'password': pw, 'traits': traits(email, adult)})
token = b.get('session_token')
check('password registration returns a session', s == 200 and bool(token))
if s != 200: print('   ', errors(b) or b.get('error', {}).get('reason'))

s, b = req('GET', '/sessions/whoami', token=token)
check('whoami returns the new identity', s == 200 and b.get('identity', {}).get('traits', {}).get('email') == email)
check('identity stored terms + birthdate', b.get('identity', {}).get('traits', {}).get('terms_version') == '2026-12-09' and b.get('identity', {}).get('traits', {}).get('birthdate') == adult)

_, f = req('GET', '/self-service/login/api')
s, b = req('POST', f"/self-service/login?flow={f['id']}", {'method': 'password', 'identifier': email, 'password': 'wrong-' + pw})
check('wrong password is refused', s == 400)
_, f = req('GET', '/self-service/login/api')
s, b = req('POST', f"/self-service/login?flow={f['id']}", {'method': 'password', 'identifier': email, 'password': pw})
token2 = b.get('session_token')
check('password login works', s == 200 and bool(token2))

s, _ = req('DELETE', '/self-service/logout/api', {'session_token': token2})
s2, _ = req('GET', '/sessions/whoami', token=token2)
check('logout revokes the session', s == 204 and s2 == 401)

if want_code:
    _, f = req('GET', '/self-service/login/api')
    s, b = req('POST', f"/self-service/login?flow={f['id']}", {'method': 'code', 'identifier': email})
    check('e-mail code login: code sent (state sent_email)', b.get('state') == 'sent_email')

s, b = req('GET', '/sessions/whoami')
check('whoami without token is 401', s == 401)
print(f'\n{ok}/{ok + fail} passed; test account: {email}')
sys.exit(1 if fail else 0)
