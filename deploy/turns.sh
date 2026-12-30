# shellcheck shell=bash
# Questions to the personal agent and the answers of the stand-in model, for the
# smoke tests. The script that sources it sets KUMONREN_URL, KUMONREN_TOKEN and
# `id`, and defines `fail` and `provider_admin`.
: "${KUMONREN_URL:?}" "${KUMONREN_TOKEN:?}" "${id:?}"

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
  curl -fsS -m 10 "$KUMONREN_URL/api/v1/sessions/$session$path" \
    -H "authorization: Bearer $KUMONREN_TOKEN" -H 'content-type: application/json' "$@"
}
ask() { # SESSION QUESTION [REQUEST_KEY]
  local reply fresh
  session="$1-$id"
  reply=$(hub_api /messages -H "idempotency-key: ${3:-$2}-$id" -d "{\"text\":\"$2-$id\"}")
  fresh=$(jq -r '.replayed == false' <<<"$reply")
  [[ $fresh == true ]] || fail 'message was not accepted as new' "$session: $reply"
}
latest() { hub_api '' | jq -ce '.messages[-1].turn'; }
wait_turn() { # STATE DEADLINE
  local state
  while :; do
    turn=$(latest)
    state=$(jq -r .state <<<"$turn")
    [[ $state != "$1" ]] || return 0
    [[ $state == running || $state == stopping ]] ||
      fail 'unexpected turn state' "$session: expected $1, got $turn"
    (( SECONDS < $2 )) || fail 'turn state timed out' "$session: timed out waiting for $1"
    sleep 1
  done
}
answered() { # QUESTION [DEADLINE]
  local matches
  wait_turn "done" "${2:-$((SECONDS + 150))}"
  matches=$(jq -r --arg text "$1-$id" 'try ((.answer | fromjson) == {text:$text}) catch false' <<<"$turn")
  [[ $matches == true ]] || fail 'unexpected turn answer' "$session: expected $1-$id, got $turn"
}
