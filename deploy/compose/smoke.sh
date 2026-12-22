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

# The first model request of a killed engine is still in the slow stand-in
# when another engine takes the turn over. It must get the saved answer, not
# call the provider again.
provider_calls() {
  count="$(docker compose exec -T provider curl -fsS -X POST \
    http://127.0.0.1:8080/__admin/requests/count \
    -H 'content-type: application/json' \
    -d '{"method":"POST","urlPath":"/v1/chat/completions"}' |
    sed -n 's/.*"count"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p')"
  case "$count" in
    '' | *[!0-9]*) fail "no count of provider calls" ;;
  esac
  echo "$count"
}
normal=
for file in provider/*.json; do
  grep -q '"bodyPatterns"' "$file" || normal="$file"
done
[ -n "$normal" ] || fail "no normal answer for the first model request"
# About 6 s, below KUMOREN_MODEL_TIMEOUT_SECONDS, only on the first request.
slow="$(sed \
  -e 's/"priority": 5,/"priority": 1, "scenarioName": "killed-first", "requiredScenarioState": "Started", "newScenarioState": "after-first",/' \
  -e 's/"status": 200,/"status": 200, "fixedDelayMilliseconds": 6000,/' \
  "$normal")"
admin -X POST http://127.0.0.1:8080/__admin/mappings -d "$slow"
crash_session="killed-$(date +%s)"
before="$(provider_calls)"
curl -fsS "$KUMOREN_URL/api/v1/sessions/$crash_session/messages" -o /dev/null \
  -H "authorization: Bearer $KUMOREN_TOKEN" -H "idempotency-key: first" \
  -H "content-type: application/json" -d '{"text":"Compare the reports"}' &
question="$!"
for _ in $(seq 60); do
  seen="$(provider_calls)"
  [ "$seen" -gt "$before" ] && break
  sleep 1
done
seen="$(provider_calls)"
[ "$seen" -gt "$before" ] || fail "the provider got no request of the killed turn"
wait "$question" || fail "the question was not accepted"
docker compose kill engine
docker compose up --detach --no-deps --force-recreate engine
for _ in $(seq 90); do
  killed="$(curl -fsS "$KUMOREN_URL/api/v1/sessions/$crash_session" \
    -H "authorization: Bearer $KUMOREN_TOKEN")" ||
    fail "the killed turn could not be read"
  case "$killed" in
    *'"state":"running"'*) sleep 1 ;;
    *) break ;;
  esac
done
case "$killed" in
  *'"state":"done"'*) ;;
  *) fail "the killed turn did not finish: $killed" ;;
esac
echo "$killed" | grep -q '"settled_micro":220,"held_micro":0' ||
  fail "the killed turn cost: $killed"
answer_count="$(printf '%s' "$killed" | grep -o '"answer":' | wc -l | tr -d ' ')"
[ "$answer_count" -eq 1 ] || fail "not one answer of the killed turn: $killed"
after="$(provider_calls)"
[ "$((after - before))" -eq 2 ] ||
  fail "provider calls of the killed turn: $((after - before))"
turn_id="$(printf '%s' "$killed" | sed -n 's/.*"turn_id":"\([^"]*\)".*/\1/p')"
[ -n "$turn_id" ] || fail "the killed turn has no turn id: $killed"
found=0
for _ in $(seq 10); do
  if docker compose logs --no-color engine |
    grep -F "turn $turn_id:" >/dev/null; then
    found=1
    break
  fi
  sleep 1
done
[ "$found" -eq 1 ] || fail "the new engine did not report turn $turn_id"
admin -X POST http://127.0.0.1:8080/__admin/mappings/reset
echo "ok: another engine finished the turn of a killed one"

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
