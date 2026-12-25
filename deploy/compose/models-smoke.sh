#!/bin/sh
# The model path of models.yaml against the stand-in provider speaking a format
# that is not OpenAI's: a turn with tool calls, an image and streaming, a wrong
# first key, and a failure after which nobody is asked again. After up.sh; it
# leaves the installation as it found it.
set -eu
cd "$(dirname "$0")"
. ./.env
. ./stand.sh
KUMONREN_URL=http://127.0.0.1:4000
files="$(mktemp -d)"
chmod 755 "$files"

# Two keys of one model. The first is always asked first: the second has weight 0.
for key in 1 2; do
  cat >> "$files/two" <<END
  - model_name: stub-model
    litellm_params:
      model: anthropic/claude-opus-5-5
      api_base: http://provider:8080
      api_key: os.environ/KEY_$key
      weight: $((2 - key))
END
done
{ echo model_list:; cat "$files/two"; } > "$files/model-list.yaml"
printf 'KEY_1=wrong-key\nKEY_2=good-key\n' > "$files/keys.env"
chmod 644 "$files/model-list.yaml"

restore() {
  trap - EXIT
  admin -X POST http://127.0.0.1:8080/__admin/mappings/reset || true
  docker compose rm --stop --force model-gateway litellm
  (
    unset COMPOSE_FILE KUMONREN_MODEL KUMONREN_MODEL_IMAGE_TOKENS KUMONREN_REASONING_EFFORT
    docker compose up --detach --wait --force-recreate hub engine provider
  )
  rm -rf -- "${files:?}"
}
trap restore EXIT
# The agent of personal.yaml has a sandbox to draw in, and the hub asks for the
# text of its answers as a stream.
export COMPOSE_FILE=compose.yaml:personal.yaml:models.yaml:models/stub.yaml
export KUMONREN_MODEL_LIST_FILE="$files/model-list.yaml" KUMONREN_PROVIDER_KEYS_FILE="$files/keys.env"
export KUMONREN_MODEL=stub-model KUMONREN_MODEL_IMAGE_TOKENS=2000 KUMONREN_REASONING_EFFORT=low
docker compose up --detach --wait --force-recreate hub engine provider model-gateway litellm

# Answers of the stand-in in the format of Anthropic, as a stream.
stream() { # one content block, its one delta, the reason of the end
  python3 -c '
import json, sys
block, delta, reason = sys.argv[1:4]
usage = {"input_tokens": 100, "output_tokens": 1}
events = [
    {"type": "message_start", "message": {"id": "msg", "type": "message", "role": "assistant",
        "model": "claude-opus-5-5", "content": [], "stop_reason": None, "usage": usage}},
    {"type": "content_block_start", "index": 0, "content_block": json.loads(block)},
    {"type": "content_block_delta", "index": 0, "delta": json.loads(delta)},
    {"type": "content_block_stop", "index": 0},
    {"type": "message_delta", "delta": {"stop_reason": reason}, "usage": {"output_tokens": 10}},
    {"type": "message_stop"},
]
body = "".join("event: %s\ndata: %s\n\n" % (event["type"], json.dumps(event)) for event in events)
print(json.dumps({"status": 200, "headers": {"content-type": "text/event-stream"}, "body": body}))
' "$@"
}
calls() { # id, tool, arguments
  stream '{"type":"tool_use","id":"'"$1"'","name":"'"$2"'","input":{}}' \
    "$(python3 -c 'import json, sys; print(json.dumps({"type": "input_json_delta", "partial_json": sys.argv[1]}))' "$3")" \
    tool_use
}
says() {
  stream '{"type":"text","text":""}' '{"type":"text_delta","text":"'"$1"'"}' end_turn
}
mapping() { # priority, further conditions of the request, response
  admin -X POST http://127.0.0.1:8080/__admin/mappings -d '{"priority":'"$1"',
    "request":{"method":"POST","urlPath":"/v1/messages"'"$2"'},"response":'"$3"'}'
}
sent() { # conditions of the request
  docker compose exec -T provider curl -fsS -X POST http://127.0.0.1:8080/__admin/requests/count \
    -H 'content-type: application/json' -d '{"method":"POST","urlPath":"/v1/messages"'"$1"'}' |
    sed -n 's/.*"count"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p'
}
picture=iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==
has() { printf ',"bodyPatterns":[{"matchesJsonPath":"%s"}]' "$1"; }
admin -X DELETE http://127.0.0.1:8080/__admin/requests

mapping 1 ',"headers":{"x-api-key":{"equalTo":"wrong-key"}}' '{"status":401,
  "headers":{"content-type":"application/json"},
  "jsonBody":{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}}'
mapping 2 ',"bodyPatterns":[{"contains":"Break down"}]' '{"status":502}'
mapping 3 "$(has "\$..[?(@.media_type == 'image/png')]")" "$(says 'I saw the picture.')"
mapping 4 "$(has "\$..[?(@.tool_use_id == 'toolu_write')]")" \
  "$(calls toolu_view view_image '{"path":"picture.png"}')"
mapping 5 '' "$(calls toolu_write bash \
  '{"command":"echo '"$picture"' | base64 -d > picture.png"}')"

# Sends a question to a new conversation and prints it when its turn has ended.
ask() { # conversation, text
  curl -fsS "$KUMONREN_URL/api/v1/sessions/$1/messages" -o /dev/null \
    -H "authorization: Bearer $KUMONREN_TOKEN" -H "idempotency-key: first" \
    -H "content-type: application/json" -d '{"text":"'"$2"'"}'
  for _ in $(seq 120); do
    session="$(curl -fsS "$KUMONREN_URL/api/v1/sessions/$1" \
      -H "authorization: Bearer $KUMONREN_TOKEN")"
    case "$session" in
      *'"state":"running"'*) sleep 1 ;;
      *) echo "$session"; return ;;
    esac
  done
  fail "still running: $session"
}

answered="$(ask "models-$(date +%s)" "Draw and look")"
case "$answered" in
  *'"state":"done"'*'I saw the picture.'*) ;;
  *) fail "no answer: $answered" ;;
esac
echo "ok: tool calls, an image and a streamed answer through the other format"
# Three requests of 100 and 10 tokens at one microdollar each.
echo "$answered" | grep -q '"settled_micro":330,"held_micro":0' || fail "cost: $answered"
echo "ok: each request is charged once"
[ "$(sent ',"headers":{"x-api-key":{"equalTo":"wrong-key"}}')" -ge 1 ] || fail "the first key was not asked"
[ "$(sent ',"headers":{"x-api-key":{"equalTo":"good-key"}}')" -eq 3 ] || fail "not three answers of the second key"
echo "ok: the second key answers after the first was refused"
[ "$(sent ',"bodyPatterns":[{"matchesJsonPath":"$[?(@.stream == true)]"},{"matchesJsonPath":"$..[?(@.effort == '"'low'"')]"},{"matchesJsonPath":"$[?(@.model == '"'claude-opus-5-5'"')]"}],"headers":{"x-api-key":{"equalTo":"good-key"}}')" -eq 3 ] ||
  fail "not the model, the stream or the reasoning effort"
echo "ok: the provider got the model, the stream and the reasoning effort"

broken="$(ask "models-broken-$(date +%s)" "Break down")"
case "$broken" in
  *'"state":"done"'*) fail "an answer of a broken provider: $broken" ;;
esac
[ "$(sent ',"headers":{"x-api-key":{"equalTo":"good-key"}},"bodyPatterns":[{"contains":"Break down"}]')" -eq 1 ] ||
  fail "a request that may be paid for was sent again"
echo "ok: after a failure of the provider nobody is asked again"

# The hub reaches nothing of LiteLLM but the completions, and only through the gateway.
status="$(docker compose exec -T hub wget -q -S -O /dev/null --header "authorization: Bearer $KUMONREN_MODEL_KEY" \
  http://model-gateway:4000/v1/models 2>&1 || true)"
case "$status" in
  *' 404 '*) ;;
  *) fail "the gateway passes more than completions: $status" ;;
esac
docker compose exec -T hub wget -q -T 5 -O /dev/null http://litellm:4000/health/liveliness 2>/dev/null &&
  fail "the hub reaches LiteLLM beside the gateway"
[ "$(docker compose exec -T hub sh -c 'env | grep -c -e wrong-key -e good-key' || true)" -eq 0 ] ||
  fail "the hub holds a key of the provider"
echo "ok: the keys of the provider are in LiteLLM alone"
