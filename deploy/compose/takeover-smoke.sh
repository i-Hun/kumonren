#!/bin/sh
# Row 8 of docs/adr/0047: after an engine dies in the middle of a step, the next
# step starts within 30 seconds with the default claim lease. And the lease is
# not too short for an engine at work: a model call may outlast it.
set -eu
cd "$(dirname "$0")"
. ./.env
KUMONREN_URL=http://127.0.0.1:4000
. ./stand.sh

# The default of the product is what is measured.
hub_environment="$(docker compose exec -T hub env)"
case "$hub_environment" in
  *KUMONREN_MODEL_URL=*) ;;
  *) fail "no environment of the hub" ;;
esac
case "$hub_environment" in
  *KUMONREN_CLAIM_SECONDS=*) fail "remove KUMONREN_CLAIM_SECONDS from .env" ;;
esac

finish() {
  admin -X POST http://127.0.0.1:8080/__admin/mappings/reset || true
}
trap finish EXIT

read_session() {
  curl -fsS --max-time 10 "$KUMONREN_URL/api/v1/sessions/$1" \
    -H "authorization: Bearer $KUMONREN_TOKEN"
}
send_question() {
  curl -fsS --max-time 10 "$KUMONREN_URL/api/v1/sessions/$1/messages" -o /dev/null \
    -H "authorization: Bearer $KUMONREN_TOKEN" -H "idempotency-key: first" \
    -H "content-type: application/json" -d '{"text":"Compare the reports"}'
}
# Waits until the provider has more than $1 requests, at most $2 seconds.
wait_for_call() {
  deadline="$(($(date +%s) + $2))"
  while :; do
    # Assigned first: in the condition of a loop a failed count would end it.
    calls="$(provider_calls)"
    [ "$calls" -le "$1" ] || return 0
    [ "$(date +%s)" -lt "$deadline" ] || fail "no model request in $2 s"
    sleep 1
  done
}
# The turn of session $1 ends with one answer, two requests to the provider since
# $2 and each of them paid once: row 2 of ADR-0047 leaves nothing held, because
# the hub lived and settled what it sent.
check_one_answer() {
  for _ in $(seq 90); do
    session="$(read_session "$1")" || fail "session $1 could not be read"
    case "$session" in
      *'"state":"running"'*) sleep 1 ;;
      *) break ;;
    esac
  done
  case "$session" in
    *'"state":"done"'*) ;;
    *) fail "the turn did not finish: $session" ;;
  esac
  echo "$session" | grep -q '"settled_micro":220,"held_micro":0' ||
    fail "cost of the turn: $session"
  [ "$(printf '%s' "$session" | grep -o '"answer":' | wc -l | tr -d ' ')" -eq 1 ] ||
    fail "not one answer: $session"
  calls="$(($(provider_calls) - $2))"
  [ "$calls" -eq 2 ] || fail "provider calls of the turn: $calls"
  turn_id="$(printf '%s' "$session" | sed -n 's/.*"turn_id":"\([^"]*\)".*/\1/p')"
  [ -n "$turn_id" ] || fail "no turn id: $session"
}
# Waits for the line of the engine about the end of turn $turn_id.
engine_report() {
  for _ in $(seq 10); do
    report="$(docker compose logs --no-color engine | grep -F "turn $turn_id:" || true)"
    [ -n "$report" ] && return
    sleep 1
  done
  fail "no engine reported turn $turn_id"
}

# The model call of the step ends while no engine holds the turn: the engine that
# takes it over gets the saved answer and goes on to the next step, which is the
# second request to the provider.
slow_first_answer killed-first 6000
session_id="killed-$(date +%s)"
before="$(provider_calls)"
send_question "$session_id" || fail "the question was not accepted"
wait_for_call "$before" 60
killed_at="$(date +%s)"
docker compose kill engine
docker compose up --detach --no-deps --force-recreate engine
# Longer than the limit, so that a miss reports its time.
wait_for_call "$((before + 1))" 90
elapsed="$(($(date +%s) - killed_at))"
[ "$elapsed" -le 30 ] ||
  fail "the next step started $elapsed s after the engine was killed, not 30"
check_one_answer "$session_id" "$before"
engine_report
echo "ok: the next step started $elapsed s after the engine was killed"

# A model call of 25 s is longer than the default lease of 20 s. A lost claim
# would let the second worker take the turn and report it.
admin -X POST http://127.0.0.1:8080/__admin/mappings/reset
# The provider timeout of the stand is shorter than the call.
restore_hub() {
  docker compose up --detach --no-deps --wait hub
  finish
}
trap restore_hub EXIT
KUMONREN_MODEL_TIMEOUT_SECONDS=60 docker compose up --detach --no-deps --wait hub
slow_first_answer outlasts-the-lease 25000
session_id="slow-$(date +%s)"
before="$(provider_calls)"
send_question "$session_id" || fail "the question was not accepted"
wait_for_call "$before" 30
started_at="$(date +%s)"
check_one_answer "$session_id" "$before"
[ "$(($(date +%s) - started_at))" -ge 22 ] || fail "the model call was not slow"
engine_report
case "$report" in
  *"turn $turn_id: Answered"*) ;;
  *) fail "the engine at work did not answer: $report" ;;
esac
[ "$(printf '%s\n' "$report" | wc -l | tr -d ' ')" -eq 1 ] ||
  fail "the turn was taken more than once: $report"
echo "ok: an engine at work keeps its turn through a model call of 25 s"
