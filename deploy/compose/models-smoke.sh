#!/bin/sh
# The model path of models.yaml against the stand-in provider speaking a format
# that is not OpenAI's: a turn with tool calls, an image and streaming, a wrong
# first key, a failure after which the request is sent three times, a pool of
# keys with used up quota, and a model of a ChatGPT plan. After up.sh; it leaves
# the installation as it found it.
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
    unset COMPOSE_FILE KUMONREN_CONTEXT_TOKENS KUMONREN_TURN_LIMIT_MICRO KUMONREN_PLAN_MODELS KUMONREN_MODEL KUMONREN_MODEL_IMAGE_TOKENS KUMONREN_REASONING_EFFORT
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
# The requests of the agent of personal.yaml are large: they do not fit a small
# window, and three sends of one do not fit the money of a turn of up.sh.
export KUMONREN_CONTEXT_TOKENS=120000 KUMONREN_TURN_LIMIT_MICRO=200000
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
[ "$(sent ',"headers":{"x-api-key":{"equalTo":"good-key"}},"bodyPatterns":[{"contains":"Break down"}]')" -eq 3 ] ||
  fail "not three sends of a request that the gateway lost"
echo "ok: a lost request is sent three times and no more"

# A pool of four keys, three of them out of quota. LiteLLM tries two of them for
# one send and the hub sends a refused request again, so one turn reaches the
# fourth; a key that said how long to wait is not asked again.
quota() { # header of the key, value
  mapping 1 ',"headers":{"'"$1"'":{"equalTo":"'"$2"'"}}' '{"status":429,
    "headers":{"content-type":"application/json","retry-after":"3600"},
    "jsonBody":{"type":"error","error":{"type":"rate_limit_error","message":"quota used up"}}}'
}
# Loads the model list and the keys that the files hold now.
reload() {
  docker compose up --detach --wait --force-recreate hub engine provider model-gateway litellm
  admin -X DELETE http://127.0.0.1:8080/__admin/requests
}
{
  echo model_list:
  for key in 1 2 3 4; do
    cat <<END
  - model_name: stub-model
    litellm_params:
      model: anthropic/claude-opus-5-5
      api_base: http://provider:8080
      api_key: os.environ/KEY_$key
      weight: $((key < 4))
END
  done
} > "$files/model-list.yaml"
printf 'KEY_1=spent-1\nKEY_2=spent-2\nKEY_3=spent-3\nKEY_4=good-key\n' > "$files/keys.env"
admin -X POST http://127.0.0.1:8080/__admin/mappings/reset
reload
for key in 1 2 3; do quota x-api-key "spent-$key"; done
mapping 2 '' "$(says 'From the pool.')"
for turn in 1 2; do
  answered="$(ask "models-pool-$turn-$(date +%s)" "Count")"
  case "$answered" in
    *'"state":"done"'*'From the pool.'*) ;;
    *) fail "no answer of the pool: $answered" ;;
  esac
done
for key in 1 2 3; do
  [ "$(sent ',"headers":{"x-api-key":{"equalTo":"spent-'"$key"'"}}')" -eq 1 ] ||
    fail "the key $key without quota was not asked once"
done
[ "$(sent ',"headers":{"x-api-key":{"equalTo":"good-key"}}')" -eq 2 ] || fail "not two answers of the last key"
echo "ok: keys out of quota rest, and the next key of the pool answers"

# A model of the person's ChatGPT plan: the token from the file that
# `kumonren chatgpt` writes, the Responses API, and no system message.
mkdir -p "$files/plan/serve"
printf 'first-token' > "$files/plan/serve/access-token"
cat > "$files/model-list.yaml" <<END
model_list:
  - model_name: chatgpt
    litellm_params:
      model: openai/responses/gpt-stub
      api_base: http://provider:8080/v1
      api_key: oidc/file//chatgpt/access-token
      cooldown_time: 0
      extra_body: {store: false}
      additional_drop_params: [max_tokens, max_output_tokens, temperature, top_p, user, metadata]
END
export COMPOSE_FILE="$COMPOSE_FILE:models/chatgpt.yaml"
export KUMONREN_CHATGPT_DIR="$files/plan" KUMONREN_CHATGPT_USER="$(id -u):$(id -g)"
export KUMONREN_MODEL=chatgpt KUMONREN_REASONING_EFFORT=
planned="$(python3 -c '
import json
answer = {"id": "resp_1", "object": "response", "created_at": 1, "model": "gpt-stub", "status": "completed",
    "output": [{"type": "message", "id": "msg_1", "status": "completed", "role": "assistant",
        "content": [{"type": "output_text", "text": "From the plan.", "annotations": []}]}],
    "usage": {"input_tokens": 100, "output_tokens": 10, "total_tokens": 110}}
events = [
    {"type": "response.created", "response": dict(answer, status="in_progress", output=[])},
    {"type": "response.output_text.delta", "item_id": "msg_1", "output_index": 0, "content_index": 0, "delta": "From the plan."},
    {"type": "response.completed", "response": answer},
]
body = "".join("event: %s\ndata: %s\n\n" % (event["type"], json.dumps(event)) for event in events)
print(json.dumps({"status": 200, "headers": {"content-type": "text/event-stream"}, "body": body}))
')"
admin -X POST http://127.0.0.1:8080/__admin/mappings/reset
reload
planned_calls() { # conditions of the request
  docker compose exec -T provider curl -fsS -X POST http://127.0.0.1:8080/__admin/requests/count \
    -H 'content-type: application/json' -d '{"method":"POST","urlPath":"/v1/responses"'"$1"'}' |
    sed -n 's/.*"count"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p'
}
admin -X POST http://127.0.0.1:8080/__admin/mappings -d '{"priority":1,
  "request":{"method":"POST","urlPath":"/v1/responses"},"response":'"$planned"'}'
for token in first-token second-token; do
  printf '%s' "$token" > "$files/plan/serve/access-token"
  answered="$(ask "models-$token-$(date +%s)" "Count")"
  case "$answered" in
    *'"state":"done"'*'From the plan.'*) ;;
    *) fail "no answer of the plan: $answered" ;;
  esac
  [ "$(planned_calls ',"headers":{"authorization":{"equalTo":"Bearer '"$token"'"}}')" -ge 1 ] ||
    fail "not the token in the file: $token"
done
all="$(planned_calls '')"
[ "$(planned_calls ',"bodyPatterns":[{"matchesJsonPath":"$[?(@.stream == true)]"},{"matchesJsonPath":"$[?(@.store == false)]"}]')" -eq "$all" ] ||
  fail "not a stream that is not stored"
[ "$(planned_calls ',"bodyPatterns":[{"matchesJsonPath":"$.input[?(@.role == '"'system'"')]"}]')" -eq 0 ] ||
  fail "a system message reached the plan"
[ "$(planned_calls ',"bodyPatterns":[{"matchesJsonPath":"$.instructions"}]')" -eq "$all" ] ||
  fail "a request of the plan without instructions"
[ "$(planned_calls ',"bodyPatterns":[{"matchesJsonPath":"$[?(@.max_output_tokens)]"}]')" -eq 0 ] ||
  fail "an output limit reached the plan"
echo "ok: the plan is asked with the token of the file, as a stream with instructions and no system messages"

# Speech, images and video take the same way.
for name in hear speak draw film; do
  cat >> "$files/model-list.yaml" <<END
  - model_name: $name
    litellm_params: {model: openai/stub-$name, api_base: "http://provider:8080/v1", api_key: media-key}
END
done
reload
answers() { # method, path, response of the stand-in
  admin -X POST http://127.0.0.1:8080/__admin/mappings -d '{"priority":1,
    "request":{"method":"'"$1"'","urlPath":"'"$2"'"},"response":'"$3"'}'
}
answers POST /v1/audio/transcriptions '{"status":200,"jsonBody":{"text":"Heard."}}'
answers POST /v1/audio/speech '{"status":200,"headers":{"content-type":"audio/mpeg"},"body":"SOUND"}'
answers POST /v1/images/generations '{"status":200,"jsonBody":{"created":1,"data":[{"b64_json":"UElDVFVSRQ=="}]}}'
video='"id":"video_1","object":"video","created_at":1,"model":"stub-film","seconds":"4","size":"720x1280"'
answers POST /v1/videos '{"status":200,"jsonBody":{'"$video"',"status":"queued"}}'
answers GET /v1/videos/video_1 '{"status":200,"jsonBody":{'"$video"',"status":"completed"}}'
answers GET /v1/videos/video_1/content '{"status":200,"headers":{"content-type":"video/mp4"},"body":"MOVIE"}'
media() { # path, further options of wget
  path="$1"
  shift
  docker compose exec -T hub wget -q -O - --header "authorization: Bearer $KUMONREN_MODEL_KEY" "$@" \
    "http://model-gateway:4000/v1/$path"
}
json='content-type: application/json'
form="$(printf -- '--part\r\nContent-Disposition: form-data; name="model"\r\n\r\nhear\r\n--part\r\nContent-Disposition: form-data; name="file"; filename="a.wav"\r\nContent-Type: audio/wav\r\n\r\nRECORDING\r\n--part--\r\n')"
case "$(media audio/transcriptions --header 'content-type: multipart/form-data; boundary=part' --post-data "$form")" in
  *Heard.*) ;;
  *) fail "no transcription through the gateway" ;;
esac
[ "$(docker compose exec -T provider curl -fsS -X POST http://127.0.0.1:8080/__admin/requests/count \
  -d '{"method":"POST","urlPath":"/v1/audio/transcriptions","bodyPatterns":[{"contains":"RECORDING"}]}' |
  sed -n 's/.*"count"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p')" -eq 1 ] ||
  fail "the recording did not reach the provider"
[ "$(media audio/speech --header "$json" --post-data '{"model":"speak","input":"Hi","voice":"alloy"}')" = SOUND ] ||
  fail "no speech through the gateway"
case "$(media images/generations --header "$json" --post-data '{"model":"draw","prompt":"A cat"}')" in
  *UElDVFVSRQ==*) ;;
  *) fail "no image through the gateway" ;;
esac
created="$(media videos --header "$json" --post-data '{"model":"film","prompt":"A cat"}')"
id="$(printf '%s' "$created" | sed -n 's/.*"id"[[:space:]]*:[[:space:]]*"\(video_[^"]*\)".*/\1/p')"
[ -n "$id" ] || fail "no video was created through the gateway: $created"
case "$(media "videos/$id")" in
  *completed*) ;;
  *) fail "no status of the video through the gateway" ;;
esac
[ "$(media "videos/$id/content")" = MOVIE ] || fail "no content of the video through the gateway"
refused() { # path, further options of wget
  status="$(media "$@" -S 2>&1 || true)"
  case "$status" in
    *' 404 '*) ;;
    *) fail "the gateway passes $*: $status" ;;
  esac
}
for path in videos models images/generations audio/speech audio/transcriptions \
  "videos/$id/remix" videos/video_1%2Fremix; do
  refused "$path"
done
for path in "videos/$id" "videos/$id/content"; do
  refused "$path" --header "$json" --post-data '{}'
done
echo "ok: speech, images and video pass the gateway, and nothing beside them"

# The hub reaches nothing of LiteLLM but the completions, and only through the gateway.
status="$(docker compose exec -T hub wget -q -S -O /dev/null --header "authorization: Bearer $KUMONREN_MODEL_KEY" \
  http://model-gateway:4000/v1/models 2>&1 || true)"
case "$status" in
  *' 404 '*) ;;
  *) fail "the gateway passes more than completions: $status" ;;
esac
docker compose exec -T hub wget -q -T 5 -O /dev/null http://litellm:4000/health/liveliness 2>/dev/null &&
  fail "the hub reaches LiteLLM beside the gateway"
[ "$(docker compose exec -T hub sh -c 'env | grep -c -e spent- -e good-key -e second-token' || true)" -eq 0 ] ||
  fail "the hub holds a key of the provider"
echo "ok: the keys of the provider are in LiteLLM alone"

# A request says where its provider is only with a key of its own.
placed() { # further fields of the request
  docker compose exec -T hub wget -q -S -O /dev/null --header "authorization: Bearer $KUMONREN_MODEL_KEY" \
    --header 'content-type: application/json' \
    --post-data '{"model":"kumonren/openai/m","api_base":"http://provider:8080/own","messages":[{"role":"user","content":"x"}]'"$1"'}' \
    http://model-gateway:4000/v1/chat/completions 2>&1 || true
}
asked() {
  docker compose exec -T provider curl -fsS -X POST http://127.0.0.1:8080/__admin/requests/count \
    -H 'content-type: application/json' -d '{"urlPath":"/own/chat/completions"}' |
    sed -n 's/.*"count"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p'
}
case "$(placed '')" in
  *' 400 '*) ;;
  *) fail "an address without a key of its own is taken" ;;
esac
[ "$(asked)" -eq 0 ] || fail "a request without a key went to its address"
placed ',"api_key":"own-key"' > /dev/null
[ "$(asked)" -ge 1 ] || fail "a request with its own key did not go to its address"
echo "ok: an address is taken only with a key of its own"

# Nor does a request name its provider or a part of a host.
for fields in '"model":"kumonren/openai/m","custom_llm_provider":"anthropic"' \
  '"model":"kumonren/bedrock/m","aws_region_name":"host.example#"' \
  '"model":"kumonren/openai/m","account_id":"other"' \
  '"model":"kumonren/mistral/m"'; do
  answer="$(docker compose exec -T hub wget -q -S -O /dev/null --header "authorization: Bearer $KUMONREN_MODEL_KEY" \
    --header 'content-type: application/json' \
    --post-data "{$fields,\"messages\":[{\"role\":\"user\",\"content\":\"x\"}]}" \
    http://model-gateway:4000/v1/chat/completions 2>&1 || true)"
  case "$answer" in
    *' 400 '*) ;;
    *) fail "a request is taken with $fields: $answer" ;;
  esac
done
echo "ok: a request does not choose its provider or host"
