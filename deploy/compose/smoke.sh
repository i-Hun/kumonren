#!/bin/sh
# The check of deploy/smoke.sh against the hub in Compose.
set -eu
cd "$(dirname "$0")"
. ./.env
KUMOREN_URL=http://127.0.0.1:4000
export KUMOREN_TOKEN KUMOREN_URL
../smoke.sh
