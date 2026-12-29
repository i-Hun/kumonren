#!/bin/sh
# The WAL receiver can be streaming while the sender is still in catchup.
# Check both ends before running migrations or letting either hub start.
set -eu
export PGCONNECT_TIMEOUT=2
psql -XAtq -U kumonren -c "select pg_is_in_recovery() and exists
  (select from pg_stat_wal_receiver where status = 'streaming')" | grep -qx t
psql -XAtq -U kumonren -h postgres -c "select not pg_is_in_recovery()
  and current_setting('synchronous_commit') = 'remote_apply'
  and exists (select from pg_stat_replication where application_name = 'ha_replica'
    and state = 'streaming' and sync_state = 'sync')" | grep -qx t
