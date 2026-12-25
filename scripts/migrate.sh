#!/bin/sh
# Applies new files of migrations/ in order, each in its own transaction.
# Several copies may start together: they take turns, and one applies each file.
# Usage: DATABASE_URL=postgres://... migrate.sh [DIRECTORY]
set -eu
directory="${1:-$(dirname "$0")/../migrations}"
run() { psql "$DATABASE_URL" -X -q -v ON_ERROR_STOP=1 "$@"; }

# The lock of a transaction, because a lock of a session does not survive between
# two calls of psql or behind a transaction pooler. Even `create table if not
# exists` fails when two copies run it at once.
run -1 -f - <<'END'
\o /dev/null
select pg_advisory_xact_lock(hashtextextended('kumonren.migrations', 0));
set local client_min_messages = warning;
create table if not exists public.schema_migration (
  name text primary key, sha256 text not null, applied_at timestamptz not null default now());
END
for file in "$directory"/*.sql; do
  name="$(basename "$file")"
  sum="$(sha256sum "$file" | cut -d" " -f1)"
  # Another copy may have applied the file while this one waited, so ask after the
  # lock. Only \echo gets past \o, and the shell sees it after the commit.
  outcome="$(run -1 -v name="$name" -v sum="$sum" -v file="$file" -f - <<'END'
\o /dev/null
select pg_advisory_xact_lock(hashtextextended('kumonren.migrations', 0));
select count(*) = 0 as is_new, count(*) filter (where sha256 <> :'sum') > 0 as is_edited
  from public.schema_migration where name = :'name' \gset
\if :is_new
  \i :file
  insert into public.schema_migration (name, sha256) values (:'name', :'sum');
  \echo applied
\elif :is_edited
  \echo edited
\endif
END
)"
  case "$outcome" in
  applied) echo "applied $name" ;;
  edited)
    echo "$name was edited after it was applied" >&2
    exit 1
    ;;
  esac
done
