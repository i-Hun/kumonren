#!/bin/bash
# Exercise the backup commands against a loopback S3 fixture, without an installation.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
server=''
leave() {
  if [ -n "$server" ]; then
    kill "$server" 2>/dev/null || :
    wait "$server" 2>/dev/null || :
  fi
  rm -rf -- "$work"
}
trap leave EXIT
mkdir "$work/scripts" "$work/bin" "$work/s3"
cp "$here/"{backup,common,restore}.sh "$work/scripts/"
export KUMONREN_PLATFORM=compose no_proxy=127.0.0.1
export tracked unknown
tracked="$(printf 'tracked bytes' | sha256sum | cut -d ' ' -f 1)-00000000000000000000000000000001"
unknown="$(printf 'unknown bytes' | sha256sum | cut -d ' ' -f 1)-00000000000000000000000000000002"
export KUMONREN_BACKUP_DIR="$work/backups" KUMONREN_BACKUP_KEEP=1
export real_curl
real_curl="$(command -v curl)"
export PATH="$work/bin:$PATH"
cat >"$work/bin/curl" <<'BASH'
#!/bin/bash
case "$*" in
  *fixture-access* | *fixture-secret*) echo 'credentials in curl arguments' >&2; exit 1 ;;
esac
exec "$real_curl" "$@"
BASH
chmod +x "$work/bin/curl"
cat >"$work/scripts/compose.sh" <<'BASH'
open_database() { :; }
dump_database() { printf 'database'; }
check_dump() { grep -q '^database$'; }
hub_command() {
  case "$1" in
    objects) printf '%s\n' "${OBJECT_NAMES:-$tracked}" ;;
    rights-now) printf 'kumonren-rights\t1\nend\t0\n' ;;
    sandboxes) ;;
    *) return 1 ;;
  esac
}
hub_shell() { sh -c "$1"; }
copy_settings() { :; }
close_platform() { :; }
reach_bucket() { :; }
open_launcher() { :; }
check_clean() { :; }
start_database() { :; }
database_answer() { echo t; }
load_database() { check_dump; }
migrate() { :; }
mark_restored() { :; }
restored_shell() { hub_shell "$@"; }
restored_command() { hub_command "$@"; }
start_launcher() { :; }
start_rest() { :; }
BASH
# The fixture stores exact bytes by key and implements both list filtering and a
# bucket policy that requires the configured prefix on ListObjectsV2.
coproc { exec python3 -u - "$work/s3" <<'PY'
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from sys import argv
from urllib.parse import parse_qs, urlsplit
from xml.sax.saxutils import escape

root = Path(argv[1])


class S3(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def reply(self, status, data=b""):
        self.send_response(status)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def object(self):
        return root / self.path.removeprefix("/")

    def signed(self):
        bucket = self.path.split("/", 2)[1].split("?", 1)[0]
        access, region = ("fixture-access-old", "old") if bucket == "before" else ("fixture-access", "local")
        auth = self.headers.get("Authorization", "")
        return f"Credential={access}/" in auth and f"/{region}/s3/aws4_request" in auth

    def do_GET(self):
        with (root / "requests").open("a") as log:
            print(self.path, file=log)
        if not self.signed():
            return self.reply(403)
        req = urlsplit(self.path)
        query = parse_qs(req.query, keep_blank_values=True)
        if query.get("list-type") == ["2"]:
            bucket = root / req.path.strip("/")
            prefix = query.get("prefix", [""])[0]
            required = (root / "list-prefix").read_text()
            if prefix != required or "delimiter" in query:
                return self.reply(403)
            if (root / "list-reply").is_file():
                return self.reply(200, (root / "list-reply").read_bytes())
            keys = [str(p.relative_to(bucket)) for p in bucket.rglob("*") if p.is_file()]
            found = next((key for key in sorted(keys) if key.startswith(prefix)), None)
            contents = f"<Contents><Key>{escape(found)}</Key></Contents>" if found is not None else ""
            count = int(found is not None)
            return self.reply(200, f"<ListBucketResult><KeyCount>{count}</KeyCount>{contents}</ListBucketResult>".encode())
        path = self.object()
        return self.reply(200, path.read_bytes()) if path.is_file() else self.reply(404)

    def do_PUT(self):
        if not self.signed():
            return self.reply(403)
        body = self.rfile.read(int(self.headers["Content-Length"]))
        if self.headers.get("x-amz-content-sha256") != sha256(body).hexdigest():
            return self.reply(400)
        path = self.object()
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(body)
        return self.reply(200)


server = ThreadingHTTPServer(("127.0.0.1", 0), S3)
print(server.server_port)
server.serve_forever()
PY
}
server="$COPROC_PID"
read -r -t 5 -u "${COPROC[0]}" port
export KUMONREN_S3_URL="http://127.0.0.1:$port" KUMONREN_S3_REGION=local KUMONREN_S3_BUCKET=shared
export KUMONREN_S3_ACCESS_KEY=fixture-access KUMONREN_S3_SECRET_KEY=fixture-secret
unset KUMONREN_S3_PREFIX KUMONREN_S3_OLD_PREFIX KUMONREN_S3_OLD_URL KUMONREN_S3_DEFAULT_OLD_URL
. "$here/common.sh"

store() { # KEY CONTENTS [BUCKET]
  local path="$work/s3/${3:-shared}/$1"
  mkdir -p "$(dirname "$path")"
  printf '%s' "$2" >"$path"
}

make_backup() {
  mkdir -p "$work/backup/objects"
  printf 'database' >"$work/backup/db.dump"
  printf 'kumonren-rights\t1\nend\t0\n' >"$work/backup/rights.tsv"
  printf '%s\n' "$tracked" >"$work/backup/objects.txt"
  printf 'tracked bytes' >"$work/backup/objects/$tracked"
  printf 'unknown bytes' >"$work/backup/objects/$unknown"
  write_manifest "$work/backup" "$(date -u +%FT%TZ)"
}

run() { # SCRIPT ARG...
  local script="$1" status=0
  shift
  bash "$work/scripts/$script" "$@" >"$work/result" 2>&1 || status=$?
  if grep -Eq 'fixture-(access|secret)|credentials in curl arguments' "$work/result"; then
    fail 'credentials in backup or restore output'
  fi
  return "$status"
}

restore_scope() {
  export KUMONREN_S3_PREFIX=applications/kumonren
  printf '%s/' "$KUMONREN_S3_PREFIX" >"$work/s3/list-prefix"
  store sibling 'foreign sibling'
  store applications/kumonren-old/item 'foreign neighbor'
  make_backup
  run restore.sh "$work/backup" --without-rights || fail "restore into empty prefix failed: $(<"$work/result")"
  [ "$(<"$work/s3/shared/$KUMONREN_S3_PREFIX/$tracked")" = 'tracked bytes' ]
  [ ! -e "$work/s3/shared/$KUMONREN_S3_PREFIX/$unknown" ]
  [ "$(<"$work/s3/shared/sibling")" = 'foreign sibling' ]
  [ "$(<"$work/s3/shared/applications/kumonren-old/item")" = 'foreign neighbor' ]
}

restore_occupied() {
  export KUMONREN_S3_PREFIX=applications/kumonren
  printf '%s/' "$KUMONREN_S3_PREFIX" >"$work/s3/list-prefix"
  store "$KUMONREN_S3_PREFIX/deep/foreign" 'foreign descendant'
  make_backup
  if run restore.sh "$work/backup" --without-rights; then
    fail 'restore accepted a nonempty prefix'
  fi
  grep -Fq "the prefix $KUMONREN_S3_PREFIX/ in bucket shared holds objects already" "$work/result" ||
    fail "restore did not report the occupied prefix: $(<"$work/result")"
  [ ! -e "$work/s3/shared/$KUMONREN_S3_PREFIX/$tracked" ]
  [ "$(<"$work/s3/shared/$KUMONREN_S3_PREFIX/deep/foreign")" = 'foreign descendant' ]
}

restore_unconfirmed_emptiness() {
  export KUMONREN_S3_PREFIX=applications/kumonren
  printf '%s/' "$KUMONREN_S3_PREFIX" >"$work/s3/list-prefix"
  printf '<html>Proxy error</html>' >"$work/s3/list-reply"
  make_backup
  if run restore.sh "$work/backup" --without-rights; then
    fail 'restore accepted a successful HTTP response that did not confirm emptiness'
  fi
  [ ! -e "$work/s3/shared/$KUMONREN_S3_PREFIX/$tracked" ]
}

check_copied() { # NAME CONTENTS
  local backup=("$KUMONREN_BACKUP_DIR/"*Z)
  [ "$(<"${backup[0]}/objects/$1")" = "$2" ] || fail "backup does not have object $1"
}

backup_between_prefixes() {
  export KUMONREN_S3_PREFIX=applications/new KUMONREN_S3_OLD_PREFIX=applications/old KUMONREN_S3_OLD_URL=''
  export OBJECT_NAMES="$tracked"$'\n'"$unknown"
  store "$KUMONREN_S3_PREFIX/$tracked" 'tracked bytes'
  store "$KUMONREN_S3_OLD_PREFIX/$unknown" 'unknown bytes'
  run backup.sh full || fail "backup from current and old prefixes failed: $(<"$work/result")"
  check_copied "$tracked" 'tracked bytes'
  check_copied "$unknown" 'unknown bytes'
}

backup_from_root() {
  export KUMONREN_S3_PREFIX=applications/new KUMONREN_S3_OLD_PREFIX=''
  store "$tracked" 'tracked bytes'
  run backup.sh full || fail "backup from the old root failed: $(<"$work/result")"
  grep -Fxq "/shared/$KUMONREN_S3_PREFIX/$tracked" "$work/s3/requests" ||
    fail 'backup looked in the old root without trying the current prefix'
  check_copied "$tracked" 'tracked bytes'
}

old_connection() {
  export KUMONREN_S3_OLD_REGION=old KUMONREN_S3_OLD_BUCKET=before
  export KUMONREN_S3_OLD_ACCESS_KEY=fixture-access-old KUMONREN_S3_OLD_SECRET_KEY=fixture-secret-old
}

backup_explicit_old_connection() {
  old_connection
  export KUMONREN_S3_OLD_URL="$KUMONREN_S3_URL" KUMONREN_S3_OLD_PREFIX=org/old
  store "org/old/$tracked" 'tracked bytes' before
  run backup.sh full || fail "backup from the explicit old connection failed: $(<"$work/result")"
  check_copied "$tracked" 'tracked bytes'
}

backup_legacy_default() {
  old_connection
  export KUMONREN_S3_DEFAULT_OLD_URL="$KUMONREN_S3_URL"
  store "$tracked" 'tracked bytes' before
  run backup.sh full || fail "backup from the legacy default failed: $(<"$work/result")"
  check_copied "$tracked" 'tracked bytes'
}

backup_without_old_source() {
  old_connection
  export KUMONREN_S3_DEFAULT_OLD_URL="$KUMONREN_S3_URL"
  store "$tracked" 'tracked bytes' before
  export KUMONREN_S3_OLD_URL=''
  if run backup.sh full; then fail 'explicit empty old URL did not disable legacy fallback'; fi
  unset KUMONREN_S3_OLD_URL
  export KUMONREN_S3_PREFIX=org/new
  if run backup.sh full; then fail 'scoped backup tried legacy fallback to the old root'; fi
  ! grep -Fq "/before/$tracked" "$work/s3/requests" || fail 'backup fetched from the disabled old source'
}

backup_same_scope() {
  export KUMONREN_S3_OLD_URL="$KUMONREN_S3_URL" KUMONREN_S3_OLD_REGION="$KUMONREN_S3_REGION"
  export KUMONREN_S3_OLD_BUCKET="$KUMONREN_S3_BUCKET"
  export KUMONREN_S3_OLD_ACCESS_KEY=fixture-access-old KUMONREN_S3_OLD_SECRET_KEY=fixture-secret-old
  if run backup.sh full; then fail 'backup succeeded without the object'; fi
  [ "$(grep -Fxc "/shared/$tracked" "$work/s3/requests")" -eq 1 ] ||
    fail 'backup retried the same scope with different credentials'
}

restore_rejects_invalid_prefix() {
  local prefix
  make_backup
  for prefix in /leading trailing/ empty//segment ./segment parent/../segment 'space in' '%2e' 'café' $'line\n'; do
    export KUMONREN_S3_PREFIX="$prefix"
    printf '%s/' "$prefix" >"$work/s3/list-prefix"
    if run restore.sh "$work/backup" --without-rights; then
      fail "restore accepted an invalid prefix: $(printf %q "$prefix")"
    fi
    grep -Fq KUMONREN_S3_PREFIX "$work/result" || fail "restore did not identify the invalid setting: $(<"$work/result")"
  done
  [ ! -e "$work/s3/requests" ] || fail 'restore requested S3 with an invalid prefix'
}

backup_rejects_invalid_old_prefix() {
  export KUMONREN_S3_PREFIX=org/current KUMONREN_S3_OLD_PREFIX=org//invalid
  if run backup.sh full; then fail 'backup accepted an invalid old prefix'; fi
  grep -Fq KUMONREN_S3_OLD_PREFIX "$work/result" || fail "backup did not identify the invalid setting: $(<"$work/result")"
  ! grep -Fq '/org//invalid/' "$work/s3/requests" || fail 'backup requested S3 with an invalid old prefix'
}

if [ "$#" -eq 0 ]; then
  set -- restore_scope restore_occupied backup_between_prefixes backup_from_root \
    backup_explicit_old_connection backup_legacy_default backup_without_old_source backup_same_scope \
    restore_rejects_invalid_prefix backup_rejects_invalid_old_prefix restore_unconfirmed_emptiness
fi
for test in "$@"; do
  (export KUMONREN_BACKUP_DIR="$work/backups-$test"; "$test")
  echo "S3 $test: ok"
  rm -rf -- "$work/backup" "$work/s3/"{shared,before,requests,list-reply}
done
