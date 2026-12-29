#!/bin/sh
set -eu
# An interrupted promotion must not bring a retired primary back online or
# initialize an empty replacement. Only the standby may rebuild that volume.
if [ -f "$PGDATA/standby.signal" ] || [ -f "$PGDATA.fenced" ]; then
  echo 'refusing to start a standby or fenced volume as primary' >&2
  exit 1
fi
exec docker-entrypoint.sh postgres
