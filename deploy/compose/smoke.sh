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
# A program that hears of its turn. It refuses the first message, so the queue of
# the hub brings a second one.
hears() { # state, next state, status
  admin -X POST http://127.0.0.1:8080/__admin/mappings -d '{"priority":1,
    "scenarioName":"program","requiredScenarioState":"'"$1"'","newScenarioState":"'"$2"'",
    "request":{"method":"POST","urlPath":"/heard"},"response":{"status":'"$3"'}}'
}
hears Started up 503
hears up up 204
keys="$KUMOREN_URL/api/v1/keys"
key="$(curl -fsS "$keys" -H "authorization: Bearer $KUMOREN_TOKEN" \
  -H "idempotency-key: key-$(date +%s)" -H "content-type: application/json" \
  -d '{"name":"Smoke","days":1,"limit_micro":1000000}')" || fail "no key was made"
key_id="$(echo "$key" | sed -n 's/.*"id":"\([^"]*\)".*/\1/p')"
key="$(echo "$key" | sed -n 's/.*"secret":"\([^"]*\)".*/\1/p')"
curl -fsS -X PUT "$keys/$key_id/notifications" -o /dev/null \
  -H "authorization: Bearer $KUMOREN_TOKEN" -H "content-type: application/json" \
  -d '{"url":"http://provider:8080/heard"}' || fail "no address was set"
curl -fsS "$KUMOREN_URL/api/v1/sessions/heard/messages" -o /dev/null \
  -H "authorization: Bearer $key" -H "idempotency-key: first" \
  -H "content-type: application/json" -d '{"text":"Compare the reports"}' ||
  fail "the question of the program was not accepted"
for _ in $(seq 90); do
  heard="$(curl -fsS "$keys/$key_id/notifications" -H "authorization: Bearer $key")"
  case "$heard" in
    *'"delivery":"delivered"'*) break ;;
  esac
  sleep 1
done
case "$heard" in
  *'"type":"turn.done"'*'"conversation":"heard"'*'"delivery":"delivered"'*) ;;
  *) fail "the program heard nothing: $heard" ;;
esac
messages="$(docker compose exec -T provider curl -fsS -X POST \
  http://127.0.0.1:8080/__admin/requests/count -H 'content-type: application/json' \
  -d '{"method":"POST","urlPath":"/heard","headers":{
    "webhook-id":{"equalTo":"'"$key_id"'-1"},"webhook-signature":{"matches":"v1,.+"}}}')"
echo "$messages" | grep -Eq '"count"[[:space:]]*:[[:space:]]*2' || fail "not two messages: $messages"
curl -fsS -X DELETE "$keys/$key_id" -H "authorization: Bearer $KUMOREN_TOKEN" ||
  fail "the key was not revoked"
admin -X POST http://127.0.0.1:8080/__admin/mappings/reset
echo "ok: a program heard of its turn, at the second try"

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

# A person stops a turn while the provider works on its first model request.
# About 8 s, below KUMOREN_MODEL_TIMEOUT_SECONDS, only on that request.
read_session() {
  curl -fsS --max-time 10 "$KUMOREN_URL/api/v1/sessions/$1" \
    -H "authorization: Bearer $KUMOREN_TOKEN"
}
send_question() {
  curl -fsS --max-time 10 "$KUMOREN_URL/api/v1/sessions/$1/messages" -o /dev/null \
    -H "authorization: Bearer $KUMOREN_TOKEN" -H "idempotency-key: $2" \
    -H "content-type: application/json" -d '{"text":"Compare the reports"}'
}
stop_turn() {
  curl -fsS --max-time 10 -X POST \
    "$KUMOREN_URL/api/v1/sessions/$1/turns/$2/stop" \
    -H "authorization: Bearer $KUMOREN_TOKEN"
}
first_turn_id() { printf '%s' "$1" | sed -n 's/.*"turn_id":"\([^"]*\)".*/\1/p'; }
# Reads the session $1 until it has the text $2, at most $3 times, and prints it.
wait_for() {
  for _ in $(seq "$3"); do
    session="$(read_session "$1")" || fail "session $1 could not be read"
    case "$session" in
      *"$2"*) echo "$session"; return ;;
    esac
    sleep 1
  done
  fail "no $2 in time: $session"
}
slow="$(sed \
  -e 's/"priority": 5,/"priority": 1, "scenarioName": "stopped-first", "requiredScenarioState": "Started", "newScenarioState": "after-first",/' \
  -e 's/"status": 200,/"status": 200, "fixedDelayMilliseconds": 8000,/' \
  "$normal")"
admin -X POST http://127.0.0.1:8080/__admin/mappings -d "$slow"
stop_session="stopped-$(date +%s)"
before="$(provider_calls)"
send_question "$stop_session" first || fail "the question was not accepted"
for _ in $(seq 30); do
  seen="$(provider_calls)"
  [ "$seen" -gt "$before" ] && break
  sleep 1
done
[ "$seen" -gt "$before" ] || fail "the provider got no request of the stopped turn"
stopped="$(read_session "$stop_session")"
turn_id="$(first_turn_id "$stopped")"
[ -n "$turn_id" ] || fail "the stopped turn has no turn id: $stopped"
reply="$(stop_turn "$stop_session" "$turn_id")" || fail "stop was refused"
[ "$reply" = '{"state":"stopping"}' ] || fail "stop of a held turn: $reply"
wait_for "$stop_session" '"state":"stopped"' 15 >/dev/null
stopped="$(wait_for "$stop_session" '"settled_micro":110,"held_micro":0' 20)"
case "$stopped" in
  *'"answer"'*) fail "an answer after stop: $stopped" ;;
esac
after="$(provider_calls)"
[ "$((after - before))" -eq 1 ] ||
  fail "provider calls of the stopped turn: $((after - before))"
reply="$(stop_turn "$stop_session" "$turn_id")" || fail "the second stop was refused"
[ "$reply" = '{"state":"stopped"}' ] || fail "the second stop: $reply"
# The stream of an ended turn closes by itself, before the limit of curl.
events="$(curl -fsS --max-time 10 "$KUMOREN_URL/api/v1/turns/$turn_id/events" \
  -H "authorization: Bearer $KUMOREN_TOKEN")" ||
  fail "the events of the stopped turn did not end"
echo "$events" | grep -q 'turn\.stopped' || fail "no event of the stop: $events"
send_question "$stop_session" second || fail "the next question was not accepted"
wait_for "$stop_session" '"state":"done"' 60 >/dev/null
admin -X POST http://127.0.0.1:8080/__admin/mappings/reset
echo "ok: a stopped turn has no answer, and the engine goes on"

# The hub is killed while the provider works on a model request, so no reply
# reaches the engine. It repeats the call; once the send is older than the
# provider timeout allows, the hub sends again under its own reservation, and
# the first one stays counted at its maximum.
slow="$(sed \
  -e 's/"priority": 5,/"priority": 1, "scenarioName": "killed-hub-first", "requiredScenarioState": "Started", "newScenarioState": "after-first",/' \
  -e 's/"status": 200,/"status": 200, "fixedDelayMilliseconds": 6000,/' \
  "$normal")"
admin -X POST http://127.0.0.1:8080/__admin/mappings -d "$slow"
hub_session="killed-hub-$(date +%s)"
before="$(provider_calls)"
send_question "$hub_session" first || fail "the question was not accepted"
for _ in $(seq 30); do
  seen="$(provider_calls)"
  [ "$seen" -gt "$before" ] && break
  sleep 1
done
[ "$seen" -gt "$before" ] || fail "the provider got no request before the kill"
docker compose kill hub
docker compose start hub
for _ in $(seq 60); do
  read_session "$hub_session" >/dev/null 2>&1 && break
  sleep 1
done
# The repeat waits for KUMOREN_MODEL_TIMEOUT_SECONDS and 6 s more.
orphaned="$(wait_for "$hub_session" '"state":"done"' \
  "$((KUMOREN_MODEL_TIMEOUT_SECONDS + 70))")"
echo "$orphaned" | grep -q '"settled_micro":220,"held_micro":[1-9]' ||
  fail "the cost of the turn of a killed hub: $orphaned"
answer_count="$(printf '%s' "$orphaned" | grep -o '"answer":' | wc -l | tr -d ' ')"
[ "$answer_count" -eq 1 ] || fail "not one answer after a killed hub: $orphaned"
after="$(provider_calls)"
# Two requests of a whole turn, and the lost one.
[ "$((after - before))" -eq 3 ] ||
  fail "provider calls of the turn of a killed hub: $((after - before))"
admin -X POST http://127.0.0.1:8080/__admin/mappings/reset
echo "ok: a turn survives the death of the hub during a model request"

# A reader whose connection breaks reads the events again, from the start and
# from a cursor. Reading repeats no model request and no charge.
slow="$(sed \
  -e 's/"priority": 5,/"priority": 1, "scenarioName": "cut-stream", "requiredScenarioState": "Started", "newScenarioState": "after-first",/' \
  -e 's/"status": 200,/"status": 200, "fixedDelayMilliseconds": 6000,/' \
  "$normal")"
admin -X POST http://127.0.0.1:8080/__admin/mappings -d "$slow"
cut_session="cut-$(date +%s)"
before="$(provider_calls)"
send_question "$cut_session" first || fail "the question was not accepted"
turn_id="$(first_turn_id "$(read_session "$cut_session")")"
[ -n "$turn_id" ] || fail "the turn of the cut stream has no turn id"
events() { # [curl options]
  curl -fsS -N "$KUMOREN_URL/api/v1/turns/$turn_id/events" \
    -H "authorization: Bearer $KUMOREN_TOKEN" "$@"
}
# The first model request is slower than this reader waits.
cut_code=0
cut="$(events --max-time 2)" || cut_code=$?
# 28 is the time limit of curl: the stream was open when the reader left.
[ "$cut_code" -eq 28 ] || fail "the stream was not cut: curl $cut_code: $cut"
wait_for "$cut_session" '"state":"done"' 60 >/dev/null
whole="$(events --max-time 10)" || fail "the events did not end"
rest="$(events --max-time 10 -H 'last-event-id: 1')" ||
  fail "the events from a cursor did not end"
[ "$(printf '%s\n' "$whole" | grep -c '^id: ')" -gt 1 ] || fail "too few events: $whole"
[ "$(printf '%s\n' "$rest" | grep '^id: ')" = "$(printf '%s\n' "$whole" | grep '^id: ' | sed 1d)" ] ||
  fail "the cursor did not continue after the first event: $rest"
read_again="$(read_session "$cut_session")"
echo "$read_again" | grep -q '"settled_micro":220,"held_micro":0' ||
  fail "the cost after reading again: $read_again"
[ "$(($(provider_calls) - before))" -eq 2 ] ||
  fail "reading again called the provider: $(($(provider_calls) - before))"
admin -X POST http://127.0.0.1:8080/__admin/mappings/reset
echo "ok: a cut stream is read again and repeats nothing"

docker compose stop engine
idle_session="idle-$(date +%s)"
send_question "$idle_session" first || fail "the question was not accepted"
turn_id="$(first_turn_id "$(read_session "$idle_session")")"
[ -n "$turn_id" ] || fail "the waiting turn has no turn id"
reply="$(stop_turn "$idle_session" "$turn_id")" || fail "stop was refused"
[ "$reply" = '{"state":"stopped"}' ] || fail "stop without an engine: $reply"
docker compose start engine
echo "ok: a turn that no engine holds stops at once"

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

# The gateway to MCP servers: it takes nothing without a turn token, learns of a
# server from the catalog, and only the hub reaches it.
server() { docker compose exec -T hub /app/entrypoint.sh run server "$@"; }
gateway() { # path
  docker compose exec -T hub wget -S -O /dev/null --header 'mcp-method: tools/call' \
    --header 'content-type: application/json' --post-data '{}' \
    "http://mcp-gateway:3000$1" 2>&1 || true
}
refused="$(gateway /mcp)"
echo "$refused" | grep -q 'HTTP/1.1 401' || fail "a call without a token: $refused"
loads() { docker compose logs --no-log-prefix mcp-gateway | grep -c 'loaded config from' || true; }
before="$(loads)"
published="$(echo '{"url":"http://smoke.invalid/mcp","protocol":"2026-07-28",
  "description":"Smoke","tools":[{"name":"find","description":"Finds",
  "input_schema":{},"output_schema":{"type":"string"},"mode":"allow"}]}' |
  server publish local company smoke /dev/stdin)" || fail "no server was published"
case "$published" in
  *"smoke has "*) ;;
  *) fail "published: $published" ;;
esac
# An earlier run switched it off.
server on local company smoke >/dev/null || fail "the server was not switched on"
echo "key" | server key local company smoke x-key /dev/stdin >/dev/null ||
  fail "the key was not kept"
known=0
for _ in $(seq 20); do
  if docker compose exec -T hub grep -q smoke.invalid /gateway/config.json &&
    [ "$(loads)" -gt "$before" ]; then
    known=1
    break
  fi
  sleep 1
done
[ "$known" -eq 1 ] || fail "the gateway does not read of a new server"
server off local company smoke >/dev/null || fail "the server was not switched off"
if docker compose exec -T engine nslookup mcp-gateway >/dev/null 2>&1; then
  fail "the engine reaches the gateway"
fi
echo "ok: the gateway reads the servers of the catalog and takes no call without a token"
echo "compose smoke: ok"
