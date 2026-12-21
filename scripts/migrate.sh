#!/bin/sh
# Applies new files of migrations/ in order, each in its own transaction.
# Usage: DATABASE_URL=postgres://... migrate.sh [DIRECTORY]
set -eu
directory="${1:-$(dirname "$0")/../migrations}"
run() { psql "$DATABASE_URL" -X -q -v ON_ERROR_STOP=1 "$@"; }

run -c 'set client_min_messages = warning' -c 'create table if not exists public.schema_migration (
  name text primary key, sha256 text not null, applied_at timestamptz not null default now())'
for file in "$directory"/*.sql; do
  name="$(basename "$file")"
  sum="$(sha256sum "$file" | cut -d" " -f1)"
  known="$(run -At -c "select sha256 from public.schema_migration where name = '$name'")"
  if [ -z "$known" ]; then
    run -1 -f "$file" \
      -c "insert into public.schema_migration (name, sha256) values ('$name', '$sum')"
    echo "applied $name"
  elif [ "$known" != "$sum" ]; then
    echo "$name was edited after it was applied" >&2
    exit 1
  fi
done
