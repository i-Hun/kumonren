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
mkdir -p "$work/"{scripts,bin,s3,production/{backup,compose,snapshot}}
cp "$here/"{backup,common,restore}.sh "$work/scripts/"
cp "$here/"{common,compose}.sh "$work/production/backup/"
cp "$here/../compose/secrets.sh" "$work/production/compose/"
export KUMONREN_PLATFORM=compose no_proxy=127.0.0.1 tracked unknown real_curl
tracked="$(printf 'tracked bytes' | sha256sum | cut -d ' ' -f 1)-00000000000000000000000000000001"
unknown="$(printf 'unknown bytes' | sha256sum | cut -d ' ' -f 1)-00000000000000000000000000000002"
export KUMONREN_BACKUP_DIR="$work/backups" KUMONREN_BACKUP_KEEP=1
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
# A test gives what the hub answers, or a stand-in of its command.
hub_shell() {
  if [ -n "${HUB_REPLY+x}" ]; then
    # shellcheck disable=SC2059 # the reply holds escapes
    printf "$HUB_REPLY"
  else
    sh -c "${1//\/app\/entrypoint.sh/${ENTRYPOINT:-\/app\/entrypoint.sh}}"
  fi
}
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
from urllib.parse import parse_qs, quote, urlsplit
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
            xml = ('<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">'
                   f"<EncodingType>url</EncodingType><Prefix>{quote(prefix, safe='')}</Prefix>"
                   f"<IsTruncated>false</IsTruncated><KeyCount>{count}</KeyCount>{contents}</ListBucketResult>")
            return self.reply(200, xml.encode())
        path = self.object()
        return self.reply(200, path.read_bytes()) if path.is_file() else self.reply(404)

    def do_PUT(self):
        (root / "put-requested").touch()
        if not self.signed():
            return self.reply(403)
        body = self.rfile.read(int(self.headers["Content-Length"]))
        if self.headers.get("x-amz-content-sha256") != sha256(body).hexdigest():
            return self.reply(400)
        path = self.object()
        path.parent.mkdir(parents=True, exist_ok=True)
        if (late := root / "late-object").is_file():
            late.rename(path)
        try:
            with path.open("xb" if self.headers.get("If-None-Match") == "*" else "wb") as output:
                output.write(body)
        except FileExistsError:
            return self.reply(412)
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

scoped_restore_fixture() {
  export KUMONREN_S3_PREFIX=applications/kumonren
  printf '%s/' "$KUMONREN_S3_PREFIX" >"$work/s3/list-prefix"
  make_backup
}

restore_scope() {
  scoped_restore_fixture
  store sibling 'foreign sibling'
  store applications/kumonren-old/item 'foreign neighbor'
  run restore.sh "$work/backup" --without-rights || fail "restore into empty prefix failed: $(<"$work/result")"
  [ "$(<"$work/s3/shared/$KUMONREN_S3_PREFIX/$tracked")" = 'tracked bytes' ]
  [ ! -e "$work/s3/shared/$KUMONREN_S3_PREFIX/$unknown" ]
  [ "$(<"$work/s3/shared/sibling")" = 'foreign sibling' ]
  [ "$(<"$work/s3/shared/applications/kumonren-old/item")" = 'foreign neighbor' ]
}

restore_occupied() {
  scoped_restore_fixture
  store "$KUMONREN_S3_PREFIX/deep/foreign" 'foreign descendant'
  if run restore.sh "$work/backup" --without-rights; then
    fail 'restore accepted a nonempty prefix'
  fi
  grep -Fq "the prefix $KUMONREN_S3_PREFIX/ in bucket shared holds objects already" "$work/result" ||
    fail "restore did not report the occupied prefix: $(<"$work/result")"
  [ ! -e "$work/s3/shared/$KUMONREN_S3_PREFIX/$tracked" ]
  [ "$(<"$work/s3/shared/$KUMONREN_S3_PREFIX/deep/foreign")" = 'foreign descendant' ]
}

restore_unconfirmed_emptiness() {
  scoped_restore_fixture
  local case_name xml accepted='' complete='<IsTruncated>false</IsTruncated>'
  local object="$work/s3/shared/$KUMONREN_S3_PREFIX/$tracked"
  while IFS='|' read -r case_name xml; do
    printf '%s' "$xml" >"$work/s3/list-reply"
    if run restore.sh "$work/backup" --without-rights || [ -e "$work/s3/put-requested" ]; then
      accepted+=" $case_name"
      rm -f -- "$object" "$work/s3/put-requested"
    fi
  done <<CASES
proxy|<html>Proxy error</html>
malformed|<ListBucketResult>$complete<Unclosed></ListBucketResult>
trailing|<ListBucketResult>$complete</ListBucketResult>extra
truncated|<ListBucketResult><IsTruncated>true</IsTruncated><KeyCount>0</KeyCount></ListBucketResult>
missing-truncation|<ListBucketResult><KeyCount>0</KeyCount></ListBucketResult>
ambiguous-truncation|<ListBucketResult>$complete<IsTruncated>true</IsTruncated></ListBucketResult>
continuation|<ListBucketResult>$complete<NextContinuationToken>more</NextContinuationToken></ListBucketResult>
delimiter|<ListBucketResult>$complete<Delimiter>/</Delimiter></ListBucketResult>
grouped|<ListBucketResult>$complete<CommonPrefixes><Prefix>a/</Prefix></CommonPrefixes></ListBucketResult>
nonzero-count|<ListBucketResult>$complete<KeyCount>1</KeyCount></ListBucketResult>
namespaced-key|<ListBucketResult xmlns:s3="http://s3.amazonaws.com/doc/2006-03-01/">$complete<s3:Key>foreign</s3:Key></ListBucketResult>
wrong-prefix|<ListBucketResult>$complete<EncodingType>url</EncodingType><Prefix>different%2Fscope%2F</Prefix><KeyCount>0</KeyCount></ListBucketResult>
undeclared-encoding|<ListBucketResult>$complete<Prefix>applications%2Fkumonren%2F</Prefix></ListBucketResult>
duplicate-prefix|<ListBucketResult>$complete<Prefix>applications/kumonren/</Prefix><Prefix>applications/kumonren/</Prefix></ListBucketResult>
incoming-token|<ListBucketResult>$complete<ContinuationToken>different</ContinuationToken></ListBucketResult>
duplicate-incoming-token|<ListBucketResult>$complete<ContinuationToken/><ContinuationToken/></ListBucketResult>
CASES
  [ -z "$accepted" ] || fail "restore accepted listings that did not confirm emptiness:$accepted"
  printf '<ListBucketResult>%s</ListBucketResult>' "$complete" >"$work/s3/list-reply"
  run restore.sh "$work/backup" --without-rights ||
    fail "restore refused a complete empty listing without optional KeyCount: $(<"$work/result")"
  [ "$(<"$object")" = 'tracked bytes' ]
}

restore_root_accepts_explicit_empty_echoes() {
  : >"$work/s3/list-prefix"
  make_backup
  printf '%s' '<ListBucketResult><Prefix/><ContinuationToken/><IsTruncated>false</IsTruncated></ListBucketResult>' \
    >"$work/s3/list-reply"
  run restore.sh "$work/backup" --without-rights ||
    fail "restore refused the empty root listing: $(<"$work/result")"
  cmp "$work/backup/objects/$tracked" "$work/s3/shared/$tracked"
}

restore_late_collision() {
  scoped_restore_fixture
  # The other writer claims this key just before the restore's PUT.
  printf 'foreign bytes\0\xff\n' >"$work/s3/late-object"
  local status=0
  run restore.sh "$work/backup" --without-rights || status=$?
  printf 'foreign bytes\0\xff\n' | cmp -s - "$work/s3/shared/$KUMONREN_S3_PREFIX/$tracked" ||
    fail 'restore did not preserve the bytes written after the empty listing'
  [ "$status" -ne 0 ] && grep -Fq "object $tracked was not restored" "$work/result" ||
    fail "restore did not report a same-key collision: $(<"$work/result")"
}

compose_call() { # FUNCTION ARG...
  env -i PATH="$PATH" KUMONREN_PLATFORM=compose bash -euo pipefail -s \
    -- "$work/production" "$@" <<'BASH'
docker() {
  case "$*" in
    'volume ls '* | 'ps --all '*) ;;
    *) printf 'Unexpected docker command: %s\n' "$*" >&2; return 1 ;;
  esac
}
. "$1/backup/common.sh"
use_platform
gateway_dir="$1/openshell"
shift
"$@"
BASH
}

compose_copy_omits_old_s3() {
  local env_file="$work/production/compose/.env" snapshot="$work/production/snapshot"
  local kept=(KUMONREN_MCP_SECRET KUMONREN_S3_ACCESS_KEY KUMONREN_S3_SECRET_KEY KUMONREN_S3_OLDISH_KEY)
  {
    printf '%s\n' 'KUMONREN_MODEL=configured-model' 'KUMONREN_MODEL_URL=https://user:password@example.test'
    printf '%s=source\n' "${kept[@]}" POSTGRES_PASSWORD
    printf 'KUMONREN_S3_OLD_%s=previous\n' PREFIX URL REGION BUCKET ACCESS_KEY SECRET_KEY
    printf '%s\n' 'KUMONREN_S3_DEFAULT_OLD_URL=https://garage-previous.example.test'
  } >"$env_file"
  compose_call copy_settings "$snapshot"
  cmp -s "$snapshot/config.env" <(
    printf '%s\n' 'KUMONREN_MODEL=configured-model'
    printf '# left out: %s\n' KUMONREN_MODEL_URL "${kept[@]}" POSTGRES_PASSWORD
  ) || fail 'Compose backup did not omit just the old S3 settings'
  printf '%s=destination\n' "${kept[@]}" KUMONREN_MODEL_URL >"$env_file"
  compose_call check_clean "$snapshot"
}

compose_restore_ignores_legacy_old_s3() {
  local env_file="$work/production/compose/.env" snapshot="$work/production/snapshot"
  local required=(KUMONREN_S3_ACCESS_KEY KUMONREN_S3_SECRET_KEY KUMONREN_MODEL_KEY)
  printf '# left out: %s\n' "${required[@]}" POSTGRES_PASSWORD \
    KUMONREN_S3_OLD_ACCESS_KEY KUMONREN_S3_OLD_SECRET_KEY KUMONREN_S3_DEFAULT_OLD_URL >"$snapshot/config.env"
  : >"$env_file"
  if compose_call check_clean "$snapshot" >"$work/result" 2>&1; then
    fail 'Compose restore accepted missing destination credentials'
  fi
  local name
  for name in KUMONREN_MCP_SECRET "${required[@]}"; do
    grep -Fq "$name" "$work/result" ||
      fail "Compose restore did not report missing $name: $(<"$work/result")"
  done
  printf '%s=destination\n' KUMONREN_MCP_SECRET "${required[@]}" >"$env_file"
  compose_call check_clean "$snapshot"
  echo 'POSTGRES_PASSWORD=old-generated-secret' >>"$env_file"
  if compose_call check_clean "$snapshot" >"$work/result" 2>&1 ||
    ! grep -Fq 'has POSTGRES_PASSWORD of an earlier installation' "$work/result"; then
    fail "Compose restore did not reject the old generated secret: $(<"$work/result")"
  fi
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

# A value that ends in a line break would be read as another one, and an empty
# prefix would take its place.
backup_rejects_line_breaks() {
  local name
  for name in URL REGION BUCKET ACCESS_KEY SECRET_KEY; do
    if (
      eval "export KUMONREN_S3_$name=\"\$KUMONREN_S3_$name\"$'\n'"
      run backup.sh full
    ); then
      fail "backup accepted a line break in $name"
    fi
    grep -Fq "KUMONREN_S3_$name holds a line break" "$work/result" ||
      fail "backup did not name the setting: $(<"$work/result")"
  done
  [ ! -e "$work/s3/requests" ] || fail 'backup requested S3 with a broken value'
}

# Stored settings come in one call. A stand-in of the hub answers with these.
with_stored() { # LINE...
  printf '%s\n' '#!/bin/sh' 'shift 2' 'echo "$*" >>"$0.asked"' >"$work/entrypoint"
  printf 'printf "%%s\\n" %s\n' "$(printf "'%s' " "$@")" >>"$work/entrypoint"
  chmod +x "$work/entrypoint"
  rm -f "$work/entrypoint.asked"
  export KUMONREN_S3_ACCESS_KEY=vault:secret/data/s3#access
  export KUMONREN_S3_SECRET_KEY=vault:secret/data/s3#secret
  hub_shell() { sh -c "${1//\/app\/entrypoint.sh/$work\/entrypoint}"; }
  reach_bucket() { :; }
}

open_reads_stored_settings_at_once() {
  with_stored stored-access stored-secret
  open_bucket hub_shell
  [ "$S3_ACCESS_KEY $S3_SECRET_KEY" = 'stored-access stored-secret' ]
  [ "$(<"$work/entrypoint.asked")" = 'KUMONREN_S3_ACCESS_KEY KUMONREN_S3_SECRET_KEY' ]
}

open_rejects_an_incomplete_answer() {
  local answer
  for answer in 'only-one' 'one two three'; do
    # shellcheck disable=SC2086 # one line a word
    with_stored $answer
    if (open_bucket hub_shell) >"$work/result" 2>&1; then
      fail "a bucket was opened with: $answer"
    fi
  done
}

backup_rejects_carriage_returns() {
  local name
  for name in URL REGION BUCKET ACCESS_KEY SECRET_KEY; do
    if (
      eval "export KUMONREN_S3_$name=\"\$KUMONREN_S3_$name\"$'\r'"
      run backup.sh full
    ); then
      fail "backup accepted a carriage return in $name"
    fi
    grep -Fq "KUMONREN_S3_$name holds a line break" "$work/result" ||
      fail "backup did not name the setting: $(<"$work/result")"
  done
  [ ! -e "$work/s3/requests" ] || fail 'backup requested S3 with a broken value'
}

backup_rejects_a_missing_setting() {
  local name
  for name in URL REGION BUCKET ACCESS_KEY SECRET_KEY; do
    for value in unset empty; do
      if (
        if [ "$value" = unset ]; then unset "KUMONREN_S3_$name"; else export "KUMONREN_S3_$name="; fi
        run backup.sh full
      ); then
        fail "backup accepted $value $name"
      fi
      grep -Fq "KUMONREN_S3_$name is missing" "$work/result" ||
        fail "backup did not name the setting: $(<"$work/result")"
    done
  done
  [ ! -e "$work/s3/requests" ] || fail 'backup requested S3 without a setting'
}

# Two secrets can show the same text in two readings and be of two rotations.
backup_rejects_a_connection_in_two_secrets() {
  export KUMONREN_S3_ACCESS_KEY=vault:secret/data/s3#access
  export KUMONREN_S3_SECRET_KEY=vault:secret/data/other#secret
  if run backup.sh full; then fail 'backup accepted a connection in two secrets'; fi
  grep -Fq 'KUMONREN_S3_SECRET_KEY has to be in one secret' "$work/result" ||
    fail "backup did not name the setting: $(<"$work/result")"
  [ ! -e "$work/s3/requests" ] || fail 'backup requested S3 with a connection in two secrets'
}

open_rejects_blank_records_at_the_end() {
  local result="$work/result"
  # From the settings command.
  with_stored stored-access stored-secret ''
  if (open_bucket hub_shell) >"$result" 2>&1; then
    fail 'a bucket was opened with a blank value more'
  fi
  # After the record of the script.
  with_stored stored-access stored-secret
  hub_shell() { sh -c "${1//\/app\/entrypoint.sh/$work\/entrypoint}" && echo; }
  if (open_bucket hub_shell) >"$result" 2>&1; then
    fail 'a bucket was opened with a blank line after its record'
  fi
}

# The reader of the record, at both handoffs, as a restore meets it.
restore_rejects_a_broken_record() {
  : >"$work/s3/list-prefix"
  make_backup
  local case_name reply accepted='' url="$KUMONREN_S3_URL"
  while IFS='|' read -r case_name reply; do
    if HUB_REPLY="${reply//URL/$url}" run restore.sh "$work/backup" --without-rights ||
      [ -e "$work/s3/requests" ]; then
      accepted+=" $case_name"
      rm -f -- "$work/s3/requests" "$work/s3/shared/$tracked"
    fi
  done <<'CASES'
no-record|
no-url|\nlocal\nshared\nfixture-access\nfixture-secret\n\n.\n
no-region|URL\n\nshared\nfixture-access\nfixture-secret\n\n.\n
no-bucket|URL\nlocal\n\nfixture-access\nfixture-secret\n\n.\n
no-access-key|URL\nlocal\nshared\n\nfixture-secret\n\n.\n
no-secret-key|URL\nlocal\nshared\nfixture-access\n\n\n.\n
zero-byte|URL\nlocal\nshared\nfixture-access\nfixture-\000secret\n\n.\n
CASES
  [ -z "$accepted" ] || fail "restore used a broken record:$accepted"
  printf '#!/bin/sh\nprintf "fixture-\\000secret\\n"\n' >"$work/entrypoint"
  chmod +x "$work/entrypoint"
  if KUMONREN_S3_SECRET_KEY=vault:secret/data/s3#secret ENTRYPOINT="$work/entrypoint" \
    run restore.sh "$work/backup" --without-rights || [ -e "$work/s3/requests" ]; then
    fail 'restore used a zero byte from the hub command'
  fi
  # The root as the prefix is a record with an empty last line.
  HUB_REPLY="$url\nlocal\nshared\nfixture-access\nfixture-secret\n\n.\n" \
    run restore.sh "$work/backup" --without-rights ||
    fail "restore refused a whole record: $(<"$work/result")"
  cmp "$work/backup/objects/$tracked" "$work/s3/shared/$tracked"
}

# The previous connection is checked even when every object is at the current one.
backup_checks_the_old_connection_first() {
  old_connection
  export KUMONREN_S3_OLD_URL="$KUMONREN_S3_URL"
  store "$tracked" 'tracked bytes'
  if (
    export KUMONREN_S3_OLD_ACCESS_KEY=vault:secret/data/old#access
    export KUMONREN_S3_OLD_SECRET_KEY=vault:secret/data/other#secret
    run backup.sh full
  ); then
    fail 'backup accepted a previous connection in two secrets'
  fi
  grep -Fq 'KUMONREN_S3_OLD_SECRET_KEY has to be in one secret' "$work/result" ||
    fail "backup did not name the setting: $(<"$work/result")"
  if (export KUMONREN_S3_OLD_REGION=; run backup.sh full); then
    fail 'backup accepted a previous connection without its region'
  fi
  grep -Fq 'KUMONREN_S3_OLD_REGION is missing' "$work/result" ||
    fail "backup did not name the setting: $(<"$work/result")"
  unset KUMONREN_S3_OLD_URL
  if (export KUMONREN_S3_DEFAULT_OLD_URL=vault:secret/data/old#url; run backup.sh full); then
    fail 'backup took the address of the bundled bucket from the store'
  fi
  grep -Fq 'KUMONREN_S3_DEFAULT_OLD_URL has to be written out' "$work/result" ||
    fail "backup did not name the setting: $(<"$work/result")"
  [ ! -e "$work/s3/requests" ] || fail 'backup requested S3 before it checked the previous connection'
  export KUMONREN_S3_DEFAULT_OLD_URL="$KUMONREN_S3_URL"
  run backup.sh full || fail "backup refused a whole previous connection: $(<"$work/result")"
  check_copied "$tracked" 'tracked bytes'
}

if [ "$#" -eq 0 ]; then
  set -- restore_scope restore_occupied backup_between_prefixes backup_from_root \
    backup_explicit_old_connection backup_legacy_default backup_without_old_source backup_same_scope \
    restore_rejects_invalid_prefix backup_rejects_invalid_old_prefix restore_unconfirmed_emptiness \
    restore_root_accepts_explicit_empty_echoes restore_late_collision \
    compose_copy_omits_old_s3 compose_restore_ignores_legacy_old_s3 \
    backup_rejects_line_breaks open_reads_stored_settings_at_once open_rejects_an_incomplete_answer \
    backup_rejects_carriage_returns backup_rejects_a_missing_setting \
    backup_rejects_a_connection_in_two_secrets open_rejects_blank_records_at_the_end \
    restore_rejects_a_broken_record backup_checks_the_old_connection_first \
    backup_rejects_values_that_the_hub_refuses backup_rejects_the_answer_of_a_failed_command \
    backup_reads_one_connection_for_both_prefixes check_takes_the_addresses_of_servers \
    rejects_brackets_without_an_address
fi
check_takes_the_addresses_of_servers() {
  local url
  for url in http://garage:3900 https://s3.eu-central-1.amazonaws.com http://127.0.0.1 \
    'http://[::1]:9000' 'HTTPS://[fd00::1:2]' http://minio_s3:9000 http://s3.internal. \
    'http://[2001:db8:0:0:0:0:0:1]:9000' 'http://[::ffff:10.0.0.1]:9000' 'http://[1::]' 'http://[::]:80'; do
    (
      S3_URL="$url" S3_REGION=local S3_BUCKET=shared S3_ACCESS_KEY=key S3_PREFIX=''
      check_connection
    ) || fail "backup refused the address $url"
  done
}

# Brackets hold an IPv6 address and nothing else.
rejects_brackets_without_an_address() {
  old_connection
  store "$tracked" 'tracked bytes'
  make_backup
  : >"$work/s3/list-prefix"
  local host accepted='' url="$KUMONREN_S3_URL"
  for host in abcd :::: 1.2.3.4 12345::1 1:2:3:4:5:6:7 1:2:3:4:5:6:7:8:9 1::2::3 :1::2 ::1.2.3; do
    export KUMONREN_S3_OLD_URL="$url" KUMONREN_S3_URL="http://[$host]:9000"
    if run backup.sh full || ! grep -Fq 'KUMONREN_S3_URL is not' "$work/result"; then
      accepted+=" backup:$host"
    fi
    if run restore.sh "$work/backup" --without-rights || ! grep -Fq 'KUMONREN_S3_URL is not' "$work/result"; then
      accepted+=" restore:$host"
    fi
    export KUMONREN_S3_OLD_URL="http://[$host]:9000" KUMONREN_S3_URL="$url"
    if run backup.sh full || ! grep -Fq 'KUMONREN_S3_OLD_URL is not' "$work/result"; then
      accepted+=" old:$host"
    fi
    if [ -e "$work/s3/requests" ]; then
      accepted+=" requested:$host"
      rm -f -- "$work/s3/requests"
    fi
    rm -rf -- "$KUMONREN_BACKUP_DIR"
  done
  [ -z "$accepted" ] || fail "brackets without an address were taken:$accepted"
}

# The object is in the current scope, so only the checks can stop the backup.
backup_rejects_values_that_the_hub_refuses() {
  old_connection
  export KUMONREN_S3_OLD_URL="$KUMONREN_S3_URL"
  store "$tracked" 'tracked bytes'
  local setting value accepted='' url="$KUMONREN_S3_URL"
  while IFS='|' read -r setting value; do
    value="${value//URL/$url}"
    if (export "$setting=$value"; run backup.sh full) || [ -e "$work/s3/requests" ] ||
      ! grep -Fq "$setting" "$work/result"; then
      accepted+=" $setting=$value"
      rm -rf -- "$work/s3/requests" "$KUMONREN_BACKUP_DIR"
    fi
  done <<'CASES'
KUMONREN_S3_URL|URL/path
KUMONREN_S3_URL|URL/
KUMONREN_S3_URL|ftp://127.0.0.1
KUMONREN_S3_URL|http://exa mple.test:9000
KUMONREN_S3_OLD_URL|http://exa mple.test:9000
KUMONREN_S3_URL|http://s3	example:9000
KUMONREN_S3_OLD_URL|http://s3	example:9000
KUMONREN_S3_URL|http://s3example
KUMONREN_S3_OLD_URL|http://s3example
KUMONREN_S3_URL|http://<host>:9000
KUMONREN_S3_OLD_URL|http://<host>:9000
KUMONREN_S3_URL|http://s3"example
KUMONREN_S3_OLD_URL|http://s3"example
KUMONREN_S3_URL|http://s3{region}.test
KUMONREN_S3_OLD_URL|http://s3{region}.test
KUMONREN_S3_URL|http://s3\example
KUMONREN_S3_OLD_URL|http://s3\example
KUMONREN_S3_URL|http://s3%zz.test
KUMONREN_S3_OLD_URL|http://s3%zz.test
KUMONREN_S3_URL|http://[::1 ]:9000
KUMONREN_S3_OLD_URL|http://[::1 ]:9000
KUMONREN_S3_REGION|two words
KUMONREN_S3_BUCKET|shared/other
KUMONREN_S3_ACCESS_KEY|fixture?key
KUMONREN_S3_OLD_URL|http://user@127.0.0.1
KUMONREN_S3_OLD_URL|URL?list
KUMONREN_S3_OLD_REGION|old/region
KUMONREN_S3_OLD_BUCKET|before bucket
KUMONREN_S3_OLD_ACCESS_KEY|fixture#key
KUMONREN_S3_OLD_PREFIX|old/../root
KUMONREN_S3_OLD_PREFIX|old/
CASES
  [ -z "$accepted" ] || fail "backup took values that the hub refuses:$accepted"
  # The default is not used beside an address of the old connection.
  if (export KUMONREN_S3_DEFAULT_OLD_URL=vault:secret/data/old#url; run backup.sh full); then
    fail 'backup took a stored place for the default address that it would not use'
  fi
  grep -Fq 'KUMONREN_S3_DEFAULT_OLD_URL has to be written out' "$work/result" ||
    fail "backup did not name the setting: $(<"$work/result")"
  [ ! -e "$work/s3/requests" ] || fail 'backup requested S3 with a refused setting'
  # The root as the old prefix, and no previous connection at all, are fine.
  (export KUMONREN_S3_OLD_PREFIX=''; run backup.sh full) ||
    fail "backup refused the root as the old prefix: $(<"$work/result")"
  rm -rf -- "$KUMONREN_BACKUP_DIR"
  unset KUMONREN_S3_OLD_URL
  run backup.sh full || fail "backup without a previous connection failed: $(<"$work/result")"
}

# What the command wrote does not count when it says that it failed.
backup_rejects_the_answer_of_a_failed_command() {
  store "$tracked" 'tracked bytes'
  with_stored fixture-access fixture-secret
  # Also when the output looks finished.
  printf '%s\n' 'printf .' 'exit 1' >>"$work/entrypoint"
  if ENTRYPOINT="$work/entrypoint" run backup.sh full || [ -e "$work/s3/requests" ]; then
    fail 'backup used the answer of a command that failed'
  fi
  grep -Fq 'the hub does not tell its bucket' "$work/result" ||
    fail "backup stopped for another reason: $(<"$work/result")"
  make_backup
  : >"$work/s3/list-prefix"
  if ENTRYPOINT="$work/entrypoint" run restore.sh "$work/backup" --without-rights ||
    [ -e "$work/s3/requests" ]; then
    fail 'restore used the answer of a command that failed'
  fi
}

# A previous prefix of the same connection is read with it, not once more: the
# second answer would hold the keys of another rotation.
backup_reads_one_connection_for_both_prefixes() {
  export KUMONREN_S3_PREFIX=applications/new KUMONREN_S3_OLD_URL=''
  export KUMONREN_S3_ACCESS_KEY=vault:secret/data/s3#access
  export KUMONREN_S3_SECRET_KEY=vault:secret/data/s3#secret
  cat >"$work/entrypoint" <<'SH'
#!/bin/sh
echo read >>"$0.asked"
if [ "$(wc -l <"$0.asked")" -gt 1 ]; then
  printf 'rotated-access\nrotated-secret\n'
else
  printf 'fixture-access\nfixture-secret\n'
fi
SH
  chmod +x "$work/entrypoint"
  local old
  for old in applications/old ''; do
    rm -rf -- "$work/entrypoint.asked" "$KUMONREN_BACKUP_DIR" "$work/s3/shared"
    store "${old:+$old/}$tracked" 'tracked bytes'
    ENTRYPOINT="$work/entrypoint" KUMONREN_S3_OLD_PREFIX="$old" run backup.sh full ||
      fail "backup from the old prefix '$old' failed: $(<"$work/result")"
    check_copied "$tracked" 'tracked bytes'
    [ "$(wc -l <"$work/entrypoint.asked")" -eq 1 ] || fail 'backup read one connection twice'
  done
}

for test in "$@"; do
  (export KUMONREN_BACKUP_DIR="$work/backups-$test"; "$test")
  echo "S3 $test: ok"
  rm -rf -- "$work/backup" "$work/s3/"{shared,before,requests,list-reply,late-object,put-requested}
done
