#!/bin/sh
# The check of deploy/smoke.sh against the hub in Compose, then what only Compose
# has: the engine answers through the stand-in provider, a provider timeout keeps
# the maximum counted, and the engine holds no secret of the database or provider.
set -eu
cd "$(dirname "$0")"
. ./.env
KUMOREN_URL=http://127.0.0.1:4000
export KUMOREN_TOKEN KUMOREN_URL
../smoke.sh

fail() { echo "$1" >&2; exit 1; }
# Sends a question to a new session and prints it when its turn has ended.
ask() {
  curl -fsS "$KUMOREN_URL/api/v1/sessions/$1/messages" -o /dev/null \
    -H "authorization: Bearer $KUMOREN_TOKEN" -H "idempotency-key: first" \
    -H "content-type: application/json" -d '{"text":"Compare the reports"}'
  for _ in $(seq 60); do
    session="$(curl -fsS "$KUMOREN_URL/api/v1/sessions/$1" \
      -H "authorization: Bearer $KUMOREN_TOKEN")"
    case "$session" in
      *'"state":"running"'*) sleep 1 ;;
      *) echo "$session"; return ;;
    esac
  done
  fail "still running: $session"
}

answered="$(ask "answer-$(date +%s)")"
case "$answered" in
  *'"state":"done"'*'/rows/0/returns'*) ;;
  *) fail "no answer: $answered" ;;
esac
echo "$answered" | grep -q '"settled_micro":220,"held_micro":0' || fail "cost: $answered"
echo "ok: the engine answered"

admin() { docker compose exec -T provider curl -fsS "$@" >/dev/null; }
trap 'admin -X POST http://127.0.0.1:8080/__admin/mappings/reset' EXIT
# Later than KUMOREN_MODEL_TIMEOUT_SECONDS.
admin -X POST http://127.0.0.1:8080/__admin/mappings -d '{"priority":1,
  "request":{"method":"POST","urlPath":"/v1/chat/completions"},
  "response":{"status":200,"fixedDelayMilliseconds":'$((KUMOREN_MODEL_TIMEOUT_SECONDS * 1000 + 5000))'}}'
late="$(ask "timeout-$(date +%s)")"
echo "$late" | grep -q '"state":"failed","code":"model_unavailable"' || fail "timeout: $late"
echo "$late" | grep -q '"settled_micro":0,"held_micro":[1-9]' || fail "held: $late"
echo "ok: a provider timeout keeps the maximum counted"

environment="$(docker compose exec -T engine env)"
case "$environment" in
  *KUMOREN_HUB_URL=*) ;;
  *) fail "no environment of the engine" ;;
esac
if echo "$environment" | grep -E '^(DATABASE_URL|POSTGRES_PASSWORD|KUMOREN_MODEL_KEY)=' >/dev/null; then
  fail "the engine holds a secret"
fi
if docker compose exec -T engine nslookup postgres >/dev/null 2>&1; then
  fail "the engine reaches the database"
fi
echo "ok: the engine has no database and no provider key"
echo "compose smoke: ok"
