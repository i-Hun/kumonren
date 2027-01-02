#!/bin/sh
# Writes the four files of a release into OUTDIR: bundle.sh VERSION OUTDIR
set -eu
[ $# -eq 2 ] || { echo "usage: bundle.sh VERSION OUTDIR" >&2; exit 2; }
version=$1
here=$(cd "$(dirname "$0")" && pwd)
compose=$here/../compose
mkdir -p "$2"
out=$(cd "$2" && pwd)

stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
mkdir "$stage/openshell" "$stage/reports" "$stage/provider" "$stage/models"
# The command `update` of release 0.2.0 reads names of images from this file of the
# new release and stops without it.
: >"$stage/openshell/gateway.toml"
cp "$compose/compose.yaml" "$compose/personal.yaml" "$compose/secrets.sh" "$compose/garage.toml" "$stage/"
cp "$compose/team.yaml" "$compose/team-config.sh" "$compose/team-up.sh" "$stage/"
mkdir "$stage/backup"
cp "$here/../backup/backup.sh" "$here/../backup/restore.sh" "$here/../backup/common.sh" \
  "$here/../backup/compose.sh" "$stage/backup/"
# The settings of the egress proxies and of web search, which compose.yaml mounts.
cp -R "$compose/egress" "$compose/web" "$stage/"
# The model path of a ChatGPT plan.
cp "$compose/models.yaml" "$stage/"
cp "$compose/models/chatgpt.yaml" "$compose/models/gateway.yaml" "$compose/models/litellm.yaml" \
  "$compose/models/own_keys.py" "$compose/models/model-list.example.yaml" "$stage/models/"
cp "$here/../../LICENSE" "$here/../../NOTICE" "$stage/"
cp "$here/release.yaml" "$here/kumonren" "$here/manage.sh" "$here/update.sh" \
  "$here/plan.sh" "$here/plan.yaml" "$here/team.sh" "$stage/"
echo "$version" >"$stage/version"
chmod -R u+rwX,go+rX,go-w "$stage"
chmod 755 "$stage/kumonren"

tar --owner=0 --group=0 -czf "$out/kumonren-compose.tar.gz" -C "$stage" .
(cd "$out" && sha256sum kumonren-compose.tar.gz >kumonren-compose.tar.gz.sha256)
echo "$version" >"$out/version"
cp "$here/install.sh" "$out/install.sh"
