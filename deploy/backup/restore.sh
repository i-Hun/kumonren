#!/bin/bash
# Restores a backup of backup.sh into a clean installation: docs/BACKUP.md.
#   restore.sh DIRECTORY --rights FILE | --without-rights
# FILE is the newest rights.tsv: what it no longer holds is taken away.
set -euo pipefail
umask 077
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"
usage() { fail "usage: restore.sh DIRECTORY --rights FILE | --without-rights"; }
rights=''
case "$#:${2:-}" in
  3:--rights) rights="$(realpath -e -- "$3")" ;;
  2:--without-rights) ;;
  *) usage ;;
esac
backup="$(realpath -e -- "$1")"
touched=''

leave() {
  local status=$?
  stop_woken || status=1
  close_platform || status=1
  if [ "$status" -ne 0 ] && [ -n "$touched" ]; then
    echo "The restore did not finish. Start no hub on this database: remove the new installation and restore again." >&2
  fi
  exit "$status"
}

restore_disk() { # NAME
  start_sandbox "$1"
  woken="$1"
  in_sandbox "$1" bash -c "$unpack" <"$backup/disks/$1.tar" || fail "disk $1 was not restored"
  stop_woken || fail "disk $1 was restored, but its sandbox still runs"
  echo "disk $1: restored"
}

restore_disks() { # NAME...: the sandboxes of the restored database
  local name known=" $* "
  if [ -z "$LAUNCHER_URL" ]; then
    [ -z "$copied" ] || fail "the backup holds disks, but this installation has no launcher"
    return 0
  fi
  for name in "$@"; do
    [ "$(sandbox_state "$name")" = absent ] || fail "sandbox $name exists already"
  done
  for name in "$@"; do
    if [ -f "$backup/disks/$name.tar" ]; then
      restore_disk "$name"
    else
      echo "disk $name: not in the backup, it starts empty"
    fi
  done
  for name in $copied; do
    [[ $known = *" $name "* ]] || echo "disk $name: not restored, the database does not know it"
  done
}

# Status 2 means occupied. A partial or unrecognized reply cannot prove emptiness.
empty_listing() {
  python3 -c '
import sys
from xml.etree import ElementTree

try:
    listing = ElementTree.parse(sys.stdin.buffer).getroot()
except (ElementTree.ParseError, LookupError):
    sys.exit(1)

namespace = "{http://s3.amazonaws.com/doc/2006-03-01/}" if listing.tag.startswith("{") else ""
if listing.tag != namespace + "ListBucketResult":
    sys.exit(1)

for node in listing.iter():
    tag = node.tag.rsplit("}", 1)[-1]
    if tag in ("Contents", "Key"):
        sys.exit(2)
    if tag in ("Delimiter", "CommonPrefixes", "StartAfter", "ContinuationToken", "NextContinuationToken"):
        sys.exit(1)

def has_value(nodes, value):
    return len(nodes) == 1 and len(nodes[0]) == 0 and (nodes[0].text or "").strip() == value

count = listing.findall(namespace + "KeyCount")
if not has_value(listing.findall(namespace + "IsTruncated"), "false") or (count and not has_value(count, "0")):
    sys.exit(1)
'
}

# Only what the restored database knows, and only into an empty destination:
# even a foreign key below the prefix would stay there for ever.
restore_objects() {
  local name names count=0 destination="the bucket" list=() status
  open_bucket restored_shell
  if [ -n "$S3_PREFIX" ]; then
    list=(--get --data-urlencode "prefix=$S3_PREFIX/")
    destination="the prefix $S3_PREFIX/ in bucket"
  fi
  bucket "${list[@]}" "$S3_URL/$S3_BUCKET?list-type=2&max-keys=1&encoding-type=url" | empty_listing || {
    status=("${PIPESTATUS[@]}")
    [ "${status[0]}" -eq 0 ] || fail "$destination $S3_BUCKET does not answer"
    [ "${status[1]}" -ne 2 ] || fail "$destination $S3_BUCKET holds objects already: give an empty one"
    fail "$destination $S3_BUCKET did not return a complete empty S3 listing"
  }
  names="$(restored_command objects)" || fail "the hub does not name the objects"
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    check_object_names <<<"$name"
    [ -f "$backup/objects/$name" ] || fail "object $name is not in the backup"
    # Ask the server to check the digest and create rather than replace the key.
    bucket -o /dev/null -T "$backup/objects/$name" -H 'If-None-Match: *' -H "x-amz-content-sha256: ${name%%-*}" \
      "$S3_OBJECT_URL$name" </dev/null || fail "object $name was not restored"
    count=$((count + 1))
  done <<<"$names"
  echo "objects: $count restored"
}

use_platform
trap leave EXIT
now="$(date +%s)"
check_backup "$backup"
[ -z "$rights" ] || check_rights "$rights"
started="$(started_at "$backup")"
age=$((now - $(date -d "$started" +%s)))
copied="$(copied_disks "$backup")"
for name in $copied; do
  check_disk "$backup/disks/$name.tar"
done
# shellcheck disable=SC2086 # names without spaces
check_clean "$backup" $copied
touched=yes
start_database "$backup"
[ "$(database_answer "select to_regnamespace('people') is null")" = t ] ||
  fail "this database is in use: restore into an empty one"
load_database <"$backup/db.dump" || fail "the database was not restored"
migrate
mark_restored ${rights:+"$rights"}
restore_objects
names="$(restored_command sandboxes)" || fail "the hub does not name the sandboxes"
names="$(read_names <<<"$names")"
start_launcher
# shellcheck disable=SC2086 # names without spaces
restore_disks $names
start_rest
echo "restored in $SECONDS s"
echo "the backup of $started was $age s old"
