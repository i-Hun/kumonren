#!/bin/sh
# The check of deploy/smoke.sh against the hub in Compose, then what only Compose
# has: the engine answers through the stand-in provider, a provider timeout keeps
# the maximum counted, and the engine holds no secret of the database or provider.
set -eu
cd "$(dirname "$0")"
. ./.env
KUMONREN_URL=http://127.0.0.1:4000
export KUMONREN_TOKEN KUMONREN_URL
../smoke.sh

. ./stand.sh
# Sends a question to a new session and prints it when its turn has ended,
# within $2 seconds, 60 unless given.
ask() {
  curl -fsS "$KUMONREN_URL/api/v1/sessions/$1/messages" -o /dev/null \
    -H "authorization: Bearer $KUMONREN_TOKEN" -H "idempotency-key: first" \
    -H "content-type: application/json" -d '{"text":"Compare the reports"}'
  for _ in $(seq "${2:-60}"); do
    session="$(curl -fsS "$KUMONREN_URL/api/v1/sessions/$1" \
      -H "authorization: Bearer $KUMONREN_TOKEN")"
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

trap 'admin -X POST http://127.0.0.1:8080/__admin/mappings/reset' EXIT

# A program that hears of its turn. It refuses the first message, so the queue of
# the hub brings a second one.
hears() { # state, next state, status
  admin -X POST http://127.0.0.1:8080/__admin/mappings -d '{"priority":1,
    "scenarioName":"program","requiredScenarioState":"'"$1"'","newScenarioState":"'"$2"'",
    "request":{"method":"POST","urlPath":"/heard"},"response":{"status":'"$3"'}}'
}
hears Started up 503
hears up up 204
keys="$KUMONREN_URL/api/v1/keys"
key="$(curl -fsS "$keys" -H "authorization: Bearer $KUMONREN_TOKEN" \
  -H "idempotency-key: key-$(date +%s)" -H "content-type: application/json" \
  -d '{"name":"Smoke","days":1,"limit_micro":1000000}')" || fail "no key was made"
key_id="$(echo "$key" | sed -n 's/.*"id":"\([^"]*\)".*/\1/p')"
key="$(echo "$key" | sed -n 's/.*"secret":"\([^"]*\)".*/\1/p')"
curl -fsS -X PUT "$keys/$key_id/notifications" -o /dev/null \
  -H "authorization: Bearer $KUMONREN_TOKEN" -H "content-type: application/json" \
  -d '{"url":"http://provider:8080/heard"}' || fail "no address was set"
curl -fsS "$KUMONREN_URL/api/v1/sessions/heard/messages" -o /dev/null \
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
curl -fsS -X DELETE "$keys/$key_id" -H "authorization: Bearer $KUMONREN_TOKEN" ||
  fail "the key was not revoked"
admin -X POST http://127.0.0.1:8080/__admin/mappings/reset
echo "ok: a program heard of its turn, at the second try"

# Another assistant gives work over MCP, with the official client.
../../test/scenarios/mcp_server/run.py

# A person stops a turn while the provider works on its first model request.
# About 8 s, below KUMONREN_MODEL_TIMEOUT_SECONDS, only on that request.
read_session() {
  curl -fsS --max-time 10 "$KUMONREN_URL/api/v1/sessions/$1" \
    -H "authorization: Bearer $KUMONREN_TOKEN"
}
send_question() {
  curl -fsS --max-time 10 "$KUMONREN_URL/api/v1/sessions/$1/messages" -o /dev/null \
    -H "authorization: Bearer $KUMONREN_TOKEN" -H "idempotency-key: $2" \
    -H "content-type: application/json" -d '{"text":"Compare the reports"}'
}
stop_turn() {
  curl -fsS --max-time 10 -X POST \
    "$KUMONREN_URL/api/v1/sessions/$1/turns/$2/stop" \
    -H "authorization: Bearer $KUMONREN_TOKEN"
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
slow_first_answer stopped-first 8000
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
events="$(curl -fsS --max-time 10 "$KUMONREN_URL/api/v1/turns/$turn_id/events" \
  -H "authorization: Bearer $KUMONREN_TOKEN")" ||
  fail "the events of the stopped turn did not end"
echo "$events" | grep -q 'turn\.stopped' || fail "no event of the stop: $events"
send_question "$stop_session" second || fail "the next question was not accepted"
wait_for "$stop_session" '"state":"done"' 60 >/dev/null
admin -X POST http://127.0.0.1:8080/__admin/mappings/reset
echo "ok: a stopped turn has no answer, and the engine goes on"

# The rest waits for the provider timeout, so the hub gets a short one.
timeout=20
restore_hub() {
  admin -X POST http://127.0.0.1:8080/__admin/mappings/reset
  docker compose up --detach --no-deps --wait hub
}
trap restore_hub EXIT
KUMONREN_MODEL_TIMEOUT_SECONDS=$timeout docker compose up --detach --no-deps --wait hub

# The hub is killed while the provider works on a model request, so no reply
# reaches the engine. It repeats the call; once the send is older than the
# provider timeout allows, the hub sends again under its own reservation, and
# the first one stays counted at its maximum.
slow_first_answer killed-hub-first 6000
hub_session="killed-hub-$(date +%s)"
before="$(provider_calls)"
send_question "$hub_session" first || fail "the question was not accepted"
for _ in $(seq 30); do
  seen="$(provider_calls)"
  [ "$seen" -gt "$before" ] && break
  sleep 1
done
[ "$seen" -gt "$before" ] || fail "the provider got no request before the kill"
# `compose start` once returned with the hub it had just killed still stopped.
hub_container="$(docker compose ps -q hub)"
docker compose kill hub
docker wait "$hub_container" >/dev/null
docker start "$hub_container" >/dev/null
for _ in $(seq 60); do
  read_session "$hub_session" >/dev/null 2>&1 && break
  sleep 1
done
# The repeat waits for the provider timeout and 6 s more.
orphaned="$(wait_for "$hub_session" '"state":"done"' \
  "$((timeout + 70))")"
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
slow_first_answer cut-stream 6000
cut_session="cut-$(date +%s)"
before="$(provider_calls)"
send_question "$cut_session" first || fail "the question was not accepted"
turn_id="$(first_turn_id "$(read_session "$cut_session")")"
[ -n "$turn_id" ] || fail "the turn of the cut stream has no turn id"
events() { # [curl options]
  curl -fsS -N "$KUMONREN_URL/api/v1/turns/$turn_id/events" \
    -H "authorization: Bearer $KUMONREN_TOKEN" "$@"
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

# Later than the provider timeout.
admin -X POST http://127.0.0.1:8080/__admin/mappings -d '{"priority":1,
  "request":{"method":"POST","urlPath":"/v1/chat/completions"},
  "response":{"status":200,"fixedDelayMilliseconds":'$((timeout * 1000 + 5000))'}}'
before="$(provider_calls)"
# Three sends, each as long as the timeout, and the pauses between them.
late="$(ask "timeout-$(date +%s)" "$((timeout * 3 + 60))")"
echo "$late" | grep -q '"state":"failed","code":"model_no_answer"' || fail "timeout: $late"
[ "$(($(provider_calls) - before))" -eq 3 ] ||
  fail "provider calls after timeouts: $(($(provider_calls) - before))"
echo "$late" | grep -q '"settled_micro":0,"held_micro":[1-9]' || fail "held: $late"
echo "ok: a provider timeout keeps the maximum counted"

environment="$(docker compose exec -T engine env)"
case "$environment" in
  *KUMONREN_HUB_URL=*) ;;
  *) fail "no environment of the engine" ;;
esac
if echo "$environment" | grep -E '^(DATABASE_URL|POSTGRES_PASSWORD|KUMONREN_MODEL_KEY)=' >/dev/null; then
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
  "key":"shared","description":"Smoke","tools":[{"name":"find","description":"Finds",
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
# The scheduled tasks run inside the hub, with its role in the database.
maintained=0
for _ in $(seq 30); do
  tasks="$(docker compose exec -T hub /app/entrypoint.sh run maintenance)"
  if echo "$tasks" | grep -q '^maintenance_' &&
    ! echo "$tasks" | grep '^maintenance_' | grep -qv ': completed,'; then
    maintained=1
    break
  fi
  sleep 2
done
[ "$maintained" -eq 1 ] || fail "maintenance did not run: $tasks"
echo "ok: the scheduled tasks ran"
echo "compose smoke: ok"

# The client for people, against this hub.
./cli-smoke.sh
