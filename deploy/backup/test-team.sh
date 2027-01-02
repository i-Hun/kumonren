#!/bin/bash
# Backs up and restores a team of Compose with the scripts of a release bundle.
# Docker Compose reads the real files. Only the containers are stand-ins.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
umask 077
export work real_docker
real_docker="$(command -v docker)"
mkdir "$work/"{bin,release,team}
fail() { echo "team backup: $*" >&2; exit 1; }

cat >"$work/bin/docker" <<'BASH'
#!/bin/bash
# What the containers answer, and a log of the calls.
set -euo pipefail
printf '%s\n' "$*" >>"$work/calls"
case "$*" in
  'compose config' | 'compose config '*) exec "$real_docker" "$@" ;;
  'compose ps --quiet garage') echo abc ;;
  'compose exec -T postgres pg_dump '*) printf database ;;
  'compose exec -T postgres pg_restore --file /dev/null' | 'compose exec -T postgres pg_restore -U '*)
    grep -q '^database$' ;;
  'compose exec -T postgres psql '*) echo t ;;
  'compose exec -T hub /app/entrypoint.sh run rights-now') printf 'kumonren-rights\t1\nend\t0\n' ;;
  'compose exec -T hub /app/entrypoint.sh run objects' | 'compose run --rm --no-deps -T hub objects') echo ;;
  'compose exec -T hub /app/entrypoint.sh run sandboxes' | 'compose run --rm --no-deps -T hub sandboxes')
    echo local ;;
  'compose exec -T hub sh -c old=yes'* | *'--entrypoint sh hub -c old=yes'*) ;;
  'compose exec -T hub sh -c old='* | *'--entrypoint sh hub -c old='*)
    printf '%s\n' http://garage:3900 garage kumonren key fixture-garage '' . ;;
  'compose build '* | 'compose up '* | 'compose run '* | 'build '*) ;;
  'inspect '*) echo 192.0.2.1 ;;
  'ps --quiet '*) echo abc ;;
  'ps --all '* | 'volume ls '*) ;;
  'exec --interactive '*' abc bash -c cd /sandbox '*) tar -C "$work/team" -cf - status.json ;;
  'exec --interactive '*' abc bash -c find /sandbox '*) cat >/dev/null ;;
  *) echo "unexpected: docker $*" >&2; exit 1 ;;
esac
BASH
cat >"$work/bin/curl" <<'BASH'
#!/bin/bash
# The launcher, which knows one token, and an empty bucket.
set -euo pipefail
printf 'curl %s\n' "$*" >>"$work/calls"
[[ $* == *http://127.0.0.1:4100/* ]] || {
  echo '<ListBucketResult><IsTruncated>false</IsTruncated></ListBucketResult>'
  exit
}
for argument in "$@"; do
  [[ $argument != @* ]] || header="$(<"${argument#@}")"
done
token="$(sed -n 's/^LAUNCHER_TOKEN=//p' "$env_file" | tr -d '"')"
[ "$header" = "authorization: Bearer $token" ] || { printf ' 401'; exit; }
case "$*" in
  *'-X GET '*)
    if [ -e "$work/restores" ]; then printf '{"state":"absent"} 200'; else printf '{"state":"running"} 200'; fi ;;
  *) printf ' 204' ;;
esac
BASH
chmod +x "$work/bin/"*

"$here/../install/bundle.sh" 0.3.0 "$work/assets"
tar -xzf "$work/assets/kumonren-compose.tar.gz" -C "$work/release"
echo '{}' >"$work/team/status.json"

# As `kumonren setup --team` writes it: each value in quotes.
export env_file="$work/team/compose.env"
# shellcheck source=deploy/compose/secrets.sh
made="$(. "$here/../compose/secrets.sh" && echo ${own_secrets:?})"
{
  printf '%s="%s"\n' KUMONREN_VERSION 0.3.0 KUMONREN_REGISTRY registry.example.test/team \
    KUMONREN_IMAGE_MIRROR '' KUMONREN_PORT 4050 KUMONREN_ADMISSION approval \
    KUMONREN_FIRST_ADMINISTRATOR_EMAIL owner@example.test KUMONREN_TEAM_SETUP '' \
    KUMONREN_MODEL_URL https://models.example.test/v1 \
    KUMONREN_MODEL_PROFILE guided KUMONREN_PRICE_VERSION team-1 KUMONREN_MODEL_TIMEOUT_SECONDS 20 \
    KUMONREN_MAX_OUTPUT_TOKENS 1000 KUMONREN_CONTEXT_TOKENS 64000 KUMONREN_INPUT_PRICE 1000000 \
    KUMONREN_OUTPUT_PRICE 1000000 KUMONREN_BUDGET_MICRO 1000000 KUMONREN_TURN_LIMIT_MICRO 100000 \
    KUMONREN_TURN_REQUEST_LIMIT 12 KUMONREN_AUTONOMY read \
    KUMONREN_AUDIT_URL https://logs.example.test/fixture-token/v1/logs
  # shellcheck disable=SC2016 # as it is in the file
  echo 'KUMONREN_MODEL="a $$ \"model\""'
  printf '%s="fixture-%s"\n' KUMONREN_MODEL_KEY model KUMONREN_MCP_SECRET mcp KUMONREN_GRANT_SECRET grant \
    KUMONREN_OIDC_CLIENT_SECRET oidc
  for name in $made; do printf '%s="fixture-%s"\n' "$name" "$name"; done
} >"$env_file"

export KUMONREN_PLATFORM=compose KUMONREN_BACKUP_DIR="$work/backups" KUMONREN_BACKUP_KEEP=2
export COMPOSE_PROJECT_NAME=my-team COMPOSE_ENV_FILES="$env_file" PATH="$work/bin:$PATH"
export COMPOSE_FILE="$work/release/compose.yaml:$work/release/team.yaml"

run() { # SCRIPT ARGUMENT...: from a bundle, in another directory
  local script="$1" status=0
  shift
  : >"$work/calls"
  (cd "$work/team" && "$work/release/backup/$script" "$@") >"$work/result" 2>&1 || status=$?
  ! grep -Eq 'fixture-' "$work/calls" "$work/result" || fail "$script shows a secret"
  return "$status"
}
called() { grep -Fxq -- "$1" "$work/calls" || fail "no call: docker $1"; }

run backup.sh full || fail "no backup: $(<"$work/result")"
backup="$(echo "$work/backups/"*Z)"
[ -f "$backup/manifest" ] && [ -s "$backup/disks/local.tar" ] || fail 'the backup is not whole'
grep -Fxq 'KUMONREN_VERSION="0.3.0"' "$backup/config.env" || fail 'the backup does not name its version'
# shellcheck disable=SC2016 # as it is in the file
grep -Fxq 'KUMONREN_MODEL="a $$ \"model\""' "$backup/config.env" || fail 'a setting was changed'
grep -Fxq 'KUMONREN_AUTONOMY="read"' "$backup/config.env" || fail 'the backup does not keep the autonomy'
# An address of a collector may hold its token.
grep -Fxq '# left out: KUMONREN_AUDIT_URL' "$backup/config.env" || fail 'the backup does not name what it leaves out'
! grep -rq fixture- "$work/backups" || fail 'the backup holds a secret'

# A restore goes into the file of the team, after the command of the guide.
touch "$work/restores"
! run restore.sh "$backup" --without-rights || fail 'a restore went on with the old secrets'
grep -q 'of an earlier installation' "$work/result" || fail "another refusal: $(<"$work/result")"
ENV="$env_file"
command="$(grep '^ *sed -i' "$here/../../docs/guide/team-upgrade.md")"
eval "$command"
cp "$env_file" "$work/before"
run restore.sh "$backup" --without-rights || fail "no restore: $(<"$work/result")"
grep -q '^disk local: restored$' "$work/result" || fail 'the disk was not restored'
! grep -Eq '^(compose )?build ' "$work/calls" || fail 'the restore builds images that are published'
called 'compose up --detach --wait hub engine launcher mcp-gateway'
# Commands of the hub run without the services that it depends on.
[ "$(grep -n ' -T team-config$' "$work/calls" | cut -d : -f 1)" -lt \
  "$(grep -n ' -T hub ' "$work/calls" | head -n 1 | cut -d : -f 1)" ] ||
  fail 'the hub ran before its certificates were there'
head -n "$(wc -l <"$work/before")" "$env_file" | cmp - "$work/before" || fail 'the restore changed a setting'
for name in $made; do
  grep -Eq "^$name=[0-9a-f]{64}$" "$env_file" || fail "no new $name"
done
[ "$(stat -c %a "$env_file")" = 600 ] || fail 'others may read the settings'
[ ! -e "$work/release/.env" ] || fail 'the restore wrote the file of a personal installation'

# Without these names it is the installation of up.sh, which builds its images.
unset COMPOSE_PROJECT_NAME COMPOSE_ENV_FILES COMPOSE_FILE
mkdir -p "$work/source/deploy"
cp -R "$here" "$here/../compose" "$work/source/deploy/"
rm -f "$work/source/deploy/compose/.env"
rm -r "$work/release"
ln -s "$work/source/deploy" "$work/release"
export env_file="$work/source/deploy/compose/.env"
printf 'KUMONREN_MODEL_KEY=fixture-model\nKUMONREN_MCP_SECRET=fixture-mcp\nKUMONREN_OIDC_CLIENT_SECRET=x\nKUMONREN_GRANT_SECRET=x\nKUMONREN_FIRST_ADMINISTRATOR_EMAIL=x\nKUMONREN_AUDIT_URL=\n' >"$env_file"
# A backup of an earlier release only names the autonomy, so it is asked for.
cp -R "$backup" "$work/earlier"
sed -i 's/^KUMONREN_AUTONOMY=.*/# left out: KUMONREN_AUTONOMY/' "$work/earlier/config.env"
sum="$(sha256sum "$work/earlier/config.env" | cut -d ' ' -f 1)"
sed -i "s/^[0-9a-f]* \( *[*.\/]*config\.env\)$/$sum \1/" "$work/earlier/manifest"
! run restore.sh "$work/earlier" --without-rights || fail 'a restore went on without the autonomy'
grep -q 'Write these into a new .*: KUMONREN_AUTONOMY$' "$work/result" ||
  fail "another refusal: $(<"$work/result")"
run restore.sh "$backup" --without-rights || fail "no personal restore: $(<"$work/result")"
grep -Fxq 'KUMONREN_AUTONOMY="read"' "$env_file" || fail 'the restore changed the autonomy'
called 'build -f ../sandbox.Dockerfile -t kumonren-sandbox ../..'
called 'compose build migrate hub engine launcher'
called 'compose up --detach --wait hub engine provider launcher mcp-gateway'
grep -Eq '^POSTGRES_PASSWORD=[0-9a-f]{64}$' "$env_file" || fail 'no new secrets in .env'
rm "$work/restores"
# up.sh writes these with a model of your own: they turn the report demo off.
printf '%s=\n' KUMONREN_REPORT_A KUMONREN_REPORT_B >>"$env_file"
run backup.sh full || fail "no personal backup: $(<"$work/result")"
backups=("$work/backups/"*Z)
for name in KUMONREN_REPORT_A KUMONREN_REPORT_B; do
  grep -Fxq "$name=" "${backups[-1]}/config.env" || fail "the personal backup does not keep $name"
done
echo 'team backup: ok'
