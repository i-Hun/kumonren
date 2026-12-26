# shellcheck shell=bash
# Two agents of a team with images of their own, and a disk that meets another
# image (ADR-0068). deploy/agent-smoke.sh sources it after its other checks and
# uses their functions. The caller of that also defines:
#   pinned NAME         builds the sandbox image with /etc/kumonren-image saying
#                       made-of-NAME and prints its reference by digest
#   offer IMAGES SIZES  restarts hub and launcher with these lists
# and sets OTHER_DISK to what a stopped disk of the default image does with an
# agent of another one: `works` or `refused`.
: "${OTHER_DISK:?}"

# Each on its own line: the status of a substitution inside a longer word is lost.
data_image="$(pinned data)"
ops_image="$(pinned ops)"
images="data=$data_image,ops=$ops_image"
offer "$images" large=1:1536

skills_api() { # METHOD PATH [BODY]: in the scope of the team
  curl -fsS -m 30 -X "$1" "$KUMONREN_URL/api/v1$2?scope=team/smoke" \
    -H "authorization: Bearer $KUMONREN_TOKEN" -H 'content-type: application/json' ${3:+-d "$3"}
}
save_agent() { # NAME FIELDS: a draft of version 1, sets version and sha256
  local file
  file=$(printf -- '---\nname: %s\ndescription: smoke\ntools: [sandbox]\n%s\n---\nDo it.\n' "$1" "$2")
  version="/skills/$1/versions/1"
  skills_api PUT "$version" "$(jq -nc --arg text "$file" '{files:[{path:"AGENT.md",text:$text}]}')" >/dev/null
  sha256=$(skills_api GET "$version" | jq -er .sha256)
}
publish_agent() { # NAME FIELDS
  local step
  save_agent "$1" "$2"
  for step in submit publish; do
    skills_api POST "$version/steps" "{\"step\":\"$step\",\"sha256\":\"$sha256\"}" >/dev/null
  done
  skills_api PUT "/skills/$1/in-use" '{"version":1,"moves":0}' >/dev/null
}

save_agent "wrong-$id" 'image: unlisted'
skills_api GET "$version" | jq -e '.findings == [{file:"AGENT.md",code:"image_unknown",detail:"unlisted"}]' >/dev/null ||
  fail 'the check accepted an image that is not listed'
! skills_api POST "$version/steps" "{\"step\":\"submit\",\"sha256\":\"$sha256\"}" >/dev/null 2>&1 ||
  fail 'an agent with an unlisted image went to review'
echo 'ok: an image that is not listed stops the check of the agent file'

# Publishing takes a lead, and an administrator may give that role to himself.
members_api() { # [PATH CURL ARGUMENTS]
  curl -fsS -m 30 "$KUMONREN_URL/api/v1/teams/smoke/members${1:-}" \
    -H "authorization: Bearer $KUMONREN_TOKEN" -H 'content-type: application/json' "${@:2}"
}
# The local user is in the team already, or can still be added.
person=$(members_api | jq -ce '[.members[], .candidates[]] | map(select(.id == "local"))[0] // empty')
[[ $(jq -r '.role // empty' <<<"$person") == lead ]] ||
  members_api /local -X PUT \
    -d "$(jq -c '{role:"lead", seen}' <<<"$person")" >/dev/null || fail 'no lead of the team'

publish_agent "data-$id" $'image: data\nsize: large'
publish_agent "ops-$id" 'image: ops'

# The model calls the command and answers only when its result holds the text.
command_of() { # QUESTION COMMAND EXPECTED
  stub "$1" '' bash "$(jq -nc --arg command "$2" '{command:$command}')"
  stub "$1" "$3"
}
message() { # QUESTION AGENT
  jq -nc --arg text "$1-$id" --arg agent "team/smoke/$2" '{text:$text,agent:$agent}'
}
# The text that the command prints is not part of its own words.
looks="printf '%s:%s' \"\$(cat /etc/kumonren-image)\" $id"
for name in data ops; do
  command_of "made-$name" "$looks" "made-of-$name:$id"
  session="made-$name-$id"
  team_api /messages -H "idempotency-key: made-$name-$id" -d "$(message "made-$name" "$name-$id")" >/dev/null
  team_turn "done"
  jq -e --arg text "made-$name-$id" '(.answer | fromjson) == {text:$text}' <<<"$turn" >/dev/null || fail "$turn"
done
echo 'ok: two agents of the team worked in images of their own'

# The personal sandbox was made with the default image and keeps its disk.
start_sandbox
shell "echo kept-$id > disk-$id" >/dev/null
personal_ask() { # QUESTION EXPECTED: of the data agent in a new conversation
  command_of "$1" "printf '%s:' \"\$(cat /etc/kumonren-image)\"; cat disk-$id" "$2"
  session="$1-$id"
  hub_api /messages -H "idempotency-key: $1-$id" -d "$(message "$1" "data-$id")" >/dev/null
  answered "$1"
}
personal_ask disk-running 'the sandbox refused: other_image'
echo 'ok: a running sandbox of another image is refused'
launcher POST /stop >/dev/null
wait_state stopped 60
case $OTHER_DISK in
  works)
    personal_ask disk-stopped "made-of-data:kept-$id"
    echo 'ok: the disk works with the other image, and its files are there' ;;
  refused)
    personal_ask disk-stopped 'the sandbox refused: other_image'
    echo 'ok: the disk is refused with another image, and it says why' ;;
  *) fail "OTHER_DISK is $OTHER_DISK" ;;
esac
launcher POST /stop >/dev/null
wait_state stopped 60
start_sandbox
[[ $(shell "cat disk-$id") == "kept-$id" ]] || fail 'the disk lost its file'
shell "rm disk-$id" >/dev/null
offer '' ''
