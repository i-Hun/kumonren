# shellcheck shell=bash
# What a backup and a restore share. backup.sh and restore.sh source it, and it
# sources the adapter of the platform, compose.sh or kubernetes.sh. An adapter
# defines:
#   for both
#     open_launcher              sets LAUNCHER_URL and LAUNCHER_TOKEN; an empty
#                                address says that there are no sandboxes
#     in_sandbox NAME COMMAND... runs it in this running sandbox, as its user
#     check_dump                 reads a whole dump on stdin, or fails
#     close_platform             ends what the adapter opened
#   for a backup
#     open_database              before the first use of the database
#     dump_database              prints the dump
#     hub_command COMMAND...     an operator command in the running hub
#     copy_settings DIRECTORY    writes config.env, if this platform has one
#   for a restore, in this order
#     check_clean BACKUP NAME... fails when an installation is there
#     start_database BACKUP      nothing else of Kumonren runs
#     database_answer QUERY      prints one value
#     load_database              takes the dump on stdin
#     migrate                    may install the launcher, but no hub and engine
#     mark_restored [FILE]       the hub command `restored`, without a server; until
#                                here nothing may need the migrations
#     restored_sandboxes         the hub command `sandboxes`, likewise
#     start_launcher             may be there already; then as open_launcher
#     start_rest                 the hub and the engine
# Needs the GNU tools and curl.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
manifest_header=$'kumonren-backup\t1'
LAUNCHER_URL='' LAUNCHER_TOKEN=''
# Set while a sandbox runs only because of us.
woken=''

fail() { echo "${0##*/}: $*" >&2; exit 1; }

use_platform() {
  case "${KUMONREN_PLATFORM:-}" in
    compose) . "$here/compose.sh" ;;
    kubernetes) . "$here/kubernetes.sh" ;;
    *) fail "set KUMONREN_PLATFORM to compose or kubernetes" ;;
  esac
}

launcher() { # METHOD NAME [SUFFIX]: prints the body and the status
  # The token goes through a pipe: anybody may read the arguments of a process.
  curl -sS -m 120 -w ' %{http_code}' -X "$1" "$LAUNCHER_URL/v1/sandboxes/$2${3:-}" \
    -H @<(printf 'authorization: Bearer %s\n' "$LAUNCHER_TOKEN") \
    -H 'content-type: application/json' -d '{}'
}

sandbox_state() { # NAME
  local reply
  reply="$(launcher GET "$1")" || fail "the launcher does not answer"
  [[ $reply =~ ^\{\"state\":\"([a-z]+)\"\}\ 200$ ]] || fail "the state of sandbox $1: $reply"
  echo "${BASH_REMATCH[1]}"
}

# After an unknown outcome the launcher lets a caller ask again.
start_sandbox() { # NAME
  local reply
  for _ in 1 2 3 4 5 6; do
    reply="$(launcher PUT "$1")" || fail "the launcher does not answer"
    case "$reply" in
      ' 204') return ;;
      '{"error":"outcome_unknown"} 503' | '{"error":"not_ready"} 503') sleep 2 ;;
      *) break ;;
    esac
  done
  fail "sandbox $1 does not start: $reply"
}

stop_woken() {
  local name="$woken" reply
  [ -n "$name" ] || return 0
  woken=''
  reply="$(launcher POST "$name" /stop)" || return 1
  [ "$reply" = ' 204' ] || { echo "sandbox $name does not stop: $reply" >&2; return 1; }
}

# Reads names, one in a line, and prints them when all are good: a name becomes a
# part of paths and of names of containers.
read_names() {
  local name
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    [[ $name =~ ^[a-z0-9]([a-z0-9-]{0,38}[a-z0-9])?$ ]] || fail "not the name of a sandbox: $name"
    echo "$name"
  done
}

# Runs inside a sandbox, where programs may go on: status 1 of tar says that a
# file changed or went away meanwhile. A file that its owner may not read is named
# on stderr and left out. `lost+found` belongs to the file system. The entry of
# /sandbox itself is not in the archive: its owner may be root.
# shellcheck disable=SC2016,SC2034 # for the shell in the sandbox; backup.sh uses it
pack='cd /sandbox || exit 2
find . -mindepth 1 -maxdepth 1 ! -name lost+found -print0 |
  tar --null --files-from=- --sparse --ignore-failed-read -cf -
ended=("${PIPESTATUS[@]}")
[ "${ended[0]}" -eq 0 ] && [ "${ended[1]}" -le 1 ]'
# shellcheck disable=SC2034 # restore.sh uses it
unpack='find /sandbox -mindepth 1 -maxdepth 1 ! -name lost+found -exec rm -rf -- {} + &&
tar -C /sandbox -xpf -'

# Whole: tar ends an archive with two empty blocks. Safe: no path leads out.
check_disk() { # FILE
  if [ "$(stat -c %s "$1")" -lt 1024 ] || [ "$(tail -c 1024 "$1" | tr -d '\0' | wc -c)" -ne 0 ]; then
    fail "$1 is cut off"
  fi
  tar -tf "$1" | awk '/^\// || /(^|\/)\.\.(\/|$)/ {bad = 1} END {exit bad}' ||
    fail "$1 is broken or holds a path that leads out of the disk"
}

check_rights() { # FILE
  awk 'NR == 1 && $0 != "kumonren-rights\t1" {bad = 1} {last = $0}
    END {exit bad || last != "end\t" (NR - 2)}' "$1" ||
    fail "$1 is not a whole rights file"
}

# Every file of a backup but the manifest itself.
backup_files() { # DIRECTORY
  (cd "$1" && find . -mindepth 1 ! -type d ! -path ./manifest -printf '%P\n' | LC_ALL=C sort)
}

write_manifest() { # DIRECTORY STARTED
  local files
  files="$(backup_files "$1")"
  {
    printf '%s\nstarted\t%s\n' "$manifest_header" "$2"
    printf 'ended\t%s\n' "$(date -u +%FT%TZ)"
    (cd "$1" && xargs -d '\n' sha256sum <<<"$files")
    printf 'files\t%s\n' "$(wc -l <<<"$files")"
  } >"$1/manifest"
}

# Whether a backup came to its end. It does not read the files.
is_complete() { # DIRECTORY
  [ -f "$1/manifest" ] &&
    awk -v header="$manifest_header" 'NR == 1 && $0 != header {bad = 1} {last = $0}
      END {exit bad || NR < 5 || last != "files\t" (NR - 4)}' "$1/manifest"
}

check_backup() { # DIRECTORY
  local file files
  is_complete "$1" || fail "$1 is not a complete backup"
  files="$(backup_files "$1")"
  [ "$files" = "$(sed '1,3d;$d' "$1/manifest" | cut -c 67-)" ] ||
    fail "$1 holds other files than its manifest"
  (cd "$1" && sed '1,3d;$d' manifest | sha256sum --check --strict --quiet) ||
    fail "$1 was changed after it was made"
  while IFS= read -r file; do
    case "$file" in
      db.dump | rights.tsv | config.env) ;;
      disks/*.tar) read_names <<<"$(basename "$file" .tar)" >/dev/null ;;
      *) fail "$1 holds an unknown file: $file" ;;
    esac
  done <<<"$files"
  if [ ! -f "$1/db.dump" ] || [ ! -f "$1/rights.tsv" ]; then
    fail "$1 has no database or no rights"
  fi
}

started_at() { # DIRECTORY
  sed -n $'s/^started\t//p' "$1/manifest"
}

copied_disks() { # DIRECTORY: the names of the disks in it
  [ -d "$1/disks" ] || return 0
  find "$1/disks" -name '*.tar' -printf '%f\n' | sed 's/\.tar$//' | LC_ALL=C sort
}
