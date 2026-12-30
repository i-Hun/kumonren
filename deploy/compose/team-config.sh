#!/bin/sh
# Run before the team hub and OpenShell, without network access.
set -eu
out=$1 system_ca=$2 extra_ca=$3 gateway=$4
if [ -f "$extra_ca" ] && ! grep -q '^-----BEGIN CERTIFICATE-----' "$extra_ca"; then
  printf 'KUMONREN_CA_FILE: expected a PEM certificate bundle\n' >&2
  exit 1
fi
# awk supplies a trailing newline even when the source file lacks one.
awk 1 "$system_ca" "$extra_ca" > "$out/ca-certificates.crt"
sed 's/^image_pull_policy = .*$/image_pull_policy = "never"/' "$gateway" > "$out/gateway.toml"
