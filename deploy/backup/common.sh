# shellcheck shell=bash
# What a backup and a restore share. backup.sh and restore.sh source it, and it
# sources the adapter of the platform, compose.sh or kubernetes.sh. An adapter
# defines:
#   for both
#     open_launcher              sets LAUNCHER_URL and LAUNCHER_TOKEN; an empty
#                                address says that there are no sandboxes
#     in_sandbox NAME COMMAND... runs it in this running sandbox, as its user
#     check_dump                 reads a whole dump on stdin, or fails
#     reach_bucket               makes S3_URL an address for this computer
#     close_platform             ends what the adapter opened
#   for a backup
#     open_database              before the first use of the database
#     dump_database              prints the dump
#     hub_command COMMAND...     an operator command in the running hub
#     hub_shell SCRIPT           a shell script beside the running hub
#     copy_settings DIRECTORY    writes config.env, if this platform has one
#   for a restore, in this order
#     check_clean BACKUP NAME... fails when an installation is there
#     start_database BACKUP      nothing else of Kumonren runs
#     database_answer QUERY      prints one value
#     load_database              takes the dump on stdin
#     migrate                    may install the launcher, but no hub and engine
#     mark_restored [FILE]       the hub command `restored`, without a server; until
#                                here nothing may need the migrations
#     restored_shell SCRIPT      as hub_shell; the bucket is there from now on
#     restored_command NAME...   a hub command that only reads, likewise
#     start_launcher             may be there already; then as open_launcher
#     start_rest                 the hub and the engine
# Needs the GNU tools and curl.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
manifest_header=$'kumonren-backup\t1'
LAUNCHER_URL='' LAUNCHER_TOKEN=''
S3_URL='' S3_REGION='' S3_BUCKET='' S3_ACCESS_KEY='' S3_SECRET_KEY=''
S3_PREFIX='' S3_OBJECT_URL='' S3_SCOPE=''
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
    -H 'content-type: application/json' -d ''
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

# The record of a connection as the hub tells it, checked, in `record`. With OLD_
# the previous one, and then nothing when there is none. A previous scope of the
# CURRENT connection is made of that record: its settings are read once.
read_bucket() { # SHELL [OLD_ CURRENT]: hub_shell or restored_shell
  local script
  # shellcheck disable=SC2016 # these settings belong to the hub's shell
  script="old=${2:+yes}"'
    export LC_ALL=C
    nl="
"
    cr=$(printf "\r")
    case ${KUMONREN_S3_DEFAULT_OLD_URL:-} in
      vault:*)
        printf "%s has to be written out\n" KUMONREN_S3_DEFAULT_OLD_URL >&2
        exit 1 ;;
    esac
    prefix=${KUMONREN_S3_PREFIX:-}
    prefix_setting=KUMONREN_S3_PREFIX
    old_url=
    same=
    if [ -n "$old" ]; then
      if [ -n "${KUMONREN_S3_OLD_URL:-}" ]; then
        old_url=$KUMONREN_S3_OLD_URL
      elif [ "${KUMONREN_S3_OLD_PREFIX+x}" ]; then
        same=yes # Same connection, including when the old scope is the root.
      elif [ ! "${KUMONREN_S3_OLD_URL+x}" ] && [ -z "$prefix" ]; then
        old_url=${KUMONREN_S3_DEFAULT_OLD_URL:-}
        [ -n "$old_url" ] || exit 0
      else
        exit 0
      fi
      prefix=${KUMONREN_S3_OLD_PREFIX:-}
      prefix_setting=KUMONREN_S3_OLD_PREFIX
    fi
    if [ -n "$prefix" ]; then
      case "/$prefix/" in
        *//* | */./* | */../* | *[!A-Za-z0-9._~/-]*)
          printf "%s must be a plain S3 path\n" "$prefix_setting" >&2
          exit 1 ;;
      esac
    fi
    [ -z "$same" ] || { printf "same\n%s\n.\n" "$prefix"; exit 0; }
    # One that stays in the secret store: only the hub reads it.
    scope_names=KUMONREN_S3_
    [ -z "$old_url" ] || scope_names=KUMONREN_S3_OLD_
    # One reading of one secret, so that no old field meets a new one.
    stored= record=
    for key in URL REGION BUCKET ACCESS_KEY SECRET_KEY; do
      name=$scope_names$key
      eval "value=\${$name:-}"
      [ "$key" != URL ] || [ -z "$old_url" ] || value=$old_url
      case $value in
        vault:*)
          if [ -n "$record" ] && [ "${value%%#*}" != "$record" ]; then
            printf "%s has to be in one secret with the rest of its connection\n" "$name" >&2
            exit 1
          fi
          record=${value%%#*}
          stored="$stored $name" ;;
      esac
    done
    lines=
    if [ -n "$stored" ]; then
      # The status of the command follows what it writes, and its dot keeps the
      # line breaks at the end. The shell would drop a zero byte: it becomes a
      # refused return.
      lines=$({ /app/entrypoint.sh run settings $stored; printf "%s." "$?"; } | tr "\000" "\r")
      case $lines in *"$nl"0.) lines=${lines%0.} ;; *) exit 1 ;; esac
    fi
    for key in URL REGION BUCKET ACCESS_KEY SECRET_KEY; do
      name=$scope_names$key
      eval "value=\${$name:-}"
      [ "$key" != URL ] || [ -z "$old_url" ] || value=$old_url
      case $value in
        vault:*)
          case $lines in
            *"$nl"*) value=${lines%%"$nl"*} lines=${lines#*"$nl"} ;;
            *) value= ;;
          esac ;;
      esac
      case $value in
        "") printf "%s is missing\n" "$name" >&2; exit 1 ;;
        *"$nl"* | *"$cr"*) printf "%s holds a line break or a zero byte\n" "$name" >&2; exit 1 ;;
      esac
      printf "%s\n" "$value"
    done
    [ -z "$lines" ] || { echo "more values than settings were read" >&2; exit 1; }
    printf "%s\n" "$prefix" .
  '
  # The x keeps the line breaks at the end: the record ends exactly after its dot.
  # A zero byte, which the shell would drop, becomes a return: that is refused.
  record="$({ "$1" "$script" && printf x; } | tr '\000' '\r')" || fail "the hub does not tell its bucket"
  [[ $record == *x ]] || fail "the hub does not tell its bucket"
  record=${record%x}
  # Only a previous connection may be absent.
  [ -n "$record" ] || [ -z "${2:-}" ] || return 0
  if [[ -n ${2:-} && $record == same$'\n'* ]]; then
    [ -n "${3:-}" ] || fail "the hub tells its bucket in another form"
    # The current record without its prefix, and the old prefix in its place.
    record="${3%$'\n'*$'\n.\n'}"$'\n'"${record#same$'\n'}"
  fi
  (parse_record "$record" "${2:-}") || exit 1
}

# Sets the S3_ variables from a record, all of it or nothing to go on with.
parse_record() { # RECORD [OLD_]
  local end
  [[ $1 == *$'\n.\n' && $1 != *$'\r'* ]] || fail "the hub tells its bucket in another form"
  {
    IFS= read -r S3_URL
    IFS= read -r S3_REGION
    IFS= read -r S3_BUCKET
    IFS= read -r S3_ACCESS_KEY
    IFS= read -r S3_SECRET_KEY
    IFS= read -r S3_PREFIX
    IFS= read -r end
    [ "$end" = . ] && ! IFS= read -r end || fail "the hub tells its bucket in another form"
  } <<<"${1%$'\n'}"
  [[ -n $S3_URL && -n $S3_REGION && -n $S3_BUCKET && -n $S3_ACCESS_KEY && -n $S3_SECRET_KEY ]] ||
    fail "the hub tells its bucket without all of its settings"
  check_connection "${2:-}"
}

# Eight groups of hex digits, or fewer around one `::`. A dotted IPv4 address
# may stand for the last two.
ipv6() { # ADDRESS
  local address="$1" byte='(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])' group least=8 most=8 groups=()
  if [[ $address =~ ^(.*:)$byte\.$byte\.$byte\.$byte$ ]]; then address="${BASH_REMATCH[1]}0:0"; fi
  [[ $address != *:::* && $address != :[!:]* && $address != *[!:]: ]] || return 1
  if [[ $address == *::* ]]; then
    [[ ${address#*::} != *::* ]] || return 1
    least=0 most=7
    address="${address/::/:}"
    address="${address#:}"
    address="${address%:}"
  fi
  IFS=: read -r -a groups <<<"$address"
  ((${#groups[@]} >= least && ${#groups[@]} <= most)) || return 1
  for group in "${groups[@]}"; do
    [[ $group =~ ^[0-9A-Fa-f]{1,4}$ ]] || return 1
  done
}

# The rules of the hub, packages/objects: what it would not use, neither do we.
check_connection() { # [OLD_]
  local LC_ALL=C name='^[A-Za-z0-9._-]+$' segment segments
  # A host: what RFC 3986 allows in a name, or an IPv6 address in brackets.
  local host="([A-Za-z0-9._~!\$&'()*+,;=-]|%[0-9A-Fa-f]{2})+"
  local address="^[Hh][Tt][Tt][Pp][Ss]?://(\[([0-9A-Fa-f:.]+)\]|$host)(:[0-9]*)?\$"
  [[ $S3_URL =~ $address ]] && { [ -z "${BASH_REMATCH[2]}" ] || ipv6 "${BASH_REMATCH[2]}"; } ||
    fail "KUMONREN_S3_${1}URL is not the address of a server"
  [[ $S3_REGION =~ $name ]] || fail "KUMONREN_S3_${1}REGION is not a name"
  [[ $S3_BUCKET =~ $name ]] || fail "KUMONREN_S3_${1}BUCKET is not a name"
  [[ $S3_ACCESS_KEY =~ $name ]] || fail "KUMONREN_S3_${1}ACCESS_KEY is not a name"
  [ -n "$S3_PREFIX" ] || return 0
  IFS=/ read -r -a segments <<<"$S3_PREFIX/."
  unset 'segments[-1]'
  for segment in "${segments[@]}"; do
    [[ $segment =~ ^[A-Za-z0-9._~-]+$ && $segment != . && $segment != .. ]] ||
      fail "KUMONREN_S3_${1}PREFIX must be a plain S3 path"
  done
}

# Makes this record the bucket in use. With OLD_, S3_URL is empty when there is
# no previous scope or it is the same one.
use_bucket() { # RECORD [OLD_]
  local scope reachable="$S3_URL"
  if [ -z "$1" ]; then
    S3_URL='' S3_OBJECT_URL='' S3_SCOPE=''
    return
  fi
  parse_record "$1" "${2:-}"
  scope="$S3_URL"$'\n'"$S3_BUCKET"$'\n'"$S3_PREFIX"
  if [ -n "${2:-}" ] && [ "$scope" = "$S3_SCOPE" ]; then
    S3_URL='' S3_OBJECT_URL='' S3_SCOPE=''
    return
  fi
  if [ "$S3_URL" = "${S3_SCOPE%%$'\n'*}" ]; then
    S3_URL="$reachable"
  else
    reach_bucket
  fi
  S3_SCOPE="$scope"
  S3_OBJECT_URL="$S3_URL/$S3_BUCKET/${S3_PREFIX:+$S3_PREFIX/}"
}

open_bucket() { # SHELL [OLD_ CURRENT]
  local record
  read_bucket "$@"
  use_bucket "$record" "${2:-}"
}

# The key goes through a pipe, like the token of the launcher.
bucket() { # CURL_OPTION...
  curl -sS --fail --retry 3 -m 600 --aws-sigv4 "aws:amz:$S3_REGION:s3" \
    -K <(printf '%s:%s' "$S3_ACCESS_KEY" "$S3_SECRET_KEY" | sed 's/[\\"]/\\&/g; s/.*/user = "&"/') "$@"
}

# The digest of the content is the first part of the name.
check_objects() { # DIRECTORY LIST
  [ ! -s "$2" ] ||
    (cd "$1" && sed -E 's/^([^-]*)-.*/\1  &/' | sha256sum --check --strict --quiet) <"$2"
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

# Every file of a backup but the manifest itself and the objects: those are many,
# and their list is enough.
backup_files() { # DIRECTORY
  (cd "$1" && find . -mindepth 1 ! -type d ! -path ./manifest ! -path './objects/*' -printf '%P\n' | LC_ALL=C sort)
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
      db.dump | rights.tsv | config.env | objects.txt) ;;
      disks/*.tar) read_names <<<"$(basename "$file" .tar)" >/dev/null ;;
      *) fail "$1 holds an unknown file: $file" ;;
    esac
  done <<<"$files"
  if [ ! -f "$1/db.dump" ] || [ ! -f "$1/rights.tsv" ]; then
    fail "$1 has no database or no rights"
  fi
  # Backups from before object storage have none.
  if [ -f "$1/objects.txt" ]; then
    check_object_names <"$1/objects.txt"
    check_objects "$1/objects" "$1/objects.txt" || fail "$1 has not all objects of its list"
  fi
}

check_object_names() {
  ! grep -Evq '^[0-9a-f]{64}-[0-9a-f]{32}$' || fail "not the name of an object"
}

started_at() { # DIRECTORY
  sed -n $'s/^started\t//p' "$1/manifest"
}

copied_disks() { # DIRECTORY: the names of the disks in it
  [ -d "$1/disks" ] || return 0
  find "$1/disks" -name '*.tar' -printf '%f\n' | sed 's/\.tar$//' | LC_ALL=C sort
}
