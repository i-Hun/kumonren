# shellcheck shell=bash
# Backs the stand up, destroys it, restores it and checks what came back. Only for
# a stand that may go: deploy/compose/restore-drill.sh and
# deploy/kind/restore-drill.sh source it after the smoke tests. They set
# KUMONREN_PLATFORM and what its adapter needs, KUMONREN_URL, LAUNCHER_URL and
# SENDS_KEPT: `yes` when the stand-in outlives the stand with its count of sends.
# MORE_SECRETS may name secrets that only this platform has.
# They define:
#   provider_admin METHOD PATH [BODY]   the stand-in for the model and for the
#                                       receiver of `send`, which is its /send
#   secret NAME        a secret of the installation that runs now
#   hub_operator COMMAND...
#   sql STATEMENT
#   pg_text DUMP       prints the dump of a database as SQL
#   stop_engine, start_engine
#   destroy            removes the installation with its data and its secrets
#   prepare            what the operator does by hand before restore.sh
#   reach              opens the ways to the hub and the launcher once more
# Needs jq.
: "${KUMONREN_PLATFORM:?}" "${KUMONREN_URL:?}" "${LAUNCHER_URL:?}" "${SENDS_KEPT:?}"
backup_scripts="$(cd "$(dirname "${BASH_SOURCE[0]}")/backup" && pwd)"
id="$(date +%s)"
drill="$(mktemp -d)"
export KUMONREN_BACKUP_DIR="$drill/backups" KUMONREN_BACKUP_KEEP=2
KUMONREN_TOKEN="$(secret KUMONREN_TOKEN)" LAUNCHER_TOKEN="$(secret LAUNCHER_TOKEN)"
KUMONREN_ENGINE_TOKEN="$(secret KUMONREN_ENGINE_TOKEN)"
team="drill-$id"
# Other people need a company to sign in, so the database gets their sessions by
# hand. The first name is too long for OpenShell.
second="drill-$id-of-a-company-id" diskless="drill-$id-none" late="drill-$id-late"

fail() { echo "restore drill: $*" >&2; exit 1; }
expect() { # WHAT WANTED GOT
  [ "$2" = "$3" ] || fail "$1: expected '$2', got '$3'"
  echo "ok: $1"
}

# The sandboxes, as an administrator.
launcher() { # METHOD NAME [SUFFIX] [BODY]: prints the body and the status
  curl -sS -m 120 -w ' %{http_code}' -X "$1" "$LAUNCHER_URL/v1/sandboxes/$2${3:-}" \
    -H "authorization: Bearer $LAUNCHER_TOKEN" -H 'content-type: application/json' -d "${4:-}"
}
start() { # NAME
  local reply
  for _ in 1 2 3 4 5; do
    reply="$(launcher PUT "$1")"
    [ "$reply" != ' 204' ] || return 0
    sleep 2
  done
  fail "sandbox $1 does not start: $reply"
}
shell() { # NAME COMMAND: prints what the command says
  local reply
  start "$1"
  reply="$(launcher POST "$1" /commands "$(jq -nc --arg c "$2" '{command: $c, timeout_seconds: 20}')")"
  jq -er 'select(.exit_code == 0) | .output' <<<"${reply% 200}" || fail "in sandbox $1: $reply"
}
state() { launcher GET "$1"; }

# The conversations.
stub() { # QUESTION REQUIRED_TEXT [TOOL ARGUMENTS]: teaches the stand-in one reply
  local mapping
  mapping="$(jq -nc --arg question "$1-$id" --arg required "$2" --arg tool "${3:-}" \
    --arg args "${4:-}" '
    ("call-" + $tool + "-" + $question) as $call |
    {priority: 1, request: {method: "POST", urlPath: "/v1/chat/completions", bodyPatterns: [
      {contains: $question},
      (if $required != "" then {contains: $required} else empty end),
      (if $tool != "" then {doesNotMatch: ("(?s).*" + $call + ".*")} else empty end)
    ]}, response: {status: 200, headers: {"content-type": "application/json"}, jsonBody: {
      model: "synthetic-model", usage: {prompt_tokens: 100, completion_tokens: 10},
      choices: [{message: ({role: "assistant"} +
        if $tool == "" then {content: $question}
        else {content: "", tool_calls: [{id: $call, type: "function",
          function: {name: $tool, arguments: $args}}]} end)}]}}}')"
  provider_admin POST /__admin/mappings "$mapping" >/dev/null
}
api() { # PATH [CURL OPTION...]: prints the body and the status
  local path="$1"
  shift
  curl -sS -m 20 -w ' %{http_code}' "$KUMONREN_URL/api/v1/$path" \
    -H "authorization: Bearer $KUMONREN_TOKEN" -H 'content-type: application/json' "$@"
}
session() { echo "sessions/$1-$id"; }
ask() { # QUESTION [KEY]: a session of its own for each question
  local reply
  reply="$(api "$(session "$1")/messages" -H "idempotency-key: ${2:-first}" -d "{\"text\":\"$1-$id\"}")"
  [ "${reply: -4}" = ' 202' ] || fail "question $1: $reply"
}
turns() { # QUESTION: its turns, one JSON list. A message that joined a turn has none.
  local reply
  reply="$(api "$(session "$1")")"
  [ "${reply: -4}" = ' 200' ] || fail "session $1: $reply"
  jq -ce '[.messages[].turn | select(. != null)]' <<<"${reply% 200}"
}
wait_turn() { # QUESTION STATE: waits for it and prints the turn
  local turn found
  for _ in {1..150}; do
    turn="$(turns "$1" | jq -c '.[-1]')"
    found="$(jq -r '.state // "none"' <<<"$turn")"
    if [ "$found" = "$2" ]; then echo "$turn"; return; fi
    case "$found" in none | running | waiting | stopping) sleep 1 ;; *) break ;; esac
  done
  fail "question $1 is not $2: $turn"
}
attach() { # QUESTION NAME: a file into its session, and prints the id
  curl -sS -m 20 "$KUMONREN_URL/api/v1/$(session "$1")/files?name=$2" --data-binary "$2 $id" \
    -H "authorization: Bearer $KUMONREN_TOKEN" -H 'content-type: application/octet-stream' |
    jq -er .id || fail "$2 was not attached"
}
answered() { # QUESTION
  local turn
  turn="$(wait_turn "$1" "done")"
  expect "the answer to $1" "$1-$id" "$(jq -r '.answer | fromjson | .text' <<<"$turn")"
}
answer_card() { # QUESTION TURN: prints the body and the status
  api "$(session "$1")/turns/$(jq -r .turn_id <<<"$2")/approvals/$(jq -r .approval.id <<<"$2")" \
    -d "$(jq -c '{decision: "approve", action_digest: .approval.action_digest}' <<<"$2")"
}
sends() {
  provider_admin POST /__admin/requests/count '{"method":"POST","urlPath":"/send"}' | jq -er .count
}

# The same browser before and after the restore. Never send the bearer token here.
browser() { # PATH [CURL OPTION...]
  local path="$1"
  shift
  curl -sS -m 20 --cookie "$drill/cookies" -H 'content-type: application/json' \
    "$KUMONREN_URL/api/v1/$path" "$@"
}
browser_status() {
  browser me -o /dev/null -w '%{http_code}'
}
sign_in() { # Keeps the cookie and prints the form key.
  jq -Rc '{token: .}' <<<"$KUMONREN_TOKEN" |
    browser browser-session -f --cookie-jar "$drill/cookies" -d @- | jq -er .form_key
}
leave_team() { # FORM_KEY: the local user takes their own role in the team away.
  local members="teams/$team/members" change
  change="$(browser "$members" -f |
    jq -ec '.members[] | select(.id == "local" and .role == "member") | {role: null, seen}')"
  expect "removing the role" 204 "$(browser "$members/local" -X PUT -H "x-form-key: $1" \
    -d "$change" -o /dev/null -w '%{http_code}')"
}
in_team() {
  local rights
  rights="$(hub_operator rights-now)"
  if grep -qx $'role\tteam/'"$team"$'\tlocal\tmember' <<<"$rights"; then echo yes; else echo no; fi
}
other_person() { # NAME: their session, which names their sandbox
  sql "insert into sessions.session (session_id, sandbox_name) values ('$1', '$1')" >/dev/null
}
newest() { find "$KUMONREN_BACKUP_DIR" -maxdepth 1 -name '*Z' | sort | tail -n 1; }

echo "== the state to keep"
stub file '' write "{\"path\":\"kept-$id\",\"content\":\"kept $id\"}"
stub file "bytes to kept-$id"
ask file
answered file
attached="$(attach file attached)"
provider_admin POST /__admin/mappings \
  '{"priority":1,"request":{"method":"POST","urlPath":"/send"},"response":{"status":200,"body":"received"}}' >/dev/null
for question in sent asked; do
  stub "$question" '' send "{\"text\":\"$question $id\"}"
  stub "$question" "call-send-$question-$id"
  ask "$question"
done
before_sends="$(sends)"
card="$(wait_turn sent waiting)"
expect "a yes to the first send" '{"state":"approved","replayed":false} 200' "$(answer_card sent "$card")"
answered sent
expect "the receiver got it" "$((before_sends + 1))" "$(sends)"
open_card="$(wait_turn asked waiting)"
form_key="$(sign_in)"
expect "a browser is signed in" 200 "$(browser_status)"
hub_operator team local "$team" local >/dev/null
expect "the local user is in a team" yes "$(in_team)"
other_person "$second"
other_person "$diskless"
shell "$second" "echo second-$id >mine; mkdir -p deep/er; ln -s ../mine deep/link; chmod 700 deep/er" >/dev/null
launcher POST "$second" /stop >/dev/null
# Without an engine this turn and the message after it stay unfinished.
stub unfinished ''
stop_engine
ask unfinished
ask unfinished second

echo "== a backup, and the world goes on"
"$backup_scripts/backup.sh" full
first="$(newest)"
# A pod of Kubernetes takes a moment to go.
for _ in {1..60}; do
  [ "$(state "$second")" = '{"state":"changing"} 200' ] || break
  sleep 1
done
expect "its sandbox was stopped before and is stopped again" '{"state":"stopped"} 200' "$(state "$second")"
expect "only the owner reads a backup" '700 600' "$(stat -c %a "$first" "$first/db.dump" | xargs)"
start_engine
answered unfinished
stub newer '' write "{\"path\":\"newer-$id\",\"content\":\"newer $id\"}"
stub newer "bytes to newer-$id"
ask newer
answered newer
# This one goes, but the first backup knows it.
expect "a removed file" ' 204' "$(api "$(session file)/files/$attached" -X DELETE)"
late_file="$(attach file late)"
other_person "$late"
shell "$late" "echo late >mine" >/dev/null
"$backup_scripts/backup.sh" full
last="$(newest)"
[ "$first" != "$last" ] || fail "the second backup is not there"
object="$(sed -n 1p "$first/objects.txt")"
[ "$first/objects/$object" -ef "$last/objects/$object" ] || fail "the second backup copied an object again"
expect "the second backup has one object more" 1 \
  "$(comm -13 "$first/objects.txt" "$last/objects.txt" | wc -l)"
pg_text "$last/db.dump" >"$drill/db.sql"
grep -q "kept-$id" "$drill/db.sql" || fail "the dump cannot be read"
for name in KUMONREN_TOKEN LAUNCHER_TOKEN KUMONREN_ENGINE_TOKEN KUMONREN_TURN_KEY KUMONREN_MODEL_KEY \
  ${MORE_SECRETS:-}; do
  word="$(secret "$name")"
  [ -n "$word" ] || fail "there is no $name"
  ! grep -rqF -- "$word" "$KUMONREN_BACKUP_DIR" "$drill/db.sql" || fail "a backup holds $name"
done
echo "ok: no secret in the settings, rights, disks and database of a backup"
shell local "echo lost >lost-$id" >/dev/null
leave_team "$form_key"
expect "the local user left the team" no "$(in_team)"
"$backup_scripts/backup.sh" rights

# The disks are copied after the database. Make that gap wide: the disks of the
# second backup with the database of the first one.
mixed="$drill/mixed"
cp -r "$first" "$mixed"
rm -rf "${mixed:?}/disks" "$mixed/manifest"
cp -r "$last/disks" "$mixed/disks"
# shellcheck disable=SC2016 # for the other shell
bash -euc '. "$1/common.sh"; write_manifest "$2" "$(started_at "$3")"' \
  drill "$backup_scripts" "$mixed" "$first"

echo "== everything is lost"
old_token="$KUMONREN_TOKEN" old_launcher="$LAUNCHER_TOKEN" old_engine="$KUMONREN_ENGINE_TOKEN"
count="$(sends)"
[ "$SENDS_KEPT" = yes ] || count=0
destroy
prepare
"$backup_scripts/restore.sh" "$mixed" --rights "$KUMONREN_BACKUP_DIR/rights.tsv" | tee "$drill/log"

echo "== what came back"
reach
KUMONREN_TOKEN="$(secret KUMONREN_TOKEN)" LAUNCHER_TOKEN="$(secret LAUNCHER_TOKEN)"
told() { expect "$1" 1 "$(grep -cxF -- "$2" "$drill/log" || true)"; }
status() { curl -sS -m 20 -o /dev/null -w '%{http_code}' -H "authorization: Bearer $1" "${@:2}"; }
expect "the old token of the user" 401 "$(status "$old_token" "$KUMONREN_URL/api/v1/$(session file)")"
expect "the old token of the launcher" 401 "$(status "$old_launcher" "$LAUNCHER_URL/v1/sandboxes/local")"
expect "the old token of the engine" 401 \
  "$(status "$old_engine" -X POST "$KUMONREN_URL/internal/v1/turns/claim")"
expect "the old browser" 401 "$(browser_status)"
answered file
answered sent
expect "an attached file" "attached $id 200" "$(api "$(session file)/files/$attached")"
expect "an attached file from after the backup" ' 404' \
  "$(api "$(session file)/files/$late_file" | tail -c 4)"
expect "a file" "kept $id" "$(shell local "cat kept-$id")"
expect "a file that is newer than the database" "newer $id" "$(shell local "cat newer-$id")"
expect "its session is unknown" ' 404' "$(api "$(session newer)" | tail -c 4)"
expect "a file from after the backup" gone "$(shell local "test -e lost-$id || echo gone")"
expect "the disk of another person" "second-$id" "$(shell "$second" 'cat deep/link')"
told "a disk that the database does not know is named" \
  "disk $late: not restored, the database does not know it"
expect "and it is absent" '{"state":"absent"} 200' "$(state "$late")"
told "a session without a copied disk is named" "disk $diskless: not in the backup, it starts empty"
expect "the unfinished turn and the message after it are closed" '["restored","restored"]' \
  "$(turns unfinished | jq -c '[.[].code]')"
expect "the turn that waited for a person is closed" '["restored"]' "$(turns asked | jq -c '[.[].code]')"
expect "a yes to its old question" ' 409' "$(answer_card asked "$open_card" | tail -c 4)"
expect "a role that was taken away after the backup" no "$(in_team)"

# The new engine works, so it would have repeated what it could.
stub after '' read "{\"path\":\"kept-$id\"}"
stub after "1|kept $id"
ask after
answered after
sleep 5
expect "nothing was sent again" "$count" "$(sends)"
seconds="$(sed -n 's/^restored in \([0-9]*\) s$/\1/p' "$drill/log")"
[ -n "$seconds" ] || fail "the restore did not say how long it took"
[ "$seconds" -le 14400 ] || fail "the restore took $seconds s, more than the 4 h recovery target"
rm -rf -- "${drill:?}"
echo "restore drill: ok, restored in $seconds s"
