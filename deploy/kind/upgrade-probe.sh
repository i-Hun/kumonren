#!/bin/bash
# Write and read a small upgrade witness using only the public API. The caller
# supplies the hub and the same WireMock instance through its port-forwards.
set -euo pipefail
fail() { echo "kind upgrade probe: $*" >&2; exit 1; }
[[ $# == 2 && ( $1 == seed || $1 == verify ) && -d $2 ]] ||
  fail "usage: $0 seed|verify STATE_DIR (an existing directory)"
: "${KUMONREN_URL:?}" "${KUMONREN_TOKEN:?}" "${PROVIDER_URL:?}"
phase=$1
cd -- "$2"

invariant_failed() {
  [[ $phase == verify ]] || fail "$1"
  printf 'UPGRADE CHECK FAILED: %s\n' "$1" >&2
  exit 1
}
failed_json_check() { # JQ_EXIT_STATUS DIAGNOSTIC
  [[ $1 == 1 ]] || fail "could not parse data for check: $2"
  invariant_failed "$2"
}

api() {
  local path=$1
  shift
  curl -fsS -m 10 "${KUMONREN_URL%/}/api/v1/$path" -H "authorization: Bearer $KUMONREN_TOKEN" "$@"
}
read_data() { # PATH OUTPUT_FILE [DIAGNOSTIC_FOR_CONFIRMED_404]
  local status
  if status=$(api "$1" -o "$2" -w '%{http_code}'); then
    [[ $status == 200 ]] || fail "could not read $1 (HTTP $status)"
  elif [[ $? == 22 && $status == 404 && -n ${3:-} ]]; then
    invariant_failed "$3"
  else
    fail "could not read $1"
  fi
}
read_conversation() { # [DIAGNOSTIC_FOR_CONFIRMED_404]
  read_data "$session" conversation.download "${1:-}"
  conversation=$(jq -ces '
    select(length == 1) | .[0]
    | select((.session_id | type == "string") and (.messages | type == "array"))
    | select(all(.messages[];
        (.sequence | type == "number") and (.text | type == "string") and
        (.turn == null or (.turn |
          (.turn_id | type == "string") and (.state | type == "string") and
          (.answer == null or (.answer | type == "string"))))))' conversation.download) ||
    fail "invalid conversation response for $name"
}
provider() {
  local path=$1
  shift
  curl -fsS -m 10 "${PROVIDER_URL%/}/__admin/mappings$path" "$@"
}
# The first reply must not match a follow-up even if that follow-up contains
# the whole old context. Install both mappings before upgrading the release.
stub() { # QUESTION REPLY REQUIRED_TEXT
  local mapping
  mapping=$(jq -nc --arg question "$1" --arg answer "$2" --arg required "$3" \
    --arg old_answer "$old_reply" --arg follow_up "$second" --arg first "$first" '
    {priority:1, request:{method:"POST",urlPath:"/v1/chat/completions",bodyPatterns:[
      {contains:$question}, {contains:$required},
      (if $question == $first then {doesNotMatch:("(?s).*" + $follow_up + ".*")}
       else {contains:$old_answer} end)
    ]}, response:{status:200,headers:{"content-type":"application/json"},jsonBody:{
      model:"synthetic-model", usage:{prompt_tokens:100,completion_tokens:10},
      choices:[{message:{role:"assistant",content:$answer}}]
    }}}')
  provider '' -H 'content-type: application/json' -d "$mapping" |
    jq -er '.id | select(test("^[0-9a-fA-F-]{36}$"))' || fail 'could not install provider mapping'
}
ask() { # QUESTION [ATTACHMENT_ID]
  local data
  data=$(jq -nc --arg text "$1" --arg file "${2:-}" '
    {text:$text} + (if $file == "" then {} else {files:[$file]} end)')
  api "$session/messages" -H 'content-type: application/json' -H "idempotency-key: $1" -d "$data" |
    jq -er 'select(.replayed == false) | .sequence | numbers | select(. > 0)'
}
wait_for_answer() { # SEQUENCE
  local deadline=$((SECONDS + 150)) found
  while (( SECONDS < deadline )); do
    read_conversation
    found=$(jq -er --argjson sequence "$1" '
      [.messages[] | select(.sequence == $sequence)][0].turn.state // "queued"' <<<"$conversation")
    case $found in
      done) return ;;
      queued|running|waiting|stopping) sleep 1 ;;
      *) fail "turn $1 did not finish: $found" ;;
    esac
  done
  fail "turn $1 did not finish before the deadline"
}
write_instructions() { # TEXT_VERSION_FILE SEEN_VERSION_FILE
  local data
  data=$(jq -nc --slurpfile text "$1" --slurpfile seen "$2" '{text:$text[0].text, seen:$seen[0].version}') ||
    fail 'could not read saved instructions'
  api instructions -X PUT -H 'content-type: application/json' -d "$data" >/dev/null ||
    fail 'could not write instructions'
}
read_instructions() {
  read_data instructions instructions.download
  jq -ces 'select(length == 1) | .[0]
    | select((.text | type == "string") and (.version | type == "number" and . >= 0 and . == floor))
    | {text,version}' instructions.download || fail 'invalid instructions response'
}
assert_instructions() {
  read_instructions >instructions.current.json
  jq -e --slurpfile expected instructions.seeded.json '.text == $expected[0].text' instructions.current.json >/dev/null ||
    failed_json_check "$?" 'instructions text changed or is missing'
  jq -e --slurpfile expected instructions.seeded.json '.version == $expected[0].version' instructions.current.json >/dev/null ||
    failed_json_check "$?" 'instructions version changed or is missing'
}
assert_attachment() {
  local status
  read_data "$session/files" attachments.download
  jq -es 'length == 1 and (.[0].files | type == "array" and all(.[];
    (.id | type == "string") and (.name | type == "string") and (.bytes | type == "number") and
    has("turn_id") and (.turn_id == null or (.turn_id | type == "string"))))' attachments.download >/dev/null ||
    fail 'invalid attachment metadata response'
  jq -e --slurpfile expected attachment.json '.files == $expected' attachments.download >/dev/null ||
    failed_json_check "$?" 'attachment metadata changed or is missing'
  read_data "$session/files/$file" attachment.download 'attachment bytes are missing'
  if cmp -s attachment.bin attachment.download; then
    rm attachment.download
  else
    status=$?
    [[ $status == 1 ]] || fail 'could not compare attachment bytes'
    invariant_failed 'attachment bytes changed'
  fi
}
assert_message() { # DIAGNOSTIC CONVERSATION_INDEX SEQUENCE EXACT_TEXT EXACT_REPLY [ORIGINAL_TURN_ID]
  jq -e --argjson index "$2" --argjson sequence "$3" --arg text "$4" --arg answer "$5" --arg turn "${6:-}" '
    .messages[$index] | .turn as $t
    | ($t.answer | if . == null then null else fromjson end) as $reply
    | .sequence == $sequence and .text == $text and
      ($t.turn_id | type == "string" and length > 0) and ($turn == "" or $t.turn_id == $turn) and
      $t.state == "done" and $reply == {text:$answer}' <<<"$conversation" >/dev/null || failed_json_check "$?" "$1"
}
assert_original() { # MESSAGE_COUNT
  local diagnostic='first message or its finished reply changed or is missing'
  jq -e --arg session "$session_id" '.session_id == $session' <<<"$conversation" >/dev/null ||
    failed_json_check "$?" 'session id changed or is missing'
  jq -e --argjson count "$1" '.messages | length == $count' <<<"$conversation" >/dev/null ||
    failed_json_check "$?" "$diagnostic"
  assert_message "$diagnostic" 0 "$first_sequence" "$attached_question" "$old_reply" "$first_turn"
}

if [[ $1 == seed ]]; then
  [[ ! -e id ]] || fail 'state directory already used'
  od -An -N8 -tx1 /dev/urandom | tr -d ' \n' >id
fi
id=$(<id)
[[ $id =~ ^[0-9a-f]{16}$ ]] || fail 'missing or invalid probe id'
name="upgrade-$id"
session="sessions/$name"
first="upgrade-question-$id"
old_reply="upgrade-old-reply-$id"
second="upgrade-follow-up-$id"
new_reply="upgrade-new-reply-$id"
filename=upgrade-probe.bin

if [[ $1 == seed ]]; then
  read_instructions >instructions.before.json
  jq -nc --arg text "Upgrade witness $id." '{text:$text}' >instructions.wanted.json
  write_instructions instructions.wanted.json instructions.before.json
  read_instructions >instructions.seeded.json
  jq -e --slurpfile wanted instructions.wanted.json --slurpfile before instructions.before.json '
    .text == $wanted[0].text and .version > $before[0].version' instructions.seeded.json >/dev/null ||
    fail 'instructions sentinel was not written'

  printf 'kind upgrade %s\n\000\377\r\n' "$id" >attachment.bin
  size=$(wc -c <attachment.bin)
  api "$session/files?name=$filename" -H 'content-type: application/octet-stream' \
    --data-binary @attachment.bin >attachment.json || fail 'could not upload attachment'
  jq -e --arg name "$filename" --argjson size "$size" '
    (.id | type == "string" and length > 0) and .name == $name and .bytes == $size and
    has("turn_id") and .turn_id == null' attachment.json >/dev/null || fail 'invalid attachment metadata'
fi
file=$(jq -er '.id' attachment.json)
size=$(jq -er '.bytes' attachment.json)
line="[attached file $file: $filename, $size bytes]"
printf -v attached_question '%s\n\n%s' "$first" "$line"

if [[ $1 == seed ]]; then
  stub "$first" "$old_reply" "$line" >mapping-ids
  stub "$second" "$new_reply" "$first" >>mapping-ids
  first_sequence=$(ask "$first" "$file") || fail 'could not send the first message'
  wait_for_answer "$first_sequence"
  session_id=$(jq -er '.session_id | strings | select(length > 0)' <<<"$conversation") || fail 'missing session id'
  first_turn=$(jq -er '.messages[0].turn.turn_id | strings | select(length > 0)' <<<"$conversation") || fail 'missing first turn id'
  assert_original 1
  assert_attachment
  assert_instructions
  jq -nc --arg session_id "$session_id" --arg turn_id "$first_turn" --argjson sequence "$first_sequence" \
    '{session_id:$session_id, turn_id:$turn_id, sequence:$sequence}' >conversation.json
  printf 'UPGRADE SEED VERIFIED: %s\n' "$name"
else
  session_id=$(jq -er '.session_id' conversation.json)
  first_sequence=$(jq -er '.sequence' conversation.json)
  first_turn=$(jq -er '.turn_id' conversation.json)
  read_conversation 'original session is missing'
  assert_original 1
  assert_attachment
  assert_instructions
  next_sequence=$(ask "$second") || fail 'could not continue the original conversation'
  wait_for_answer "$next_sequence"
  assert_original 2
  assert_message 'wrong continuation reply' 1 "$next_sequence" "$second" "$new_reply"
  assert_instructions
  write_instructions instructions.before.json instructions.seeded.json
  read_instructions | jq -e --slurpfile before instructions.before.json --slurpfile seen instructions.seeded.json '
    .text == $before[0].text and .version > $seen[0].version' >/dev/null || fail 'could not restore instructions'
  while IFS= read -r mapping; do
    provider "/$mapping" -X DELETE >/dev/null || fail 'could not remove provider mapping'
  done <mapping-ids
  echo 'kind upgrade probe: data survived, conversation continued, and instructions restored'
fi
