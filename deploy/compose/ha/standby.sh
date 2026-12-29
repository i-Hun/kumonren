#!/bin/sh
set -eu
if [ ! -f "$PGDATA/standby.signal" ]; then
  # pg_basebackup refuses a nonempty target. Never start another primary,
  # including when somebody pointed this service at the wrong volume.
  install -d -m 0700 -o postgres -g postgres "$PGDATA"
  su -m -s /bin/sh -c "pg_basebackup -w -D '$PGDATA' -X stream -R -c fast \
    -d 'host=postgres user=kumonren application_name=ha_replica'" postgres
fi
test -s "$PGDATA/PG_VERSION"
test -f "$PGDATA/standby.signal"
rm -f "$PGDATA.fenced"
exec docker-entrypoint.sh postgres
