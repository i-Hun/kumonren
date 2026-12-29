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
fail() { echo "trigger smoke: $*" >&2; exit 1; }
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
sent() { # TRIGGER_ID
  local deadline=$((SECONDS + 60)) run
  while ((SECONDS < deadline)); do
    run=$(api "/api/v1/triggers/$1/runs" | jq -c '.runs[0] // {}')
    case $(jq -r '.state // ""' <<<"$run") in
      sent) ran=$(jq -er .conversation <<<"$run"); return ;;
      refused) fail "the run was refused: $run" ;;
    esac
    sleep 1
  done
  fail "the trigger did not run"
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
      failed | stopped) fail "$session: $turn" ;;
    esac
    sleep 1
  done
  fail "$session: no answer with $1"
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
[[ $(requests "quiet-$id") == 0 ]] || fail 'a script that ended with 0 called the model'
echo 'ok: a script that found nothing called no model'

stub alarm "full-$id"
once alarm "printf 'full-%s' $id; exit 3"
says "alarm-$id"
[[ $(requests 'The script ended with 3') != 0 ]] || fail 'the model did not read the script'
echo 'ok: a script that found a difference woke the agent with what it printed'

# An event wakes the agent in a conversation that is there.
stub home ''
ask home home
answered home
stub wake "order-$id"
hook=$(made "$(jq -nc --arg prompt "wake-$id" --arg here "home-$id" \
  '{name:"Orders",prompt:$prompt,conversation:$here,event:{check:"token",header:"x-token"}}')")
send_event() { # TEXT: prints the status
  curl -sS -m 15 -o /dev/null -w '%{http_code}' "$KUMONREN_URL$(jq -er .path <<<"$hook")" \
    -H "x-token: $(jq -er .secret <<<"$hook")" --data-binary "$1"
}
[[ $(send_event "order-$id is late") == 202 ]] || fail 'the event was not taken'
sent "$(jq -er .id <<<"$hook")"
[[ $ran == "home-$id" ]] || fail "the event began $ran"
session=$ran
says "wake-$id"
[[ $(send_event "order-$id is late") == 202 ]] || fail 'the repeat was not taken'
sleep 4
[[ $(hub_api '' | jq '.messages | length') == 2 ]] || fail 'a repeated event made a second message'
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
      failed | stopped) fail "the team conversation: $turn" ;;
    esac
    sleep 1
  done
  fail "the team conversation has no answer with $1"
}
team_done "begin-$id"
[[ $(send_event "disk of $id") == 202 ]] || fail 'the event of the team was not taken'
sent "$(jq -er .id <<<"$hook")"
team_done "incident-$id"
[[ $(requests "part-a-$id") != 0 && $(requests "part-b-$id") != 0 ]] || fail 'no executor worked'
[[ $(api /api/v1/teams/smoke/board | jq --arg a A --arg b B \
  '[.tasks[] | select(.title == $a or .title == $b)] | length') -ge 2 ]] || fail 'no cards'
echo 'ok: a team split the work of an event into cards and answered in its conversation'

# The agent schedules work itself, and the run comes.
stub plan '' schedule "$(jq -nc --arg prompt "later-$id" --arg at "$(date -u -d '+90 seconds' +%Y-%m-%dT%H:%M:%SZ)" \
  '{action:"add",name:"Later",prompt:$prompt,at:$at,here:true}')"
stub plan 'scheduled, id: '
# Only the message of the run says that a trigger started it.
stub later 'Started by the trigger'
# A new schedule waits for the person's yes unless they let the agent decide.
ask plan plan
wait_turn waiting "$((SECONDS + 150))"
[[ $(jq -r .approval.tool <<<"$turn") == schedule ]] || fail "no card for the schedule: $turn"
card="/turns/$(jq -er .turn_id <<<"$turn")/approvals/$(jq -er .approval.id <<<"$turn")"
hub_api "$card" -d "$(jq -c '{decision:"approve",action_digest:.approval.action_digest}' <<<"$turn")" >/dev/null
# The turn reads as waiting until an engine takes it again.
deadline=$((SECONDS + 60))
while [[ $(latest | jq -r .state) == waiting ]] && ((SECONDS < deadline)); do sleep 1; done
answered plan
says "later-$id"
echo 'ok: the agent scheduled work and was woken for it'
)
