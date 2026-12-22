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

get() { # PATH TOKEN
  curl -s "$URL$1" -H "apikey: $KEY" -H "Authorization: Bearer $2"
}

sql() { docker exec "$DB" psql -U postgres -Atc "$1"; }

latest_otp() { # EMAIL
  local id
  id=$(curl -s "$MAILPIT/api/v1/search?query=to:$1" \
    | python3 -c 'import sys,json;print(json.load(sys.stdin)["messages"][0]["ID"])')
  curl -s "$MAILPIT/api/v1/message/$id" \
    | python3 -c 'import sys,json,re;print(re.search(r"\b\d{6}\b",json.load(sys.stdin)["Text"]).group(0))'
}

# Locally every caller shares one gateway address, so start and end with a clean rate limit.
sql "delete from private.invite_failures" >/dev/null
trap 'sql "delete from private.invite_failures" >/dev/null' EXIT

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
expect "start registers the email" '"started"' \
  "$(post $R "$KEY" '{"action":"start","code":"%s","email":"%s"}' "$CODE" "$EMAIL")"
expect "start is idempotent" '"started"' \
  "$(post $R "$KEY" '{"action":"start","code":"%s","email":"%s"}' "$CODE" "$EMAIL")"
expect "Auth never signs up an unknown email" 'Signups not allowed' \
  "$(post /auth/v1/otp "$KEY" '{"email":"nobody-smoke@example.test","create_user":true}')"
expect "Auth sends a code to the registered email" '{}' \
  "$(post /auth/v1/otp "$KEY" '{"email":"%s","create_user":false}' "$EMAIL")"
sleep 1
OTP=$(latest_otp "$EMAIL")
expect "a wrong code is refused" 'otp_expired' \
  "$(post /auth/v1/verify "$KEY" '{"email":"%s","token":"000000","type":"email"}' "$EMAIL")"
TOKEN=$(post /auth/v1/verify "$KEY" '{"email":"%s","token":"%s","type":"email"}' "$EMAIL" "$OTP" \
  | python3 -c 'import sys,json;print(json.load(sys.stdin)["access_token"])')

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
expect "the used invite is gone" '0' "$(sql "select count(*) from public.cohort_invites where code = '$CODE'")"
expect "signing in again finds no account" 'otp_disabled' \
  "$(post /auth/v1/otp "$KEY" '{"email":"%s","create_user":false}' "$EMAIL")"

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
