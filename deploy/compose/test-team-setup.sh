#!/bin/sh
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
umask 077
cat > "$work/compose.env" <<EOF
KUMONREN_VERSION=0.2.0
KUMONREN_PORT=4050
KUMONREN_IMAGE_MIRROR=mirror.example.test/team
KUMONREN_FIRST_ADMINISTRATOR_EMAIL=owner@example.test
KUMONREN_TEAM_SETUP=
KUMONREN_MODEL_URL=https://models.example.test/v1
KUMONREN_MODEL=team-model
KUMONREN_MODEL_PROFILE=guided
KUMONREN_PRICE_VERSION=team-1
KUMONREN_MODEL_TIMEOUT_SECONDS=20
KUMONREN_MAX_OUTPUT_TOKENS=1000
KUMONREN_CONTEXT_TOKENS=64000
KUMONREN_INPUT_PRICE=1000000
KUMONREN_OUTPUT_PRICE=1000000
KUMONREN_BUDGET_MICRO=1000000
KUMONREN_TURN_LIMIT_MICRO=100000
KUMONREN_TURN_REQUEST_LIMIT=12
KUMONREN_DAY_BUDGET_MICRO=5000000
KUMONREN_STALL_RECOVERIES=3
KUMONREN_CA_FILE=$work/private.pem
EOF
for name in POSTGRES_PASSWORD KUMONREN_TOKEN KUMONREN_MODEL_KEY KUMONREN_ENGINE_TOKEN KUMONREN_TURN_KEY \
  KUMONREN_GARAGE_KEY KUMONREN_MCP_SECRET KUMONREN_MCP_SESSION_KEY LAUNCHER_TOKEN KUMONREN_GATE_TOKEN; do
  printf '%s=test-value\n' "$name" >> "$work/compose.env"
done
printf '%s' '-----BEGIN CERTIFICATE-----
private
-----END CERTIFICATE-----' > "$work/private.pem"

compose() {
  env -i HOME="$HOME" PATH="$PATH" docker compose --env-file "$work/compose.env" \
    -f compose.yaml -f team.yaml "$@"
}
compose config --format json > "$work/config.json"
jq -e '
  .services as $s |
  ($s | keys | index("provider") | not) and
  ([$s[] | has("build")] | any | not) and
  ([$s[] | .pull_policy == "never" and (.image | startswith("mirror.example.test/team/"))] | all) and
  ($s.hub.environment as $env |
    $env.KUMONREN_TEAM_SETUP == "" and
    $env.KUMONREN_FIRST_ADMINISTRATOR_EMAIL == "owner@example.test" and
    $env.KUMONREN_MODEL_URL == "https://models.example.test/v1" and
    $env.KUMONREN_DAY_BUDGET_MICRO == "5000000" and
    $env.KUMONREN_STALL_RECOVERIES == "3" and
    $env.KUMONREN_STALL_WARN_SECONDS == null and
    ($env | has("KUMONREN_MODEL_SETUP") | not)) and
  ($s.hub.ports | length == 1 and .[0].host_ip == "127.0.0.1" and .[0].published == "4050") and
  ($s.hub.extra_hosts | index("host.docker.internal=host-gateway") != null) and
  ($s["mcp-gateway"].extra_hosts | index("host.docker.internal=host-gateway") != null)
' "$work/config.json" >/dev/null

compose --profile team-images config --format json > "$work/all.json"
jq -e '
  .services as $s |
  ($s.launcher.environment.SANDBOX_IMAGE == $s.sandbox.image) and
  ($s.gate.image == $s.launcher.image) and ($s["mcp-certificates"].image == $s.hub.image) and
  ($s.gate.environment | has("LAUNCHER_TOKEN") | not) and ($s.gate | has("volumes") | not)
' "$work/all.json" >/dev/null

# Render the file the hub consumes, including a CA without a final newline.
printf '%s' '-----BEGIN CERTIFICATE-----
public
-----END CERTIFICATE-----' > "$work/default.pem"
sh team-config.sh "$work" "$work/default.pem" "$work/private.pem"
[ "$(grep -c '^-----END CERTIFICATE-----$' "$work/ca-certificates.crt")" -eq 2 ]

# Use the real Compose renderer and stand in only for calls to the unavailable
# daemon. Ambient shell vars must not change either the selected project or refs.
mkdir "$work/bin"
export DOCKER_REAL
DOCKER_REAL=$(command -v docker)
cat > "$work/bin/docker" <<'SH'
#!/bin/sh
work=$(dirname "$(dirname "$0")")
[ -z "${COMPOSE_PROFILES+x}${KUMONREN_REGISTRY+x}" ] || exit 11
case " $* " in
  *' config --images '*) exec "$DOCKER_REAL" "$@" ;;
  *' image inspect '*) echo inspect >> "$work/actions"; [ ! -e "$work/missing" ] ;;
  *' pull --policy missing '*) echo pull >> "$work/actions" ;;
  *' up --pull never --no-build --detach --wait hub engine launcher mcp-gateway '*)
    echo up >> "$work/actions" ;;
  # No service of an earlier release is left.
  *' ps --all --quiet '*) ;;
  *) exit 12 ;;
esac
SH
chmod +x "$work/bin/docker"
export PATH="$work/bin:$PATH" COMPOSE_PROFILES=team-fixture KUMONREN_REGISTRY=unused.example.test
images=$(./team-up.sh --images team-test "$work")
for image in docker.io/library/postgres:18-alpine@sha256:8b91ad9fee480dd9c050dd82285299bd6922db2a7cf19afb00fdb936ec561ce5 ghcr.io/stripe/smokescreen:v1.0.1@sha256:e62052a184ce5ef97c32b00a32583fc5376d4ca5d9ec941cf9a4566eef0556e8 ghcr.io/i-hun/kumonren-hub:0.2.0; do
  printf '%s\n' "$images" | grep -Fxq "mirror.example.test/team/$image"
done
if printf '%s\n' "$images" | grep -E 'wiremock|unused\.example\.test'; then
  exit 1
fi
[ ! -e "$work/actions" ]

touch "$work/missing"
if ./team-up.sh team-test "$work" > "$work/failed" 2>&1; then
  exit 1
fi
[ "$(cat "$work/actions")" = inspect ]
grep -q 'preload' "$work/failed"
rm "$work/missing" "$work/actions"

./team-up.sh --pull team-test "$work"
[ "$(cat "$work/actions")" = "$(printf 'pull\ninspect\nup')" ]

# A file of an older release gets the token of the gate, once.
sed -i '/^KUMONREN_GATE_TOKEN=/d' "$work/compose.env"
./team-up.sh --images team-test "$work" >/dev/null
token=$(grep -x 'KUMONREN_GATE_TOKEN=[0-9a-f]\{64\}' "$work/compose.env")
./team-up.sh --images team-test "$work" >/dev/null
[ "$(grep '^KUMONREN_GATE_TOKEN=' "$work/compose.env")" = "$token" ]
