#!/bin/sh
set -eu
cd "$(dirname "$0")"

hub() {
  helm template team kumonren --kube-version 1.32.0 --show-only templates/hub.yaml "$@"
}
expect() {
  grep -Fq -- "$2" <<EOF || { printf 'missing %s\n' "$2" >&2; exit 1; }
$1
EOF
}
reject() {
  if grep -Fq -- "$2" <<EOF
$1
EOF
  then
    printf 'unexpected %s\n' "$2" >&2
    exit 1
  fi
}

plain=$(hub)
expect "$plain" 'key: KUMONREN_TURN_LIMIT_MICRO, optional: true'
reject "$plain" KUMONREN_TEAM_SETUP
reject "$plain" KUMONREN_FIRST_ADMINISTRATOR_EMAIL
# The limits of the operator, without which the hub starts too.
for name in KUMONREN_DAY_BUDGET_MICRO KUMONREN_STALL_WARN_SECONDS \
  KUMONREN_STALL_GRACE_SECONDS KUMONREN_STALL_RECOVERIES; do
  expect "$plain" "key: $name, optional: true}"
done

team() {
  hub --set-string hub.signIn.issuer=https://id.example.test \
    --set-string hub.signIn.clientId=team \
    --set-string hub.signIn.publicUrl=https://team.example.test \
    --set-string hub.signIn.firstAdministratorEmail=owner@example.test "$@"
}
manifest=$(team --set-string 'hub.teamSetup=chat\,public_address' --set-string hub.extraCertificates=team-ca)
expect "$manifest" 'name: KUMONREN_FIRST_ADMINISTRATOR_EMAIL, value: "owner@example.test"'
expect "$manifest" 'name: KUMONREN_TEAM_SETUP, value: "chat,public_address"'
expect "$manifest" 'configMap: {name: "team-ca"}'
reject "$manifest" KUMONREN_MODEL_SETUP

manifest=$(team --set-string hub.teamSetup=)
expect "$manifest" 'name: KUMONREN_TEAM_SETUP, value: ""'
if error=$(team --set-string hub.signIn.firstAdministrator=123 2>&1); then
  printf 'the chart accepted both first-administrator selectors\n' >&2
  exit 1
fi
expect "$error" 'set only one of hub.signIn.firstAdministrator and hub.signIn.firstAdministratorEmail'

# The gateway of MCP is a sidecar, so it outlives the hub that still serves calls.
reject "$plain" '- name: mcp-gateway'
manifest=$(hub --set mcp.enabled=true)
before=$(printf '%s\n' "$manifest" | sed -n '/^      initContainers:/,/^      containers:/p')
expect "$(printf '%s\n' "$before" | grep -A1 'name: mcp-gateway$')" 'restartPolicy: Always'
reject "$(printf '%s\n' "$manifest" | sed -n '/^      containers:/,/^      volumes:/p')" '- name: mcp-gateway'
