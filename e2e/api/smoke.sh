#!/usr/bin/env bash
# API smoke test for invite sign-up and account deletion against the LOCAL Supabase stack.
# Run from the repo root after `supabase start`: bash e2e/api/smoke.sh
# Uses the local anon key from .env.local and issues an invite through the local database container.
set -euo pipefail

set -a
# shellcheck disable=SC1091
. ./.env.local
set +a
URL=$EXPO_PUBLIC_SUPABASE_URL
KEY=$EXPO_PUBLIC_SUPABASE_ANON_KEY
FN=$URL/functions/v1
MAILPIT=http://127.0.0.1:54324
DB=supabase_db_traydaye

case "$URL" in
  http://127.0.0.1:*|http://localhost:*) ;;
  *) echo "Refusing to run: EXPO_PUBLIC_SUPABASE_URL is not local" >&2; exit 1 ;;
esac

FAILURES=0
TOKEN=$KEY

expect() { # name expected actual
  if [[ "$3" == *"$2"* ]]; then
    echo "ok   - $1"
  else
    echo "FAIL - $1: expected $2, got $3"
    FAILURES=$((FAILURES + 1))
  fi
}

# post PATH TOKEN FORMAT [ARGS...]: POSTs a JSON body built with printf.
post() {
  local path=$1 token=$2 format=$3 body
  shift 3
  # shellcheck disable=SC2059
  body=$(printf "$format" "$@")
  curl -s -X POST "$URL$path" -H "apikey: $KEY" -H "Authorization: Bearer $token" \
    -H 'Content-Type: application/json' -d "$body"
}

expect_not() { # name unexpected actual
  if [[ "$3" != *"$2"* ]]; then
    echo "ok   - $1"
  else
    echo "FAIL - $1: did not expect $2, got $3"
    FAILURES=$((FAILURES + 1))
  fi
}

get() { # PATH TOKEN
  curl -s "$URL$1" -H "apikey: $KEY" -H "Authorization: Bearer $2"
}

sql() { docker exec "$DB" psql -U postgres -Atc "$1"; }

email_count() { # EMAIL
  curl -s "$MAILPIT/api/v1/search?query=to:$1" | python3 -c 'import sys,json;print(json.load(sys.stdin)["messages_count"])'
}

latest_otp() { # EMAIL
  local id
  id=$(curl -s "$MAILPIT/api/v1/search?query=to:$1" \
    | python3 -c 'import sys,json;print(json.load(sys.stdin)["messages"][0]["ID"])')
  curl -s "$MAILPIT/api/v1/message/$id" \
    | python3 -c 'import sys,json,re;print(re.search(r"\b\d{6}\b",json.load(sys.stdin)["Text"]).group(0))'
}

# Locally every caller shares one gateway address, so start and end with a clean rate limit.
sql "delete from private.invite_failures" >/dev/null
trap 'sql "delete from private.invite_failures; drop trigger if exists smoke_verify on private.code_sends; drop function if exists private.smoke_verify()" >/dev/null 2>&1' EXIT

CODE=$(sql "select private.issue_invite('Robin', now() + interval '1 hour')")
DASHED=$(echo "${CODE:0:5}-${CODE:5}" | tr '[:upper:]' '[:lower:]')
EMAIL="smoke$(date +%s)$RANDOM@example.test"
R=/functions/v1/redeem-invite

expect "an unknown code is refused" '"invalid_invite"' \
  "$(post $R "$KEY" '{"action":"check","code":"ZZZZZ99999"}')"
expect "a valid code is accepted with a dash and in lower case" '"valid"' \
  "$(post $R "$KEY" '{"action":"check","code":"%s"}' "$DASHED")"
expect "start refuses an unknown code" '"invalid_invite"' \
  "$(post $R "$KEY" '{"action":"start","code":"ZZZZZ99999","email":"%s"}' "$EMAIL")"
expect "start sends the new email an invite code" '"email":"sent"' \
  "$(post $R "$KEY" '{"action":"start","code":"%s","email":"%s"}' "$CODE" "$EMAIL")"
expect "the new user stays unconfirmed until the code is entered" '1' \
  "$(sql "select count(*) from auth.users where email = '$EMAIL' and email_confirmed_at is null")"
sleep 1
expect "exactly one email was sent" '1' "$(email_count "$EMAIL")"
expect "a repeat start within a minute sends nothing new" '"email":"recently_sent"' \
  "$(post $R "$KEY" '{"action":"start","code":"%s","email":"%s"}' "$CODE" "$EMAIL")"
sleep 1
expect "still exactly one email" '1' "$(email_count "$EMAIL")"
expect "Auth never signs up an unknown email" 'Signups not allowed' \
  "$(post /auth/v1/otp "$KEY" '{"email":"nobody-smoke@example.test","create_user":true}')"
expect "Auth won't send a sign-in code to an unverified email" 'signup_disabled' \
  "$(post /auth/v1/otp "$KEY" '{"email":"%s","create_user":false}' "$EMAIL")"
OTP=$(latest_otp "$EMAIL")
expect "a wrong code is refused" 'otp_expired' \
  "$(post /auth/v1/verify "$KEY" '{"email":"%s","token":"000000","type":"email"}' "$EMAIL")"
TOKEN=$(post /auth/v1/verify "$KEY" '{"email":"%s","token":"%s","type":"email"}' "$EMAIL" "$OTP" \
  | python3 -c 'import sys,json;print(json.load(sys.stdin)["access_token"])')
expect "entering the code confirms the email" '1' \
  "$(sql "select count(*) from auth.users where email = '$EMAIL' and email_confirmed_at is not null")"
expect "start for a confirmed email leaves the normal sign-in code to the app" '"email":"client"' \
  "$(post $R "$KEY" '{"action":"start","code":"%s","email":"%s"}' "$CODE" "$EMAIL")"
CODE4=$(sql "select private.issue_invite('Mo', now() + interval '1 hour')")
TYPO="typo$(date +%s)$RANDOM@example.test"
post $R "$KEY" '{"action":"start","code":"%s","email":"%s"}' "$CODE4" "$TYPO" >/dev/null
expect "a typo corrected to a verified address uses the normal sign-in code" '"email":"client"' \
  "$(post $R "$KEY" '{"action":"start","code":"%s","email":"%s"}' "$CODE4" "$EMAIL")"
expect "and leaves no unverified account for the typo" '0' "$(sql "select count(*) from auth.users where email = '$TYPO'")"
sql "delete from public.cohort_invites where code = '$CODE4'" >/dev/null
# An address verified in the moment between our check and Auth's: a temporary local trigger plays
# the race. Auth then answers email_exists, sends nothing, and the hashed address must go at once.
CODE5=$(sql "select private.issue_invite('Mo', now() + interval '1 hour')")
RACE="race$(date +%s)$RANDOM@example.test"
sql "insert into auth.users (instance_id, id, email, aud, role, confirmation_token, recovery_token, email_change_token_new, email_change, created_at, updated_at) values ('00000000-0000-0000-0000-000000000000', gen_random_uuid(), '$RACE', 'authenticated', 'authenticated', '', '', '', '', now(), now());
create function private.smoke_verify() returns trigger language plpgsql security definer set search_path = '' as \$f\$ begin update auth.users set email_confirmed_at = now() where private.email_hash(email) = new.email_hash; return new; end \$f\$;
create trigger smoke_verify after insert on private.code_sends for each row execute function private.smoke_verify();" >/dev/null
expect "an address verified during the send uses the normal sign-in code" '"email":"client"' \
  "$(post $R "$KEY" '{"action":"start","code":"%s","email":"%s"}' "$CODE5" "$RACE")"
sql "drop trigger if exists smoke_verify on private.code_sends; drop function if exists private.smoke_verify()" >/dev/null
expect "and its hash is not kept" '0' \
  "$(sql "select (select count(*) from private.code_sends where email_hash = private.email_hash('$RACE')) + (select count(*) from private.pending_signups where email_hash = private.email_hash('$RACE'))")"
sql "delete from auth.users where email = '$RACE'; delete from public.cohort_invites where code = '$CODE5'" >/dev/null

expect "and Auth sends it" '{}' \
  "$(post /auth/v1/otp "$KEY" '{"email":"%s","create_user":false}' "$EMAIL")"

expect "no profile before redemption" '[]' "$(get '/rest/v1/profiles?select=id' "$TOKEN")"
expect "preview needs a session" '"unauthorized"' \
  "$(post $R "$KEY" '{"action":"preview","code":"%s"}' "$CODE")"
expect "preview shows the invite's name" '"display_name":"Robin"' \
  "$(post $R "$TOKEN" '{"action":"preview","code":"%s"}' "$CODE")"
expect "complete needs a session" '"unauthorized"' \
  "$(post $R "$KEY" '{"action":"complete","code":"%s","app_version":"1.0.0","platform":"ios"}' "$CODE")"
expect "complete refuses an unknown build" '"invalid_client"' \
  "$(post $R "$TOKEN" '{"action":"complete","code":"%s","app_version":"0.0.1","platform":"ios"}' "$CODE")"
expect "complete redeems the invite" '"redeemed"' \
  "$(post $R "$TOKEN" '{"action":"complete","code":"%s","app_version":"1.0.0","platform":"ios"}' "$CODE")"
expect "complete again says already_member" '"already_member"' \
  "$(post $R "$TOKEN" '{"action":"complete","code":"%s","app_version":"1.0.0","platform":"ios"}' "$CODE")"
expect "the member reads their profile" '"display_name":"Robin"' \
  "$(get '/rest/v1/profiles?select=display_name' "$TOKEN")"
expect "signed out reads no profiles" 'permission denied' "$(get '/rest/v1/profiles?select=id' "$KEY")"
expect "a member cannot read invites" 'permission denied' \
  "$(get '/rest/v1/cohort_invites?select=code' "$TOKEN")"
expect "a member cannot call redeem_invite directly" 'permission denied' \
  "$(post /rest/v1/rpc/redeem_invite "$TOKEN" \
     '{"p_user_id":"00000000-0000-0000-0000-000000000000","p_code":"x","p_app_version":"1.0.0","p_platform":"ios"}')"
expect "the used code is refused" '"invalid_invite"' \
  "$(post $R "$KEY" '{"action":"check","code":"%s"}' "$CODE")"
expect "one sign_up is queued" '1' \
  "$(sql "select count(*) from public.analytics_delivery a join auth.users u on u.id = a.actor_id
          where u.email = '$EMAIL' and a.event = 'sign_up'")"

expect "delete-account needs a session" '"unauthorized"' "$(post /functions/v1/delete-account "$KEY" '{}')"
expect "delete-account deletes" '"deleted"' "$(post /functions/v1/delete-account "$TOKEN" '{}')"
expect "the old token reads nothing" '[]' "$(get '/rest/v1/profiles?select=id' "$TOKEN")"
expect "the Auth user is gone" '0' "$(sql "select count(*) from auth.users where email = '$EMAIL'")"
expect "a retry with the old token is confirmed as deleted, not refused" '"deleted"' \
  "$(post /functions/v1/delete-account "$TOKEN" '{}')"

expect "the used invite is gone" '0' "$(sql "select count(*) from public.cohort_invites where code = '$CODE'")"
expect "signing in again finds no account" 'otp_disabled' \
  "$(post /auth/v1/otp "$KEY" '{"email":"%s","create_user":false}' "$EMAIL")"

# One invite holds one unconfirmed user (Codex finding 4) ------------------------------------
sql "delete from private.invite_failures" >/dev/null
CODE3=$(sql "select private.issue_invite('Lee', now() + interval '1 hour')")
EMAIL_A="smokea$(date +%s)$RANDOM@example.test"
EMAIL_B="smokeb$(date +%s)$RANDOM@example.test"
post $R "$KEY" '{"action":"start","code":"%s","email":"%s"}' "$CODE3" "$EMAIL_A" >/dev/null
expect "switching to another email sends that email a code" '"email":"sent"' \
  "$(post $R "$KEY" '{"action":"start","code":"%s","email":"%s"}' "$CODE3" "$EMAIL_B")"
expect "the first, unverified user is removed" '0' "$(sql "select count(*) from auth.users where email = '$EMAIL_A'")"
expect "switching email counts as one failed attempt" '1' "$(sql "select count(*) from private.invite_failures")"
sleep 1
TOKEN_B=$(post /auth/v1/verify "$KEY" '{"email":"%s","token":"%s","type":"email"}' "$EMAIL_B" "$(latest_otp "$EMAIL_B")" \
  | python3 -c 'import sys,json;print(json.load(sys.stdin)["access_token"])')

# Overlapping starts through the real function and Auth (Codex re-review, finding 4) ---------
OUT=$(mktemp -d)
overlap() { # CODE EMAIL...: starts all of them at the same moment and waits
  local code=$1 email n=0
  shift
  for email in "$@"; do
    n=$((n + 1))
    post $R "$KEY" '{"action":"start","code":"%s","email":"%s"}' "$code" "$email" > "$OUT/$n" &
  done
  wait
}
CODE5=$(sql "select private.issue_invite('Bo', now() + interval '1 hour')")
SAME="same$(date +%s)$RANDOM@example.test"
overlap "$CODE5" "$SAME" "$SAME" "$SAME" "$SAME"
sleep 1
expect "four overlapping starts for one address send one email" '1' "$(email_count "$SAME")"
expect "only one of them reports sending it" '1' "$(cat "$OUT"/* | grep -o '"email":"sent"' | wc -l | tr -d ' ')"
expect "and there is one unverified account" '1' "$(sql "select count(*) from auth.users where email = '$SAME'")"
CODE6=$(sql "select private.issue_invite('Cy', now() + interval '1 hour')")
S="$(date +%s)$RANDOM"
overlap "$CODE6" "p$S@example.test" "q$S@example.test" "r$S@example.test"
expect "three overlapping addresses on one invite leave one unverified account" '1' \
  "$(sql "select count(*) from auth.users where email like '_$S@example.test'")"
expect "and it is the one pending on the invite" '1' \
  "$(sql "select count(*) from private.pending_signups s join auth.users u on private.email_hash(u.email) = s.email_hash where s.code = '$CODE6'")"
sql "delete from auth.users where email like '%$S@example.test' or email = '$SAME'" >/dev/null
sql "delete from public.cohort_invites where code in ('$CODE5', '$CODE6')" >/dev/null
rm -rf "$OUT"

# A deletion whose Auth removal failed after the freeze (Codex findings 2 and 3) -------------
sql "select public.begin_account_deletion(id) from auth.users where email = '$EMAIL_B'" >/dev/null
expect "the freeze revokes the session" 'session_not_found' "$(get /auth/v1/user "$TOKEN_B")"
expect_not "a frozen account's preview reveals no name" 'Lee' \
  "$(post $R "$TOKEN_B" '{"action":"preview","code":"%s"}' "$CODE3")"
expect "the app can finish the deletion with its old token" '"deleted"' \
  "$(post /functions/v1/delete-account "$TOKEN_B" '{}')"
expect "the stalled account is gone" '0' "$(sql "select count(*) from auth.users where email = '$EMAIL_B'")"
FORGED=$(python3 - <<'PY'
import base64, hashlib, hmac, json, time, uuid
b = lambda d: base64.urlsafe_b64encode(json.dumps(d).encode()).rstrip(b'=').decode()
head = b({"alg": "HS256", "typ": "JWT"})
body = b({"sub": str(uuid.uuid4()), "role": "authenticated", "aud": "authenticated", "exp": int(time.time()) + 3600})
sig = base64.urlsafe_b64encode(hmac.new(b'not-the-project-secret-not-the-project-secret', f"{head}.{body}".encode(), hashlib.sha256).digest()).rstrip(b'=').decode()
print(f"{head}.{body}.{sig}")
PY
)
expect "the gateway refuses a forged token before delete-account runs" '401' \
  "$(curl -s -o /dev/null -w '%{http_code}' -X POST "$FN/delete-account" -H "apikey: $KEY" \
     -H "Authorization: Bearer $FORGED" -H 'Content-Type: application/json' -d '{}')"
sql "delete from public.cohort_invites where code = '$CODE3'" >/dev/null

# Rate limit: 30 failed guesses per client per 15 minutes -----------------------------------
sql "delete from private.invite_failures" >/dev/null
CODE2=$(sql "select private.issue_invite('Kim', now() + interval '1 hour')")
# 29 failed guesses, then the 30th is still answered and the next is limited.
for n in $(seq 10 38); do
  post $R "$KEY" '{"action":"check","code":"ZZZZZ999%s"}' "$n" >/dev/null
done
expect "the 30th failed guess is still answered, not limited" '"invalid_invite"' \
  "$(post $R "$KEY" '{"action":"check","code":"ZZZZZ99939"}')"

CHECK2=$(printf '{"action":"check","code":"%s"}' "$CODE2")
expect "the next check is refused with 429" '429' \
  "$(curl -s -o /dev/null -w '%{http_code}' -X POST "$URL$R" -H 'Content-Type: application/json' -d "$CHECK2")"
expect "a valid code is refused while limited" '"rate_limited"' \
  "$(post $R "$KEY" '{"action":"check","code":"%s"}' "$CODE2")"
expect "a forged X-Forwarded-For doesn't get round the limit" '"rate_limited"' \
  "$(curl -s -X POST "$URL$R" -H 'X-Forwarded-For: 203.0.113.9' -H 'Content-Type: application/json' -d "$CHECK2")"
expect "start is limited too" '"rate_limited"' \
  "$(post $R "$KEY" '{"action":"start","code":"%s","email":"x@example.test"}' "$CODE2")"
expect "only hashed client keys are stored" '0' \
  "$(sql "select count(*) from private.invite_failures where client_key !~ '^[0-9a-f]{64}$' or client_key like '%192.168%'")"
sql "delete from public.cohort_invites where code = '$CODE2'" >/dev/null

if [[ $FAILURES -gt 0 ]]; then
  echo "$FAILURES failed"
  exit 1
fi
echo "all passed"
