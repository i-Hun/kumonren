# shellcheck shell=bash
# Triggers end to end, after agent-smoke.sh, which makes the team
# `smoke` and whose caller defines `provider_admin`: a script in a real sandbox
# wakes the agent only on a difference, an event of a program reaches a
# conversation that is there, a team splits the work of an event, and the agent
# schedules work itself.
(
set -euo pipefail
: "${KUMONREN_URL:?}" "${KUMONREN_TOKEN:?}"
id="$(date +%s)-$RANDOM"
fail() { # LABEL [DIAGNOSTIC]
  local reason=$1
  shift
  printf 'trigger smoke: %s\n' "${*:-$reason}" >&2
  printf '::error file=deploy/trigger-smoke.sh::trigger smoke assertion: %s\n' "${reason// /-}" >&2
  exit 1
}
trap 'provider_admin POST /__admin/mappings/reset "{}" >/dev/null' EXIT
. ../turns.sh

api() { # PATH [CURL ARGUMENTS]
  curl -fsS -m 15 "$KUMONREN_URL$1" -H "authorization: Bearer $KUMONREN_TOKEN" \
    -H 'content-type: application/json' "${@:2}"
}
# How many model requests held this text.
requests() {
  provider_admin POST /__admin/requests/count "$(jq -nc --arg text "$1" \
    '{method:"POST",urlPath:"/v1/chat/completions",bodyPatterns:[{contains:$text}]}')" |
    jq -er .count
}
made() { # JSON of a new trigger
  api /api/v1/triggers -d "$1"
}
# Waits for the first run of the trigger and sets `ran` to its conversation.
sent() { # TRIGGER_ID [DEADLINE]
  local deadline=${2:-$((SECONDS + 60))} run
  while ((SECONDS < deadline)); do
    run=$(api "/api/v1/triggers/$1/runs" | jq -c '.runs[0] // {}')
    case $(jq -r '.state // ""' <<<"$run") in
      sent) ran=$(jq -er .conversation <<<"$run"); return ;;
      refused) fail 'trigger run refused' "$run" ;;
    esac
    sleep 1
  done
  fail 'trigger did not run' "trigger $1: no sent run before the deadline"
}
# Waits until the last turn of `session` has this text in its answer.
says() { # TEXT
  local deadline=$((SECONDS + 150))
  while ((SECONDS < deadline)); do
    turn=$(latest)
    case $(jq -r .state <<<"$turn") in
      done)
        jq -e --arg text "$1" '.answer | fromjson | .text | contains($text)' \
          <<<"$turn" >/dev/null && return
        ;;
      failed | stopped) fail 'trigger conversation did not finish' "$session: $turn" ;;
    esac
    sleep 1
  done
  fail 'trigger answer timed out' "$session: no answer with $1"
}
soon() { date -u -d '+3 seconds' +%Y-%m-%dT%H:%M:%SZ; }
once() { # NAME SCRIPT: sets `session` to the conversation of its run
  local trigger
  trigger=$(made "$(jq -nc --arg name "$1" --arg prompt "$1-$id" --arg script "$2" \
    --arg at "$(soon)" '{name:$name,prompt:$prompt,at:$at,script:$script}')" | jq -er .id)
  sent "$trigger"
  session=$ran
}

once quiet "printf 'calm-%s' $id"
says "calm-$id"
count=$(requests "quiet-$id")
[[ $count == 0 ]] || fail 'quiet script called the model'
echo 'ok: a script that found nothing called no model'

stub alarm "full-$id"
once alarm "printf 'full-%s' $id; exit 3"
says "alarm-$id"
count=$(requests 'The script ended with 3')
[[ $count != 0 ]] || fail 'model did not read the script'
echo 'ok: a script that found a difference woke the agent with what it printed'

# An event wakes the agent in a conversation that is there.
stub home ''
ask home home
answered home
stub wake "order-$id"
hook=$(made "$(jq -nc --arg prompt "wake-$id" --arg here "home-$id" \
  '{name:"Orders",prompt:$prompt,conversation:$here,event:{check:"token",header:"x-token"}}')")
send_event() { # TEXT: prints the status
  local path secret
  path=$(jq -er .path <<<"$hook") || return
  secret=$(jq -er .secret <<<"$hook") || return
  curl -sS -m 15 -o /dev/null -w '%{http_code}' "$KUMONREN_URL$path" \
    -H "x-token: $secret" --data-binary "$1"
}
status=$(send_event "order-$id is late")
[[ $status == 202 ]] || fail 'event not accepted' "event HTTP status: $status"
sent "$(jq -er .id <<<"$hook")"
[[ $ran == "home-$id" ]] || fail 'event changed conversation' "the event began $ran"
session=$ran
says "wake-$id"
status=$(send_event "order-$id is late")
[[ $status == 202 ]] || fail 'repeated event not accepted' "repeat HTTP status: $status"
sleep 4
count=$(hub_api '' | jq '.messages | length')
[[ $count == 2 ]] || fail 'repeated event made a second message'
echo 'ok: an event woke the agent in its conversation, once'

# An event for a team: the lead splits it, two executors work at the same time
# and the lead answers in the conversation of the event.
team_api() {
  api "/api/v1/teams/smoke/sessions/lead-$id$1" "${@:2}"
}
# Before the message: the turn may ask the model at once.
stub begin ''
team_api /messages -H "idempotency-key: begin-$id" -d "{\"text\":\"begin-$id\"}" >/dev/null
# The stubs of the parts first: a request of the lead holds their words too, and
# the newest stub that fits wins.
stub part-a ''
stub part-b ''
stub incident '' split_task "$(jq -nc --arg a "part-a-$id" --arg b "part-b-$id" \
  '{parts:[{title:"A",instructions:$a,agent:""},{title:"B",instructions:$b,agent:""}],wait_minutes:5}')"
stub incident 'Results of the parts that you split off'
hook=$(made "$(jq -nc --arg prompt "incident-$id" --arg here "lead-$id" \
  '{name:"Incident",team:"smoke",prompt:$prompt,conversation:$here,
    event:{check:"token",header:"x-token"}}')")
team_latest() { team_api '' | jq -ce '.messages[-1].turn'; }
team_done() { # TEXT
  local deadline=$((SECONDS + 240))
  while ((SECONDS < deadline)); do
    turn=$(team_latest)
    case $(jq -r .state <<<"$turn") in
      done)
        jq -e --arg text "$1" '.answer | fromjson | .text | contains($text)' \
          <<<"$turn" >/dev/null && return
        ;;
      failed | stopped) fail 'team conversation did not finish' "$turn" ;;
    esac
    sleep 1
  done
  fail 'team answer timed out' "the team conversation has no answer with $1"
}
team_done "begin-$id"
status=$(send_event "disk of $id")
[[ $status == 202 ]] || fail 'team event not accepted' "team event HTTP status: $status"
sent "$(jq -er .id <<<"$hook")"
team_done "incident-$id"
part_a=$(requests "part-a-$id")
part_b=$(requests "part-b-$id")
[[ $part_a != 0 && $part_b != 0 ]] || fail 'a team executor did not work'
count=$(api /api/v1/teams/smoke/board | jq --arg a A --arg b B \
  '[.tasks[] | select(.title == $a or .title == $b)] | length')
[[ $count -ge 2 ]] || fail 'team cards missing'
echo 'ok: a team split the work of an event into cards and answered in its conversation'

schedule_stubs() { # QUESTION WAKE NAME REQUIRED_TEXT: sets schedule_args
  schedule_args=$(jq -nc --arg name "$3" --arg prompt "$2-$id" \
    --arg at "$(date -u -d '+90 seconds' +%Y-%m-%dT%H:%M:%SZ)" \
    '{action:"add",name:$name,prompt:$prompt,at:$at,here:true}')
  stub "$1" "$4" schedule "$schedule_args"
  # Newer stubs of the same priority win: match the successful result, then
  # the actual wake (its prompt already appeared in the tool arguments).
  stub "$1" 'scheduled, id: '
  stub "$2" 'Started by the trigger'
}
schedules() { # WAKE
  api /api/v1/triggers | jq -c --arg prompt "$1-$id" '[.triggers[] | select(.prompt == $prompt)]'
}
scheduled() { # WAKE: sets trigger to the id of the schedule for this conversation
  local found
  found=$(schedules "$1")
  trigger=$(jq -r --arg here "$session" '
    if length == 1 and .[0].conversation == $here then .[0].id // empty else empty end
  ' <<<"$found")
  [[ -n $trigger ]] || fail 'schedule missing or in the wrong conversation' "$session: $found"
}
woke() { # SESSION TRIGGER_ID WAKE DEADLINE
  session=$1
  sent "$2" "$4"
  [[ $ran == "$session" ]] || fail 'scheduled wake changed conversation' "expected $session, got $ran"
  answered "$3" "$4"
}

# Full is the default: the first turn finishes without an approval.
schedule_stubs plan-full later-full 'Full schedule' ''
ask plan-full plan-full
answered plan-full
scheduled later-full
full_session=$session full_trigger=$trigger full_wake_by=$((SECONDS + 150))

# A fresh conversation records Limited from the exact words of its user.
limited_question='Use Limited mode and schedule a wake'
mode_args=$(jq -nc --arg quote "$limited_question-$id" '{mode:"limited",quote:$quote}')
stub "$limited_question" '' conversation_mode "$mode_args"
schedule_stubs "$limited_question" later-limited 'Limited schedule' 'recorded: it holds in this conversation'
ask plan-limited "$limited_question" plan-limited
wait_turn waiting "$((SECONDS + 150))"
valid=$(jq -r --argjson args "$schedule_args" '
  def present: type == "string" and length > 0;
  try ((.turn_id | present) and .approval.tool == "schedule" and (.approval.id | present)
    and (.approval.action_digest | test("^sha256:[0-9a-f]{64}$"))
    and (.approval.arguments | fromjson) == $args) catch false
' <<<"$turn")
[[ $valid == true ]] || fail 'invalid schedule approval' "$session: $turn"
found=$(schedules later-limited)
[[ $found == '[]' ]] || fail 'schedule created before approval' "$session: $found"
card="/turns/$(jq -er .turn_id <<<"$turn")/approvals/$(jq -er .approval.id <<<"$turn")"
hub_api "$card" -d "$(jq -c '{decision:"approve",action_digest:.approval.action_digest}' <<<"$turn")" >/dev/null
# The approved turn can still read as waiting until an engine takes it again.
deadline=$((SECONDS + 60))
while :; do
  turn=$(latest)
  state=$(jq -r .state <<<"$turn")
  [[ $state == waiting ]] || break
  ((SECONDS < deadline)) || fail 'approved schedule did not resume' "$session: $turn"
  sleep 1
done
answered "$limited_question"
scheduled later-limited
limited_session=$session limited_trigger=$trigger limited_wake_by=$((SECONDS + 150))

woke "$full_session" "$full_trigger" later-full "$full_wake_by"
echo 'ok: Full scheduled without approval and was woken by the trigger'
woke "$limited_session" "$limited_trigger" later-limited "$limited_wake_by"
echo 'ok: Limited scheduled after approval and was woken by the trigger'
)
