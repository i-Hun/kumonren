#!/bin/sh
# The client of apps/cli, built as the applications are, against the hub in
# Compose. After up.sh.
set -eu
cd "$(dirname "$0")"
. ./.env
. ./stand.sh

docker build --quiet -f ../app.Dockerfile --build-arg APP=cli \
  -t kumonren-cli ../.. >/dev/null || fail "the client was not built"
state="$(mktemp -d)"
trap 'rm -rf "$state"; admin -X POST http://127.0.0.1:8080/__admin/mappings/reset' EXIT
# Whatever a check before this one left in the stand-in.
admin -X POST http://127.0.0.1:8080/__admin/mappings/reset
# The client as this person, with a place of its own for the sign-in.
run() {
  docker run --rm -i --network host --user "$(id -u):$(id -g)" \
    -v "$state:/state" -e HOME=/state -e KUMONREN_CONFIG=/state/client.json "$@"
}
cli() { run kumonren-cli "$@"; }
# The command that follows $1 must end with that exit code.
exits() {
  want="$1"
  shift
  code=0
  out="$("$@" 2>&1)" || code=$?
  [ "$code" -eq "$want" ] || fail "exit $code, not $want, of $*: $out"
}

exits 6 cli send nobody Hello
echo "wrong" | cli login http://127.0.0.1:4000 >/dev/null 2>&1 &&
  fail "a wrong token signed in"
echo "$KUMONREN_TOKEN" | cli login http://127.0.0.1:4000 >/dev/null ||
  fail "the client did not sign in"

session="cli-$(date +%s)"
exits 0 cli send "$session" "Compare the reports"
case "$out" in
  */rows/0/returns*) ;;
  *) fail "no answer in the terminal: $out" ;;
esac
exits 0 cli show "$session"
case "$out" in
  "> Compare the reports"*/rows/0/returns*) ;;
  *) fail "the conversation: $out" ;;
esac
exits 0 cli list
case "$out" in
  *"$session  "*"Compare the reports"*) ;;
  *) fail "the list of conversations: $out" ;;
esac
exits 0 cli follow "$session" --json
case "$out" in
  *'"state":"done"'*) ;;
  *) fail "no JSON of the turn: $out" ;;
esac
exits 0 cli spend
case "$out" in
  "Spent: \$0."*"Limit: "*) ;;
  *) fail "the spend: $out" ;;
esac

# Three starts of the client fit in this on a busy machine; the model timeout is 20 s.
slow_first_answer stopped-by-cli 15000
exits 0 cli send "$session-stop" "Compare the reports" --no-wait
for _ in $(seq 30); do
  exits 0 cli show "$session-stop"
  case "$out" in
    *"(running)"*) break ;;
  esac
  sleep 1
done
exits 0 cli stop "$session-stop"
exits 5 cli follow "$session-stop"
admin -X POST http://127.0.0.1:8080/__admin/mappings/reset

# The same answer line by line; the end of the input leaves the chat.
chat() { printf 'Compare the reports\n' | cli chat "$session-chat"; }
exits 0 chat
case "$out" in
  *"New conversation $session-chat"*/rows/0/returns*) ;;
  *) fail "no answer in the chat: $out" ;;
esac

key="$(curl -fsS http://127.0.0.1:4000/api/v1/keys \
  -H "authorization: Bearer $KUMONREN_TOKEN" \
  -H "idempotency-key: cli-$(date +%s)" -H "content-type: application/json" \
  -d '{"name":"Client","days":1,"limit_micro":1000000}')" || fail "no key was made"
key_id="$(echo "$key" | sed -n 's/.*"id":"\([^"]*\)".*/\1/p')"
# A script signs in with its environment alone.
with_key() {
  KUMONREN_TOKEN="$(echo "$key" | sed -n 's/.*"secret":"\([^"]*\)".*/\1/p')" \
    run -e KUMONREN_TOKEN -e KUMONREN_URL=http://127.0.0.1:4000 kumonren-cli "$@"
}
exits 0 with_key send "$session" "Compare the reports"
exits 1 with_key spend
case "$out" in
  *not_for_keys*) ;;
  *) fail "a key read the spend: $out" ;;
esac
exits 1 with_key list
case "$out" in
  *not_for_keys*) ;;
  *) fail "a key read the list of conversations: $out" ;;
esac
curl -fsS -X DELETE "http://127.0.0.1:4000/api/v1/keys/$key_id" \
  -H "authorization: Bearer $KUMONREN_TOKEN" || fail "the key was not revoked"
exits 6 with_key send "$session" "Compare the reports"
exits 0 cli logout
exits 6 cli show "$session"
echo "ok: the client in a terminal"
