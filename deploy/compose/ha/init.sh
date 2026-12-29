#!/bin/sh
set -eu
# The image creates the database before running this hook. The temporary
# server cannot wait for replication; the first TCP listener already must.
printf '%s\n' 'host replication kumonren all scram-sha-256' >>"$PGDATA/pg_hba.conf"
printf '%s\n' "synchronous_standby_names = 'ha_replica'" \
  "synchronous_commit = 'remote_apply'" >>"$PGDATA/postgresql.conf"
