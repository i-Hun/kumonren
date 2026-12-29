#!/bin/sh
# Helm 3, Secret storage, --wait. Only authorization reviews, never Secret reads.
set -eu
if [ -z "${1:-}" ] || [ "$#" -gt 3 ]; then
  echo 'usage: preflight.sh NAMESPACE [CONTEXT [AS_USER]]' >&2
  exit 2
fi
namespace=$1 context=${2:-} as_user=${3:-}

check() { # RESOURCE VERB...
  resource=$1
  shift
  for verb do
    # Neither a server's reason nor a kubeconfig diagnostic belongs in the report.
    if answer=$(kubectl --namespace="$namespace" ${context:+--context="$context"} \
      ${as_user:+--as="$as_user"} auth can-i "$verb" "$resource" 2>/dev/null) && [ "$answer" = yes ]; then
      continue
    fi
    case "$answer" in
      no|'no - '*) echo "preflight: denied $verb $resource; ask the administrator to check the namespace Role and RoleBinding" >&2 ;;
      *) echo "preflight: cannot check $verb $resource; check kubectl, context and credentials" >&2 ;;
    esac
    exit 1
  done
}

check secrets get list create update delete
check deployments.apps get create patch delete
check services get create patch delete
check replicasets.apps list
echo 'restricted Helm preflight: ok'
