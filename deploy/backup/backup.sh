#!/bin/bash
# Copies a running installation to KUMONREN_BACKUP_DIR: docs/BACKUP.md.
#   backup.sh full     database, objects, rights, disks of the agents, settings
#   backup.sh rights   only the newest rights, every few minutes
set -euo pipefail
umask 077
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"
usage() { fail "usage: backup.sh full | rights"; }
[ $# -eq 1 ] || usage
: "${KUMONREN_BACKUP_DIR:?a directory for the backups}"
partial=''

leave() {
  local status=$?
  stop_woken || status=1
  close_platform || status=1
  [ -z "$partial" ] || rm -rf -- "${partial:?}"
  exit "$status"
}

lock() { # KIND: one of a kind at a time
  exec 9>"$KUMONREN_BACKUP_DIR/.$1.lock"
  flock --nonblock 9 || fail "another backup of this kind still runs"
}

save_rights() { # FILE
  hub_command rights-now >"$1" || fail "the hub does not tell the rights"
  check_rights "$1"
}

# A running sandbox is read as it is: a start would count as use, and a backup
# every few minutes would keep it from ever stopping for idleness.
copy_disk() { # NAME
  local name="$1" file="$partial/disks/$1.tar" state
  for _ in 1 2; do
    state="$(settled_state "$name")" || fail "no state of sandbox $name"
    case "$state" in
      absent)
        # One removed while it was read leaves a part of an archive.
        rm -f -- "$file"
        echo "disk $name: there is none"
        return
        ;;
      running) ;;
      *)
        woken="$name"
        start_sandbox "$name"
        ;;
    esac
    # It may stop for idleness under our hands: then once more.
    # A subshell: `fail` of an adapter must not skip the second try.
    if (in_sandbox "$name" bash -c "$pack" </dev/null >"$file"); then
      stop_woken || fail "disk $name was copied, but its sandbox still runs"
      check_disk "$file"
      echo "disk $name: $(stat -c %s "$file") bytes"
      return
    fi
    stop_woken || fail "disk $name was not copied, and its sandbox still runs"
  done
  state="$(settled_state "$name")" || fail "no state of sandbox $name"
  if [ "$state" = absent ]; then
    rm -f -- "$file"
    echo "disk $name: there is none"
    return
  fi
  fail "disk $name was not copied"
}

# The state once a start or a stop that is under way has ended, or `changing`.
settled_state() { # NAME
  local state
  for _ in {1..60}; do
    # Without `inherit_errexit` a failure here would not end the caller.
    state="$(sandbox_state "$1")" || return 1
    [ "$state" = changing ] || break
    sleep 1
  done
  echo "$state"
}

copy_disks() {
  local names name
  # In a variable first: a loop over a pipe would hide its failure.
  names="$(hub_command sandboxes)" || fail "the hub does not name the sandboxes"
  names="$(read_names <<<"$names")"
  open_launcher
  if [ -z "$LAUNCHER_URL" ]; then
    echo "disks: this installation has no launcher"
    return
  fi
  for name in $names; do
    copy_disk "$name"
  done
}

# Many in one call: it keeps the connections.
get_objects() { # LIST: gets the objects that are not here yet
  local name wanted="$partial/wanted"
  while IFS= read -r name; do
    [ -f "$partial/objects/$name" ] ||
      printf 'url = "%s%s"\noutput = "%s"\n' "$S3_OBJECT_URL" "$name" "$name"
  done <"$1" >"$wanted"
  if [ -s "$wanted" ]; then
    bucket --parallel --remove-on-error --output-dir "$partial/objects" -K "$wanted" || return 1
  fi
  rm "$wanted"
  # Curl can report success when only the last of its transfers succeeded.
  while IFS= read -r name; do
    [ -f "$partial/objects/$name" ] || return 1
  done <"$1"
}

# After the database, so nothing that it names is missing. An object never changes:
# what the last backup has is the same file here.
copy_objects() {
  local name earlier='' directory list="$partial/objects.txt" new="$partial/new"
  for directory in "$KUMONREN_BACKUP_DIR"/*Z; do
    ! is_complete "$directory" || earlier="$directory"
  done
  hub_command objects >"$new" || fail "the hub does not name the objects"
  # The command ends an empty list with a line too.
  sed '/^$/d' "$new" | LC_ALL=C sort -u >"$list"
  check_object_names <"$list"
  mkdir "$partial/objects"
  # Both connections are checked before the first request of S3.
  local record current previous
  read_bucket hub_shell
  current="$record"
  read_bucket hub_shell OLD_ "$current"
  previous="$record"
  use_bucket "$current"
  : >"$new"
  while IFS= read -r name; do
    if [ -z "$earlier" ] || ! ln "$earlier/objects/$name" "$partial/objects/" 2>/dev/null; then
      echo "$name" >>"$new"
    fi
  done <"$list"
  # During migration some objects are only in the old scope.
  if ! get_objects "$new"; then
    use_bucket "$previous" OLD_
    [ -n "$S3_URL" ] || fail "the objects were not copied"
    get_objects "$new" || fail "the objects were not copied"
  fi
  check_objects "$partial/objects" "$new" || fail "an object was not copied whole"
  echo "objects: $(wc -l <"$list"), new ones $(wc -l <"$new")"
  rm "$new"
}

# Oldest first. Only complete ones count, and only they are deleted.
delete_old() {
  local directory kept=()
  for directory in "$KUMONREN_BACKUP_DIR"/*Z; do
    if [[ ${directory##*/} =~ ^[0-9]{8}T[0-9]{6}Z$ ]] && is_complete "$directory"; then
      kept+=("$directory")
    fi
  done
  while [ "${#kept[@]}" -gt "$KUMONREN_BACKUP_KEEP" ]; do
    rm -rf -- "${kept[0]:?}"
    echo "deleted ${kept[0]}"
    kept=("${kept[@]:1}")
  done
}

full() {
  local now final
  [[ ${KUMONREN_BACKUP_KEEP:-} =~ ^[1-9][0-9]{0,5}$ ]] ||
    fail "set KUMONREN_BACKUP_KEEP to the number of full backups to keep, 1 or more"
  lock full
  now="$(date +%s)"
  final="$KUMONREN_BACKUP_DIR/$(date -u -d "@$now" +%Y%m%dT%H%M%SZ)"
  [ ! -e "$final" ] || fail "$final is there already"
  # Left by a backup that was killed: we hold the lock.
  rm -rf -- "${KUMONREN_BACKUP_DIR:?}"/*Z.partial
  partial="$final.partial"
  mkdir "$partial" "$partial/disks"
  open_database
  dump_database >"$partial/db.dump" || fail "the database was not copied"
  check_dump <"$partial/db.dump" || fail "the copy of the database cannot be read"
  save_rights "$partial/rights.tsv"
  copy_objects
  copy_disks
  copy_settings "$partial"
  write_manifest "$partial" "$(date -u -d "@$now" +%FT%TZ)"
  # Before the name says that it is whole.
  sync -f "$partial/manifest"
  mv -T -- "$partial" "$final"
  partial=''
  delete_old
  echo "backup $final: made in $SECONDS s"
}

rights() {
  lock rights
  partial="$KUMONREN_BACKUP_DIR/.rights.partial"
  save_rights "$partial"
  mv -T -- "$partial" "$KUMONREN_BACKUP_DIR/rights.tsv"
  partial=''
}

case "$1" in full | rights) ;; *) usage ;; esac
use_platform
mkdir -p -- "$KUMONREN_BACKUP_DIR"
trap leave EXIT
"$1"
