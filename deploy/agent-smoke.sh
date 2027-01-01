# shellcheck shell=bash
# Keep the caller's EXIT trap: compose restores the hub, kind closes its tunnels.
(
set -euo pipefail
: "${KUMONREN_URL:?}" "${KUMONREN_TOKEN:?}" "${LAUNCHER_URL:?}" "${LAUNCHER_TOKEN:?}"
# The caller also defines `hub_operator`, the operator commands of the hub, and
# `allow HOSTS`, which sets the ceiling of the hosts of sandboxes.
id="$(date +%s)-$RANDOM"
proof="proof-$id"

fail() { echo "agent smoke: $*" >&2; exit 1; }
launcher() { # METHOD [SUFFIX] [BODY]
  curl -fsS -m 90 -X "$1" "$LAUNCHER_URL/v1/sandboxes/local${2:-}" \
    -H "authorization: Bearer $LAUNCHER_TOKEN" -H 'content-type: application/json' -d "${3:-{\}}"
}
# An unknown outcome of a start is no failure: the launcher lets a caller ask
# again, and the engine does so up to three times.
start_sandbox() {
  local reply attempt
  for attempt in 1 2 3; do
    reply=$(curl -sS -m 90 -w ' %{http_code}' -X PUT "$LAUNCHER_URL/v1/sandboxes/local" \
      -H "authorization: Bearer $LAUNCHER_TOKEN") || return 1
    [[ $reply == ' 204' ]] && return
    echo "start $attempt: $reply" >&2
    [[ $reply == '{"error":"outcome_unknown"} 503' ]] || return 1
    sleep 1
  done
  return 1
}
shell() {
  launcher POST /commands "$(jq -nc --arg c "$1" '{command:$c, timeout_seconds:10}')" |
    jq -er 'select(.exit_code == 0 and .timed_out == false and .cut == false) | .output'
}
# The lists of hosts, as the local user, who is the administrator.
hosts_changed=''
hosts_api() { # METHOD PATH [CURL ARGUMENTS]
  curl -fsS -m 15 -o /dev/null -X "$1" "$KUMONREN_URL/api/v1$2" \
    -H "authorization: Bearer $KUMONREN_TOKEN" "${@:3}"
}
set_hosts() { # PATH [HOST...]
  hosts_api PUT "$1" -H 'content-type: application/json' \
    -d "$(jq -nc '{hosts: $ARGS.positional}' --args "${@:2}")"
}
cleanup() {
  local status=$?
  # The lists and the ceiling go back to what they were: none.
  if [[ $hosts_changed ]]; then
    hosts_api DELETE /teams/smoke/sandbox-hosts || status=1
    hosts_api DELETE /sandbox-hosts || status=1
  fi
  provider_admin POST /__admin/mappings/reset "{}" >/dev/null || status=1
  start_sandbox && shell "rm -f $proof runs-$id ticks-$id went-on-$id busy-$id" >/dev/null || status=1
  launcher POST /stop >/dev/null || status=1
  [[ ! $hosts_changed ]] || allow '' || status=1
  exit "$status"
}
trap cleanup EXIT

. ../turns.sh
# Without a memory engine or web search, before any sandbox starts: a fact told
# in one conversation is read back in another one, and the agent is told how the
# operator turns on the web.
stub retain '' remember "{\"text\":\"orchid-$id\"}"
stub retain 'remembered, id:'
ask first-memory retain
answered retain
stub retrieve './deploy/compose/web.sh on' recall '{"query":"Which flower?"}'
stub retrieve "orchid-$id"
ask next-memory retrieve
answered retrieve
echo 'ok: the agent remembers in a new conversation and knows how to turn on the web'

wait_file() {
  local deadline=$((SECONDS + 90))
  while (( SECONDS < deadline )); do
    if [[ $(shell "if test -s $1; then echo ready; fi") == ready ]]; then return; fi
    sleep 0.5
  done
  fail "$1 did not appear"
}
wait_state() { # STATE SECONDS
  local deadline=$((SECONDS + $2)) state
  while (( SECONDS < deadline )); do
    state=$(launcher GET | jq -r .state)
    [[ $state != "$1" ]] || return 0
    sleep 0.5
  done
  fail "the sandbox is $state, not $1"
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

# A table goes in with the question, and the agent gives a changed copy back.
# The bytes that are no text show that nothing on the way takes them for one.
files() { # PATH [CURL ARGUMENTS]
  curl -sS -m 30 "$KUMONREN_URL/api/v1/sessions/$session/files$1" \
    -H "authorization: Bearer $KUMONREN_TOKEN" "${@:2}"
}
session="files-$id"
# A body that ends early is no file.
curl -sS -m 3 "$KUMONREN_URL/api/v1/sessions/$session/files?name=cut" -o /dev/null \
  -H "authorization: Bearer $KUMONREN_TOKEN" -H 'content-length: 500' -d cut 2>/dev/null || true
sent=$(mktemp) got=$(mktemp)
{ printf 'a;b\n\000\377'; head -c 200000 /dev/urandom; } > "$sent"
file=$(files '?name=table.csv' --data-binary "@$sent" -H 'content-type: application/octet-stream' | jq -er .id)
stub table '' get_file "{\"file\":\"$file\"}"
ask_with() { # QUESTION FILE_ID
  hub_api /messages -H "idempotency-key: $1-$id" -d "{\"text\":\"$1-$id\",\"files\":[\"$2\"]}" |
    jq -e '.replayed == false' >/dev/null
}
stub table "saved as files/${file:0:12}/table.csv, 200006 bytes" send_file "{\"path\":\"files/${file:0:12}/table.csv\"}"
stub table 'the person can download table.csv, 200006 bytes'
ask_with table "$file"
answered table
# What the agent gave stays as it was, whatever happens to the sandbox.
shell "rm -r files/${file:0:12}" >/dev/null
made=$(files '' | jq -er '.files | select(length == 2) | .[] | select(.turn_id != null) | .id')
files "/$made" -o "$got"
cmp "$sent" "$got" || fail 'the file of the agent has other bytes'
[[ $(files "/$made" -o /dev/null -w '%header{content-disposition} %{content_type}') == \
  "attachment; filename*=UTF-8''table.csv application/octet-stream" ]] || fail 'the download is no attachment'
session="other-$id"
[[ $(files "/$made" -o /dev/null -w '%{http_code}') == 404 ]] || fail 'another conversation gave the file'
rm "$sent" "$got"
echo 'ok: the agent got a file with the question and gave one back'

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
# Resume through the hub. An administrative start can hide Stopped from
# the launcher before it releases the interrupted command.
read_back stop resume
ticks=$(shell "wc -l < ticks-$id")
sleep 4
later=$(shell "test ! -e went-on-$id && wc -l < ticks-$id")
[[ $ticks == "$later" ]] || fail 'command continued after Stop'
echo "ok: Stop took $elapsed s; the command stopped and the turn has no answer"

echo 'ok: the next turn in the same session read the file after Stop'

# Background processes. Forget those of earlier runs, so the first one is 1.
shell 'rm -rf .kumonren/jobs' >/dev/null
beats() { # FILE: fails unless it goes on growing
  local before
  before=$(shell "wc -l < $1")
  sleep 3
  (($(shell "wc -l < $1") > before))
}
background() { # COMMAND: the arguments of bash
  jq -nc --arg c "$1" '{command:$c, background:true}'
}
forever() { # FILE
  printf 'while :; do echo >> %s; sleep 0.5; done' "$1"
}

stub serve '' bash "$(background "$(forever "beats-$id")")"
stub serve 'started process 1:' process '{"action":"read","id":1}'
stub serve '[process 1: running]'
ask background serve
answered serve
beats "beats-$id" || fail 'the process ended with its turn'
echo 'ok: a background process outlives its turn and is read'

stub end '' process '{"action":"stop","id":1}'
stub end '[process 1: stopped]'
ask background end
answered end
! beats "beats-$id" || fail 'the process goes on after its stop'
echo 'ok: the agent stopped the process'

stub follow '' bash "$(background "$(forever "more-$id")")"
stub follow 'started process 2:' process '{"action":"wait","id":2,"timeout":500}'
ask background follow
wait_file "more-$id"
turn_id=$(latest | jq -er .turn_id)
start=$SECONDS
hub_api "/turns/$turn_id/stop" -X POST >/dev/null
wait_turn stopped "$((start + 45))"
launcher GET | jq -e '.state == "stopped"' >/dev/null || fail 'processes may run after Stop'

stub lost '' bash '{"command":"true"}'
stub lost 'process 2 was lost'
ask background lost
answered lost
! beats "more-$id" || fail 'the process went on after Stop of its turn'
shell "rm -rf .kumonren/jobs beats-$id more-$id" >/dev/null
echo 'ok: Stop of a turn ended the process, and the agent was told'

# A new launcher cannot know what already runs, so begin with a stopped sandbox.
launcher POST /stop
wait_state stopped 30
idle 6
start_sandbox
# A start keeps the sandbox for a while. The end of a command ends that.
shell 'true' >/dev/null
stub busy '' bash "{\"command\":\"sleep 15; echo done > busy-$id\"}"
stub busy call-bash-
ask idle busy
answered busy
[[ $(shell "cat busy-$id") == "done" ]] || fail 'a stop interrupted a running command'
echo 'ok: a command longer than the idle limit ran to its end'
wait_state stopped 40
echo 'ok: the unused sandbox stopped by itself'
start=$SECONDS
read_back idle awake
echo "ok: the next turn started it and read the file, $((SECONDS - start)) s in all"

# Commands that come about when the sandbox stops: each runs or is refused, and
# none is interrupted. They seldom hit the very moment; the tests of
# packages/sandbox do.
asleep=0
for pause in 6.3 6.9 7.5 8.1; do
  shell 'true' >/dev/null
  sleep "$pause"
  reply=$(curl -sS -m 90 -X POST "$LAUNCHER_URL/v1/sandboxes/local/commands" \
    -H "authorization: Bearer $LAUNCHER_TOKEN" -H 'content-type: application/json' \
    -d '{"command":"sleep 1; echo fine","timeout_seconds":10}')
  case $reply in
    *'"output":"fine\n"'*) ;;
    '{"error":"not_running"}') asleep=$((asleep + 1)); start_sandbox ;;
    *) fail "a command during a stop: $reply" ;;
  esac
done
((asleep > 0)) || fail 'no command met a stopped sandbox'
echo "ok: commands about the time of a stop, $asleep refused, none interrupted"

# The command below may go on without its launcher, so the new one must wait.
launcher POST /commands '{"command":"sleep 60","timeout_seconds":60}' >/dev/null 2>&1 &
sleep 1
idle 7
sleep 15
wait_state running 5
echo 'ok: a new launcher does not stop a sandbox that may still be busy'
idle

# The team agent: a turn works in a sandbox of its own, which the hub removes.
# `team` is safe to repeat.
hub_operator team local smoke local >/dev/null
team_api() {
  local path=$1
  shift
  curl -fsS -m 10 "$KUMONREN_URL/api/v1/teams/smoke/sessions/$session$path" \
    -H "authorization: Bearer $KUMONREN_TOKEN" -H 'content-type: application/json' "$@"
}
team_ask() { # SESSION QUESTION
  session="$1-$id"
  team_api /messages -H "idempotency-key: $2-$id" -d "{\"text\":\"$2-$id\"}" |
    jq -e '.replayed == false' >/dev/null
}
team_turn() { # STATE: waits for it and sets turn_id
  local state deadline=$((SECONDS + 150))
  while (( SECONDS < deadline )); do
    turn=$(team_api '' | jq -ce '.messages[-1].turn')
    state=$(jq -r .state <<<"$turn")
    if [[ $state == "$1" ]]; then turn_id=$(jq -er .turn_id <<<"$turn"); return; fi
    [[ $state == running || $state == stopping ]] || fail "$session: $turn"
    sleep 1
  done
  fail "$session: timed out waiting for $1"
}
turn_sandbox() { # STATE: of the sandbox of the turn $turn_id
  local state deadline=$((SECONDS + 90)) name="t-${turn_id:0:17}"
  while (( SECONDS < deadline )); do
    state=$(curl -fsS -m 90 "$LAUNCHER_URL/v1/sandboxes/$name" \
      -H "authorization: Bearer $LAUNCHER_TOKEN" | jq -r .state)
    [[ $state != "$1" ]] || return 0
    sleep 0.5
  done
  fail "the sandbox of turn $turn_id is $state, not $1"
}
team_file="team-$proof"

stub team-write '' write "{\"path\":\"$team_file\",\"content\":\"secret $id\"}"
stub team-write "bytes to $team_file"
team_ask team-first team-write
team_turn "done"
jq -e --arg text "team-write-$id" '(.answer | fromjson) == {text:$text}' <<<"$turn" >/dev/null || fail "$turn"
turn_sandbox absent
echo 'ok: the team agent wrote a file, and its sandbox is gone'

# The required text is printed by the command and is not part of its arguments.
stub team-look '' bash "{\"command\":\"test ! -e $team_file && printf 'fresh-%s' $id\"}"
stub team-look "fresh-$id"
team_ask team-first team-look
team_turn "done"
turn_sandbox absent
echo 'ok: the next team turn did not find the file'

start_sandbox
[[ $(shell "test ! -e $team_file && echo clean") == clean ]] || fail 'the personal sandbox has the file of the team'
echo 'ok: the personal sandbox does not have the file of the team'

stub team-long '' bash '{"command":"sleep 60"}'
team_ask team-stop team-long
team_turn running
turn_sandbox running
team_api "/turns/$turn_id/stop" -X POST >/dev/null
team_turn stopped
turn_sandbox absent
echo 'ok: Stop of a team turn removed its sandbox'

# Another model than the allowed one answers after a command: the turn fails.
stub team-fail '' bash '{"command":"true"}'
provider_admin POST /__admin/mappings "$(jq -nc --arg question "team-fail-$id" '
  {priority:1, request:{method:"POST",urlPath:"/v1/chat/completions",bodyPatterns:[
    {contains:$question}, {contains:("call-bash-" + $question)}]},
   response:{status:200,headers:{"content-type":"application/json"},jsonBody:{
     model:"another-model", usage:{prompt_tokens:100,completion_tokens:10},
     choices:[{message:{role:"assistant",content:"no"}}]}}}')" >/dev/null
team_ask team-fail team-fail
team_turn failed
turn_sandbox absent
echo 'ok: a failed team turn removed its sandbox'

# The hosts of sandboxes: the operator sets the ceiling, an administrator narrows
# it for a team and for everyone else. A change holds for the next command.
last_action() { # prints the id of the newest entry of the action log
  local after=0 page
  while page=$(hub_operator audit "$after") && (($(wc -l <<<"$page") > 1)); do
    after=$(tail -n 1 <<<"$page" | cut -d ' ' -f 1)
  done
  echo "$after"
}
logged() { # AFTER PATTERN: an entry after this id comes some seconds later
  local after page deadline=$((SECONDS + 60))
  while ((SECONDS < deadline)); do
    after=$1
    while page=$(hub_operator audit "$after") && (($(wc -l <<<"$page") > 1)); do
      ! grep -q -- "$2" <<<"$page" || return 0
      after=$(tail -n 1 <<<"$page" | cut -d ' ' -f 1)
    done
    sleep 2
  done
  return 1
}
# A turn whose command asks https://$outside/. The model answers only when the
# command said what is wanted.
reach() { # team|personal NAME reached|refused
  local question="hosts-$2" command
  command="curl -sSf -m 15 -o /dev/null https://$outside/ && printf 'reached:%s' $question-$id || printf 'refused:%s' $question-$id"
  stub "$question" '' bash "$(jq -nc --arg command "$command" '{command:$command}')"
  stub "$question" "$3:$question-$id"
  if [[ $1 == team ]]; then
    team_ask "$question" "$question"
    team_turn "done"
  else
    ask "$question" "$question"
    answered "$question"
  fi
}
# When the main process of the personal sandbox started: a restart changes it.
born() { shell "cut -d ' ' -f 22 /proc/1/stat"; }

hosts_changed=yes
outside=hex.pm
allow "$outside"
set_hosts /teams/smoke/sandbox-hosts "$outside"
set_hosts /sandbox-hosts
start_sandbox
since=$(born)
mark=$(last_action)

reach team team-first reached
reach personal mine-first refused
echo 'ok: the team reached the host of its list, and the personal agent did not'
logged "$mark" "sandbox\.network  sandbox/local  denied  host=${outside//./\\.}" ||
  fail 'the refusal is not in the action log'
echo 'ok: the refusal is in the action log'
# The team reached the host: once an hour, so the entry may be an older one.
logged 0 "sandbox\.connect  sandbox/.*  allowed  host=${outside//./\\.}" ||
  fail 'the connection that passed is not in the action log'
echo 'ok: the connection that passed is in the action log'

set_hosts /sandbox-hosts "$outside"
set_hosts /teams/smoke/sandbox-hosts
reach personal mine-second reached
reach team team-second refused
echo 'ok: the next turn got the changed list'
set_hosts /sandbox-hosts
reach personal mine-third refused
[[ $(born) == "$since" ]] || fail 'the personal sandbox restarted'
echo 'ok: a host taken off the list was closed, without a restart of the sandbox'

# A wildcard stands for one label: the proxy of a sandbox has to read it so.
# Without a list of its own the personal agent gets the ceiling as it is written.
hosts_api DELETE /sandbox-hosts
allow '*.hex.pm,*.amazonaws.com'
outside=repo.hex.pm reach personal mine-label reached
outside=hex.pm reach personal mine-bare refused
outside=s3.amazonaws.com reach personal mine-single reached
outside=s3.us-east-1.amazonaws.com reach personal mine-deeper refused
echo 'ok: a wildcard let through one label and no more'

# The runtime has to take a private name within a wildcard, and a rule with a
# port must not open another one.
allow '*.hex.pm,private:repo.hex.pm,hex.pm:8443'
outside=repo.hex.pm reach personal mine-private reached
outside=builds.hex.pm reach personal mine-beside reached
outside=hex.pm reach personal mine-port refused
echo 'ok: a private name within a wildcard and a rule with a port were taken'

. ../choice-smoke.sh
trap - EXIT
cleanup
)
