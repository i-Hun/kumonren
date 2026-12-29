# shellcheck shell=sh
# Shared by the checks of the Compose stand: source it in this directory.
fail() { echo "$1" >&2; exit 1; }
admin() { docker compose exec -T provider curl -fsS "$@" >/dev/null; }

provider_calls() {
  count="$(docker compose exec -T provider curl -fsS -X POST \
    http://127.0.0.1:8080/__admin/requests/count \
    -H 'content-type: application/json' \
    -d '{"method":"POST","urlPath":"/v1/chat/completions"}' |
    sed -n 's/.*"count"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p')"
  case "$count" in
    '' | *[!0-9]*) fail "no count of provider calls" ;;
  esac
  echo "$count"
}

normal=
for file in provider/*.json; do
  grep -q '"bodyPatterns"' "$file" || normal="$file"
done
[ -n "$normal" ] || fail "no normal answer for the first model request"
# The stand-in answers the next model request after $2 milliseconds, once.
# $1 names the scenario; its state stays until the mappings are reset.
slow_first_answer() {
  admin -X POST http://127.0.0.1:8080/__admin/mappings -d "$(sed \
    -e 's/"priority": 5,/"priority": 1, "scenarioName": "'"$1"'", "requiredScenarioState": "Started", "newScenarioState": "after-first",/' \
    -e 's/"status": 200,/"status": 200, "fixedDelayMilliseconds": '"$2"',/' \
    "$normal")"
}
