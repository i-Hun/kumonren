# shellcheck shell=bash
# Keep the caller's EXIT trap: compose restores the hub, kind closes its tunnels.
(
set -euo pipefail
: "${KUMOREN_URL:?}" "${KUMOREN_TOKEN:?}" "${LAUNCHER_URL:?}" "${LAUNCHER_TOKEN:?}"
id="$(date +%s)-$RANDOM"
proof="proof-$id"

fail() { echo "agent smoke: $*" >&2; exit 1; }
launcher() { # METHOD [SUFFIX] [BODY]
  curl -fsS -m 90 -X "$1" "$LAUNCHER_URL/v1/sandboxes/local${2:-}" \
    -H "authorization: Bearer $LAUNCHER_TOKEN" -H 'content-type: application/json' -d "${3:-{\}}"
}
shell() {
  launcher POST /commands "$(jq -nc --arg c "$1" '{command:$c, timeout_seconds:10}')" |
    jq -er 'select(.exit_code == 0 and .timed_out == false and .cut == false) | .output'
}
cleanup() {
  local status=$?
  provider_admin POST /__admin/mappings/reset "{}" >/dev/null || status=1
  launcher PUT >/dev/null && shell "rm -f $proof runs-$id ticks-$id went-on-$id" >/dev/null || status=1
  launcher POST /stop >/dev/null || status=1
  exit "$status"
}
trap cleanup EXIT

stub() { # QUESTION REQUIRED_TEXT [TOOL ARGUMENTS]
  local mapping
  mapping=$(jq -nc --arg question "$1-$id" --arg required "$2" --arg tool "${3:-}" \
    --arg args "${4:-}" '
    ("call-" + $tool + "-" + $question) as $call |
    {priority:1, request:{method:"POST",urlPath:"/v1/chat/completions",bodyPatterns:[
      {contains:$question},
      (if $required != "" then {contains:$required} else empty end),
      (if $tool != "" then {doesNotMatch:("(?s).*" + $call + ".*")} else empty end)
    ]}, response:{status:200,headers:{"content-type":"application/json"},jsonBody:{
      model:"synthetic-model", usage:{prompt_tokens:100,completion_tokens:10},
      choices:[{message:({role:"assistant"} +
        if $tool == "" then {content:$question}
        else {content:"",tool_calls:[{id:$call,type:"function",function:{name:$tool,arguments:$args}}]} end)}]
    }}}')
  provider_admin POST /__admin/mappings "$mapping" >/dev/null
}
hub_api() {
  local path=$1
  shift
  curl -fsS -m 10 "$KUMOREN_URL/api/v1/sessions/$session$path" \
    -H "authorization: Bearer $KUMOREN_TOKEN" -H 'content-type: application/json' "$@"
}
ask() { # SESSION QUESTION
  session="$1-$id"
  hub_api /messages -H "idempotency-key: $2-$id" -d "{\"text\":\"$2-$id\"}" |
    jq -e '.replayed == false' >/dev/null
}
latest() { hub_api '' | jq -ce '.messages[-1].turn'; }
wait_turn() { # STATE DEADLINE
  local state
  while (( SECONDS < $2 )); do
    turn=$(latest)
    state=$(jq -r .state <<<"$turn")
    [[ $state != "$1" ]] || return 0
    [[ $state == running || $state == stopping ]] || fail "$session: $turn"
    sleep 1
  done
  fail "$session: timed out waiting for $1"
}
answered() {
  wait_turn "done" "$((SECONDS + 150))"
  jq -e --arg text "$1-$id" '(.answer | fromjson) == {text:$text}' <<<"$turn" >/dev/null || fail "$turn"
}
wait_file() {
  local deadline=$((SECONDS + 90))
  while (( SECONDS < deadline )); do
    if [[ $(shell "if test -s $1; then echo ready; fi") == ready ]]; then return; fi
    sleep 0.5
  done
  fail "$1 did not appear"
}
read_back() { # SESSION QUESTION [WRITE RESULT]
  stub "$2" "${3:-}" read "{\"path\":\"$proof\"}"
  stub "$2" "1|proof $id"
  ask "$1" "$2"
  answered "$2"
}

stub file '' write "{\"path\":\"$proof\",\"content\":\"proof $id\"}"
read_back first file "bytes to $proof"
[[ $(shell "cat $proof") == "proof $id" ]] || fail "wrong contents of $proof"
echo 'ok: the agent wrote and read the file'
read_back second shared
echo 'ok: another session read the same file'

stub crash '' bash "{\"command\":\"echo ran >> runs-$id; sleep 15\"}"
stub crash 'исход неизвестен: движок прервался'
ask recovery crash
wait_file "runs-$id"
kill_engine
revive_engine
answered crash
sleep 2
[[ $(shell "wc -l < runs-$id") == 1 ]] || fail 'expected one run'
echo 'ok: the new engine reported an unknown outcome without repeating the command'

stub interrupt '' bash "{\"command\":\"for i in \$(seq 60); do echo \$i >> ticks-$id; sleep 1; done; touch went-on-$id\"}"
ask stop interrupt
wait_file "ticks-$id"
turn_id=$(latest | jq -er .turn_id)
start=$SECONDS
hub_api "/turns/$turn_id/stop" -X POST | jq -e '. == {state:"stopping"}' >/dev/null
wait_turn stopped "$((start + 45))"
elapsed=$((SECONDS - start))
launcher GET | jq -e '.state == "stopped"' >/dev/null || fail 'sandbox still running after Stop'
jq -e 'has("answer") | not' <<<"$turn" >/dev/null || fail 'stopped turn has an answer'
launcher PUT
ticks=$(shell "wc -l < ticks-$id")
sleep 4
later=$(shell "test ! -e went-on-$id && wc -l < ticks-$id")
[[ $ticks == "$later" ]] || fail 'command continued after Stop'
echo "ok: Stop took $elapsed s; the command stopped and the turn has no answer"

read_back stop resume
echo 'ok: the next turn in the same session read the file after Stop'
trap - EXIT
cleanup
)
