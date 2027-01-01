#!/bin/bash
# The launcher with an account that the administrator created.
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")"
render() {
  helm template team kumonren --kube-version 1.32.0 --namespace test \
    --set launcher.enabled=true "$@"
}
account='select(.kind == "ServiceAccount" or .kind == "Role" or .kind == "RoleBinding") | .kind + "/" + .metadata.name'
own=$(render | yq -N "$account" | sort)
[[ $own == $'Role/team-launcher\nRoleBinding/team-launcher\nServiceAccount/team-launcher' ]] ||
  { echo "by default the chart creates: $own" >&2; exit 1; }
other=$(render --set launcher.createAccount=false)
[[ -z $(yq -N "$account" <<<"$other") ]] || { echo "the chart still creates an account" >&2; exit 1; }
# Nothing else may change.
diff <(render | yq 'select(.kind != "ServiceAccount" and .kind != "Role" and .kind != "RoleBinding")') \
  <(yq '.' <<<"$other")
echo "ok: launcher.createAccount"
