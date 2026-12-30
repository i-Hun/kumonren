#!/bin/bash
# Start the generated team deployment, without silently pulling any images.
set -euo pipefail

fail() { printf 'team-up.sh: %s\n' "$*" >&2; exit 1; }
mode=up
case "${1-}" in
  --images) mode=images; shift ;;
  --pull) mode=pull; shift ;;
esac
[ "$#" -eq 2 ] || fail 'usage: team-up.sh [--images|--pull] PROJECT OUTPUT_DIR'
project=$1
[[ $project =~ ^[a-z0-9][a-z0-9_-]*$ ]] || fail 'choose a lowercase Compose project name'
[ -f "$2/compose.env" ] || fail 'OUTPUT_DIR must contain the generated compose.env'
output=$(cd -- "$2" && pwd)
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# Only the reviewed file supplies Compose settings; Docker still uses the
# operator's client configuration and proxy settings.
kept=("PATH=$PATH" "HOME=$HOME")
while IFS= read -r name; do
  case "$name" in
    DOCKER_* | XDG_RUNTIME_DIR | HTTP_PROXY | HTTPS_PROXY | NO_PROXY | ALL_PROXY | \
      http_proxy | https_proxy | no_proxy | all_proxy) kept+=("$name=${!name}") ;;
  esac
done < <(compgen -e)

docker_cli() { env -i "${kept[@]}" docker "$@"; }
compose() {
  docker_cli compose --project-name "$project" --project-directory "$here" \
    --env-file "$output/compose.env" -f "$here/compose.yaml" -f "$here/team.yaml" "$@"
}

services=(hub engine launcher mcp-gateway)
images=("${services[@]}" sandbox sandbox-runtime sandbox-supervisor)
refs=$(compose --profile team-images config --images "${images[@]}" | sort -u)
if [ "$mode" = images ]; then
  printf '%s\n' "$refs"
  exit
fi
if [ "$mode" = pull ]; then
  compose --profile team-images pull --policy missing --include-deps "${images[@]}"
fi
# OpenShell can pull its trusted runtimes itself when a local copy is missing.
# Check these too before running any service, not just the Compose dependencies.
mapfile -t required <<< "$refs"
docker_cli image inspect --format '{{.Id}}' "${required[@]}" >/dev/null ||
  fail 'preload the listed images (team-up.sh --images), or explicitly allow pulls with --pull'
compose up --pull never --no-build --detach --wait "${services[@]}"
