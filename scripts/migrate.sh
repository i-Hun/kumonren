#!/bin/sh
# Applies new files of migrations/ in order, each in its own transaction.
# Several copies may start together: they take turns, and one applies each file.
# A file that waits for a lock is given up after three seconds and tried again, for
# about twenty minutes: longer than a backup may take.
# Usage: DATABASE_URL=postgres://... migrate.sh [DIRECTORY]
#        migrate.sh --list-ledger [DIRECTORY]   # expected rows, without PostgreSQL
# Or DATABASE_URL_FILE=..., a file that holds the address.
set -eu
[ -z "${DATABASE_URL_FILE:-}" ] || DATABASE_URL="$(cat "$DATABASE_URL_FILE")"
# The password goes by the environment: anybody may read the arguments of a process.
login=''
case "${DATABASE_URL:-}" in
postgres://* | postgresql://*)
  login="${DATABASE_URL#*://}"
  login="${login%%/*}"
  ;;
esac
case "$login" in
*:?*@*)
  login="${login%%@*}"
  DATABASE_URL="${DATABASE_URL%%://*}://${login%%:*}@${DATABASE_URL#*@}"
  # The address writes some bytes as % and two digits.
  PGPASSWORD="$(printf '%s\n' "${login#*:}" | LC_ALL=C awk '
    function digit(at) { return index("0123456789abcdef", tolower(substr($0, at, 1))) - 1 }
    { while (at = index($0, "%")) {
        printf "%s%c", substr($0, 1, at - 1), digit(at + 1) * 16 + digit(at + 2)
        $0 = substr($0, at + 3)
      }
      print }')"
  export PGPASSWORD
  ;;
esac
migration_home="$(dirname "$0")/../migrations"
list_ledger=false
if [ "${1:-}" = --list-ledger ]; then
  list_ledger=true
  shift
fi
directory="${1:-$migration_home}"
tries=90
pause=10
newline='
'
run() { psql "$DATABASE_URL" -X -q -v ON_ERROR_STOP=1 "$@"; }

# Comment-only corrections keep the published checksum for both existing
# databases and fresh installs, so older releases can still read the ledger.
# Trust only the manifest shipped with this runner, not the input directory.
checksum() {
  sum="$(sha256sum < "$1")" || return 1
  sum="${sum%% *}"
  while IFS=' ' read -r published sanitized legacy; do
    if [ "$2" = "$published" ] && [ "$sum" = "$sanitized" ]; then
      printf '%s\n' "$legacy"
      return
    fi
  done < "$migration_home/legacy-checksums" || return 1
  printf '%s\n' "$sum"
}

if [ "$list_ledger" = false ]; then
  # The lock of a transaction, because a lock of a session does not survive between
  # two calls of psql or behind a transaction pooler. Even `create table if not
  # exists` fails when two copies run it at once.
  run -1 -f - <<'END'
\o /dev/null
select pg_advisory_xact_lock(hashtextextended('kumonren.migrations', 0));
set local client_min_messages = warning;
create table if not exists public.schema_migration (
  name text primary key, sha256 text not null, applied_at timestamptz not null default now());
-- The ledger belongs to this script. The hub asks it with this function.
select to_regprocedure('public.migration_applied(text)') is null as no_function \gset
\if :no_function
  create function public.migration_applied(file text) returns boolean
    language sql stable security definer
    set search_path = pg_catalog, pg_temp
    as $$
      select exists (select 1 from public.schema_migration where name = file)
    $$;
\endif
END
fi
# Applies $file. What PostgreSQL says comes before the word about the outcome.
apply() {
  # Another copy may have applied the file while this one waited, so ask after the
  # lock. Only \echo gets past \o, and the shell sees it after the commit.
  run -1 -v VERBOSITY=verbose -v name="$name" -v sum="$sum" -v file="$file" -f - 2>&1 <<'END'
\o /dev/null
select pg_advisory_xact_lock(hashtextextended('kumonren.migrations', 0));
select count(*) = 0 as is_new, count(*) filter (where sha256 <> :'sum') > 0 as is_edited
  from public.schema_migration where name = :'name' \gset
\if :is_new
  -- Every query of the hub on a table queues behind a file that waits for it, and
  -- has five seconds. Not for the lock above: another copy may need long.
  set local lock_timeout = '3s';
  \i :file
  insert into public.schema_migration (name, sha256) values (:'name', :'sum');
  \echo applied
\elif :is_edited
  \echo edited
\endif
END
}
for file in "$directory"/*.sql; do
  name="$(basename "$file")"
  sum="$(checksum "$file" "$name")"
  if [ "$list_ledger" = true ]; then
    printf '%s %s\n' "$sum" "$name"
    continue
  fi
  try=1
  until outcome="$(apply)"; do
    case "$outcome" in
    *" 55P03: "*) ;;
    *)
      printf '%s\n' "$outcome" >&2
      exit 1
      ;;
    esac
    if [ "$try" -ge "$tries" ]; then
      printf '%s\n' "$outcome" >&2
      echo "$name got no lock: run this again when no backup or other long transaction runs" >&2
      exit 1
    fi
    echo "$name waits for a lock of another transaction, next try in $pause s" >&2
    try=$((try + 1))
    sleep "$pause"
  done
  # Before its last word PostgreSQL may have warned of something.
  word="${outcome##*"$newline"}"
  [ "$outcome" = "$word" ] || printf '%s\n' "${outcome%"$newline"*}" >&2
  case "$word" in
  applied) echo "applied $name" ;;
  edited)
    echo "$name was edited after it was applied" >&2
    exit 1
    ;;
  esac
done
