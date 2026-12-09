#!/usr/bin/env bash
# End-to-end smoke test against a running local stack (docker compose up -d).
# Needs: curl, jq. Never prints session tokens, passwords or codes.
set -uo pipefail
KRATOS=${KRATOS:-http://localhost:4433}
MAIL=${MAIL:-http://localhost:8025}
ORIGIN=${ORIGIN:-http://localhost:4455}
fail=0; n=0
ok()  { n=$((n+1)); echo "PASS $*"; }
bad() { n=$((n+1)); fail=$((fail+1)); echo "FAIL $*"; }
jqt() { local j=$1; shift; jq -e "$@" <<<"$j" >/dev/null; }
status_and() { local want=$1 got=$2 j=$3; shift 3; [ "$got" = "$want" ] && jqt "$j" "$@"; }
check() { local name=$1; shift; if "$@"; then ok "$name"; else bad "$name"; fi; }

RUN=$(date +%s)$RANDOM
PASS="Vm-$(head -c 12 /dev/urandom | base64 | tr -dc 'A-Za-z0-9')-x9!"
NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
BORN16=$(date -u -d '16 years ago' +%F)                 # turns 16 today -> allowed
BORN15=$(date -u -d '16 years ago + 1 day' +%F)         # turns 16 tomorrow -> rejected

flow()  { curl -s "$KRATOS/self-service/$1/api" | jq -r .id; }
traits() { jq -nc --arg e "$1" --arg b "$2" --arg u "$3" --arg t "$NOW" \
  '{email:$e,username:$u,birthdate:$b,terms_accepted_at:$t,terms_version:"2026-12"}'; }
register_pw() { # email birthdate -> body in $OUT, http status in $CODE
  local f; f=$(flow registration)
  local body; body=$(jq -nc --argjson t "$(traits "$1" "$2" "u$RUN")" --arg p "$PASS" '{method:"password",password:$p,traits:$t}')
  OUT=$(curl -s -w '\n%{http_code}' -H 'Content-Type: application/json' -d "$body" "$KRATOS/self-service/registration?flow=$f")
  CODE=${OUT##*$'\n'}; OUT=${OUT%$'\n'*}
}
mail_code() { # recipient subject-regex -> prints the 6-digit code from Mailpit (waits up to 15s)
  local id code
  for _ in $(seq 15); do
    id=$(curl -s "$MAIL/api/v1/search?query=to:$1" | jq -r '.messages[0].ID // empty')
    [ -n "$id" ] && code=$(curl -s "$MAIL/api/v1/message/$id" | jq -r .Text | grep -oE '\b[0-9]{6}\b' | head -1) && [ -n "$code" ] && { echo "$code"; return; }
    sleep 1
  done
}
clear_mail() { curl -s -X DELETE "$MAIL/api/v1/messages" >/dev/null; }

echo "== health"
check "GET /health/alive"  test "$(curl -s $KRATOS/health/alive | jq -r .status)" = ok
check "GET /health/ready"  test "$(curl -s $KRATOS/health/ready | jq -r .status)" = ok

echo "== native flow methods (UI nodes)"
REG=$(curl -s "$KRATOS/self-service/registration/api"); LOG=$(curl -s "$KRATOS/self-service/login/api")
for m in oidc passkey password code; do
  check "registration/api has group '$m'" jqt "$REG" --arg m $m '[.ui.nodes[].group]|index($m)!=null'
  check "login/api has group '$m'"        jqt "$LOG" --arg m $m '[.ui.nodes[].group]|index($m)!=null'
done
check "oidc node offers provider=google" jqt "$LOG" '[.ui.nodes[]|select(.group=="oidc")|.attributes.value]|index("google")!=null'
check "passkey_challenge node in login flow" jqt "$LOG" '[.ui.nodes[].attributes.name]|index("passkey_challenge")!=null'

echo "== age gate (min 16)"
register_pw "young$RUN@example.com" "$BORN15"
check "15-year-old rejected (HTTP 400, error message on traits.birthdate)" status_and 400 "$CODE" "$OUT" '[.ui.nodes[]|select(.attributes.name=="traits.birthdate")|.messages[]?|select(.type=="error")]|length>0'
check "15-year-old identity NOT created" test "$(curl -s "http://localhost:4434/identities?credentials_identifier=young$RUN@example.com" | jq length)" = 0
register_pw "teen$RUN@example.com" "$BORN16"
check "exactly-16 accepted (HTTP 200 + session_token)" status_and 200 "$CODE" "$OUT" '.session_token|length>10'

echo "== password registration + login + whoami"
EMAIL="user$RUN@example.com"; clear_mail
register_pw "$EMAIL" "1990-05-01"
check "register: 200 + session_token" status_and 200 "$CODE" "$OUT" '.session_token|length>10'
TOKEN=$(jq -r .session_token <<<"$OUT")
W=$(curl -s -H "X-Session-Token: $TOKEN" "$KRATOS/sessions/whoami")
check "whoami (registration token): email + birthdate + terms stored" jqt "$W" --arg e "$EMAIL" '.identity.traits.email==$e and .identity.traits.birthdate=="1990-05-01" and .identity.traits.terms_version=="2026-12" and (.identity.traits.terms_accepted_at|length>0)'
check "registration without session token is rejected by whoami (401)" test "$(curl -s -o /dev/null -w '%{http_code}' $KRATOS/sessions/whoami)" = 401
F=$(flow login)
L=$(curl -s -H 'Content-Type: application/json' -d "$(jq -nc --arg e "$EMAIL" --arg p "$PASS" '{method:"password",identifier:$e,password:$p}')" "$KRATOS/self-service/login?flow=$F")
check "login: session_token returned" jqt "$L" '.session_token|length>10'
TOKEN2=$(jq -r .session_token <<<"$L")
check "whoami (login token) as X-Session-Token" test "$(curl -s -H "X-Session-Token: $TOKEN2" $KRATOS/sessions/whoami | jq -r .identity.traits.email)" = "$EMAIL"
F=$(flow login)
check "wrong password rejected (400)" test "$(curl -s -o /dev/null -w '%{http_code}' -H 'Content-Type: application/json' -d "$(jq -nc --arg e "$EMAIL" '{method:"password",identifier:$e,password:"definitely-wrong-1"}')" "$KRATOS/self-service/login?flow=$F")" = 400
register_pw "$EMAIL" "1990-05-01"
check "duplicate e-mail registration rejected (400)" test "$CODE" = 400

echo "== e-mail code login"
clear_mail
F=$(flow login)
R1=$(curl -s -H 'Content-Type: application/json' -d "$(jq -nc --arg e "$EMAIL" '{method:"code",identifier:$e}')" "$KRATOS/self-service/login?flow=$F")
check "code requested (flow state sent_email)" test "$(jq -r .state <<<"$R1")" = sent_email
CODE6=$(mail_code "$EMAIL")
check "6-digit code received in Mailpit" bash -c '[[ "$1" =~ ^[0-9]{6}$ ]]' _ "$CODE6"
R2=$(curl -s -H 'Content-Type: application/json' -d "$(jq -nc --arg e "$EMAIL" --arg c "$CODE6" '{method:"code",identifier:$e,code:$c}')" "$KRATOS/self-service/login?flow=$F")
check "code login completes: session_token" jqt "$R2" '.session_token|length>10'
check "whoami (code-login token)" test "$(curl -s -H "X-Session-Token: $(jq -r .session_token <<<"$R2")" $KRATOS/sessions/whoami | jq -r .identity.traits.email)" = "$EMAIL"

echo "== e-mail code registration (passwordless, new user)"
EMAIL2="code$RUN@example.com"; clear_mail
F=$(flow registration)
R1=$(curl -s -H 'Content-Type: application/json' -d "$(jq -nc --argjson t "$(traits "$EMAIL2" 2000-01-01 "c$RUN")" '{method:"code",traits:$t}')" "$KRATOS/self-service/registration?flow=$F")
CODE6=$(mail_code "$EMAIL2")
R2=$(curl -s -H 'Content-Type: application/json' -d "$(jq -nc --argjson t "$(traits "$EMAIL2" 2000-01-01 "c$RUN")" --arg c "$CODE6" '{method:"code",traits:$t,code:$c}')" "$KRATOS/self-service/registration?flow=$F")
check "code registration completes: session_token" jqt "$R2" '.session_token|length>10'
echo "== e-mail verification (code)"
check "verification e-mail sent to new user" bash -c '[ -n "$(curl -s "$1/api/v1/search?query=to:$2" | jq -r ".messages[0].ID // empty")" ]' _ "$MAIL" "$EMAIL2"

echo "== code registration also age-gated"
F=$(flow registration)
curl -s -o /dev/null -H 'Content-Type: application/json' -d "$(jq -nc --argjson t "$(traits "kid$RUN@example.com" "$BORN15" "k$RUN")" '{method:"code",traits:$t}')" "$KRATOS/self-service/registration?flow=$F"
CODE6=$(mail_code "kid$RUN@example.com")
R2=$(curl -s -w '\n%{http_code}' -H 'Content-Type: application/json' -d "$(jq -nc --argjson t "$(traits "kid$RUN@example.com" "$BORN15" "k$RUN")" --arg c "${CODE6:-000000}" '{method:"code",traits:$t,code:$c}')" "$KRATOS/self-service/registration?flow=$F")
status_and 400 "${R2##*$'\n'}" "${R2%$'\n'*}" '[.ui.nodes[]|select(.attributes.name=="traits.birthdate")|.messages[]?|select(.type=="error")]|length>0' && ok "15-year-old rejected on code registration too (error on birthdate)" || bad "15-year-old rejected on code registration too"
check "15-year-old (code) identity NOT created" test "$(curl -s "http://localhost:4434/identities?credentials_identifier=kid$RUN@example.com" | jq length)" = 0

echo "== required traits"
f=$(flow registration)
R=$(curl -s -w '\n%{http_code}' -H 'Content-Type: application/json' -d "$(jq -nc --arg p "$PASS" --arg e "nobd$RUN@example.com" '{method:"password",password:$p,traits:{email:$e,terms_accepted_at:"2026-01-01T00:00:00Z",terms_version:"1"}}')" "$KRATOS/self-service/registration?flow=$f")
check "missing birthdate rejected (400)" test "${R##*$'\n'}" = 400
f=$(flow registration)
R=$(curl -s -w '\n%{http_code}' -H 'Content-Type: application/json' -d "$(jq -nc --arg p "$PASS" --arg e "noterms$RUN@example.com" '{method:"password",password:$p,traits:{email:$e,birthdate:"1990-01-01"}}')" "$KRATOS/self-service/registration?flow=$f")
check "missing terms_accepted_at/terms_version rejected (400)" test "${R##*$'\n'}" = 400

echo "== CORS preflight"
H=$(curl -s -i -X OPTIONS -H "Origin: $ORIGIN" -H 'Access-Control-Request-Method: POST' -H 'Access-Control-Request-Headers: content-type,x-session-token' "$KRATOS/self-service/login?flow=x" | tr -d '\r')
check "preflight allows web origin" grep -qi "^access-control-allow-origin: $ORIGIN" <<<"$H"
check "preflight allows X-Session-Token" grep -qi "^access-control-allow-headers:.*x-session-token" <<<"$H"

echo; echo "$((n-fail))/$n passed"; exit $fail
