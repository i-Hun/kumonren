# shellcheck shell=bash
# The personal agent on an installation without a launcher, then the same
# conversation after the launcher is back. kind/smoke.sh sources it in a
# subshell and defines `kube`, `tunnel` and `provider_admin`.
set -euo pipefail
id="$(date +%s)-$RANDOM"

fail() { echo "no sandbox smoke: $*" >&2; exit 1; }
. ../turns.sh

launcher_enabled=true
set_launcher() { # true or false: installs it or removes it, and finds the new hub
  local old
  old="$(kube get pods -l app.kubernetes.io/component=hub -o name)"
  launcher_enabled=false
  helm upgrade kumonren ../helm/kumonren --kube-context kind-kumonren --namespace kumonren \
    --reuse-values --wait --timeout 2m --set "launcher.enabled=$1" >/dev/null
  launcher_enabled=$1
  # The names are separate arguments.
  # shellcheck disable=SC2086
  kube wait --for=delete $old --timeout 60s >/dev/null 2>&1 ||
    [ -z "$(kube get $old --ignore-not-found -o name)" ]
  tunnel kumonren-hub 4001 4000 /healthz
}
cleanup() {
  local status=$?
  provider_admin POST /__admin/mappings/reset "{}" >/dev/null || status=1
  [[ $launcher_enabled == true ]] || set_launcher true || status=1
  exit "$status"
}
trap cleanup EXIT

requests() { # QUESTION [TEXT]: how many model requests have both
  provider_admin POST /__admin/requests/count "$(jq -nc --arg question "$1-$id" --arg text "${2:-}" '
    {method:"POST", urlPath:"/v1/chat/completions", bodyPatterns:[
      {contains:$question}, (if $text != "" then {contains:$text} else empty end)]}')" |
    jq -er .count
}

told_of() { # QUESTION TOOL: how many of its model requests offered the tool
  # By the name of the tool: other tools have words such as "edit" in their arguments.
  provider_admin POST /__admin/requests/count "$(jq -nc --arg question "$1-$id" \
    --arg path "\$.tools[?(@.function.name == '$2')]" '
    {method:"POST", urlPath:"/v1/chat/completions", bodyPatterns:[
      {contains:$question}, {matchesJsonPath:$path}]}')" |
    jq -er .count
}

set_launcher false
[[ -z "$(kube get deployment kumonren-launcher --ignore-not-found -o name)" ]] ||
  fail 'the launcher is still there'
echo 'ok: the installation has no launcher'

stub board '' tasks "{\"action\":\"add\",\"title\":\"board-$id\"}"
stub board "] board-$id"
ask no-sandbox board
answered board
echo 'ok: without a launcher the agent put a task on its board and answered'

# Before the next question: its call of bash stays in the requests of its turn.
(($(requests board) > 0)) || fail 'the model got no request'
(($(told_of board tasks) > 0)) || fail 'the check for a tool finds nothing'
for tool in bash write edit view_image; do
  [[ $(told_of board "$tool") == 0 ]] || fail "the model was told of $tool"
done
echo 'ok: the model was not told of bash, write, edit or view_image'

stub program '' bash '{"command":"true"}'
stub program 'unknown tool'
ask no-sandbox program
answered program
echo 'ok: a call of bash was refused as an unknown tool'

set_launcher true
# The command prints a text that its arguments do not have.
# shellcheck disable=SC2016
stub sandboxed '' bash '{"command":"echo sandbox-$((40+2))"}'
stub sandboxed sandbox-42
ask no-sandbox sandboxed
answered sandboxed
(($(told_of sandboxed bash) > 0)) || fail 'the check for bash finds nothing'
echo 'ok: with the launcher back, the same conversation ran a command in its sandbox'
