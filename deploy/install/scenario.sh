#!/bin/sh
# Install, remember, update, a broken update that is undone, and an uninstall that
# keeps the data, on a disposable stand: a Docker daemon inside one container with
# a registry of its own. The containers and volumes of this computer are never
# touched.
#   deploy/install/scenario.sh
#   KUMONREN_SCENARIO_SKIP_BUILD=1 deploy/install/scenario.sh   # images are built
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
stand=kumonren-scenario-$$
work=$(mktemp -d)
apps='hub engine launcher cli'
images="$apps migrate sandbox"
wiremock=wiremock/wiremock:3.13.1@sha256:d61e7720f89483fdef5366843b58d1dfd06bcce5828179c9f2f54de5c28354b0
word=KIWI-$$

# shellcheck disable=SC2329 # called by the trap
cleanup() {
  docker rm --force --volumes "$stand" >/dev/null 2>&1 || :
  rm -rf -- "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

step() { printf '\n== %s\n' "$*"; }
fail() { printf 'scenario: %s\n' "$*" >&2; exit 1; }
inside() { docker exec "$stand" "$@"; }

build() {
  for app in $apps; do
    docker build -q -f "$root/deploy/app.Dockerfile" --build-arg APP="$app" \
      -t "kumonren-scenario/kumonren-$app:base" "$root"
  done
  for one in migrate sandbox; do
    docker build -q -f "$root/deploy/$one.Dockerfile" -t "kumonren-scenario/kumonren-$one:base" "$root"
  done
}

start_stand() {
  docker run --detach --privileged --name "$stand" -e DOCKER_TLS_CERTDIR= docker:dind >/dev/null
  tries=0
  until inside docker info >/dev/null 2>&1; do
    tries=$((tries + 1))
    [ "$tries" -lt 60 ] || fail "the Docker daemon of the stand does not answer"
    sleep 2
  done
  inside apk add --no-cache bash curl coreutils util-linux >/dev/null
  set --
  for one in $images; do set -- "$@" "kumonren-scenario/kumonren-$one:base"; done
  docker save -o "$work/images.tar" "$@"
  docker cp "$work/images.tar" "$stand:/images.tar"
  inside docker load -q -i /images.tar
  inside rm /images.tar
  inside docker run --detach --name registry -p 5000:5000 registry:3 >/dev/null
  docker cp "$here/scenario" "$stand:/stand-in"
  inside chmod -R a+rX /stand-in
  inside docker run --detach --name model -p 8089:8080 -v /stand-in:/home/wiremock/mappings:ro \
    "$wiremock" >/dev/null
  inside mkdir -p /releases/latest/download
}

# Images and release files of one version, and it becomes the latest.
publish() { # VERSION
  for one in $images; do
    inside docker tag "kumonren-scenario/kumonren-$one:base" "localhost:5000/kumonren-$one:$1"
    inside docker push -q "localhost:5000/kumonren-$one:$1" >/dev/null
  done
  sh "$here/bundle.sh" "$1" "$work/$1"
  inside mkdir -p "/releases/download/v$1"
  docker cp "$work/$1/." "$stand:/releases/download/v$1/"
  docker cp "$work/$1/version" "$stand:/releases/latest/download/version"
}

# An image of a published version with something more in it.
change_image() { # NAME VERSION DOCKERFILE-LINE [FILE]
  rm -rf -- "$work/context" && mkdir "$work/context"
  [ -z "${4:-}" ] || cp "$4" "$work/context/"
  printf 'FROM localhost:5000/kumonren-%s:%s\n%s\n' "$1" "$2" "$3" >"$work/context/Dockerfile"
  inside rm -rf /context
  docker cp "$work/context" "$stand:/context"
  inside docker build -q -t "localhost:5000/kumonren-$1:$2" /context >/dev/null
  inside docker push -q "localhost:5000/kumonren-$1:$2" >/dev/null
}

kumonren() {
  inside env KUMONREN_SETUP_KEY=stand-in-key /root/.local/bin/kumonren "$@"
}

# A new conversation each time: only memory carries the word to the next one.
say_in() { # CONVERSATION TEXT EXPECTED
  reply=$(kumonren send "$1" "$2") || fail "send failed in $1: $reply"
  case $reply in
    *"$3"*) ;;
    *) fail "no '$3' in the reply of $1: $reply" ;;
  esac
}

sql() {
  # shellcheck disable=SC2016 # the shell of the container expands them
  inside docker exec kumonren-postgres-1 sh -c \
    'psql -U "$POSTGRES_USER" -d "${POSTGRES_DB:-$POSTGRES_USER}" -X -Atc "$1"' sql "$1"
}

# A command in the sandbox `keep`, which the launcher starts first.
in_sandbox() { # COMMAND
  # shellcheck disable=SC2016 # the shell of the stand expands them
  inside sh -c 'url=http://127.0.0.1:4100/v1/sandboxes/keep
    auth="authorization: Bearer $(sed -n s/^LAUNCHER_TOKEN=//p /root/.kumonren/.env)"
    for one in 1 2 3; do
      curl -fsS -m 90 -X PUT -H "$auth" "$url" && break
      sleep 2
    done &&
      curl -fsS -m 90 -H "$auth" -H "content-type: application/json" "$url/commands" \
        -d "{\"command\":\"$1\",\"timeout_seconds\":10}"' sh "$1"
}

running() { # VERSION
  inside sed -n 's/^KUMONREN_VERSION=//p' /root/.kumonren/.env | grep -qx "$1" ||
    fail "the installation is not of version $1"
  inside docker inspect --format '{{.Config.Image}}' kumonren-hub-1 | grep -qx "localhost:5000/kumonren-hub:$1" ||
    fail "the hub does not run version $1"
  kumonren status >/dev/null || fail "status fails"
}

[ -n "${KUMONREN_SCENARIO_SKIP_BUILD:-}" ] || { step build; build; }
step stand
start_stand
publish 1.0.0
docker cp "$work/1.0.0/install.sh" "$stand:/releases/install.sh"

step 'install 1.0.0'
inside env KUMONREN_RELEASES=file:///releases KUMONREN_REGISTRY=localhost:5000 \
  KUMONREN_SETUP_PROVIDER=compatible KUMONREN_SETUP_MODEL=stand-in \
  KUMONREN_SETUP_URL=http://host.docker.internal:8089/v1 KUMONREN_SETUP_KEY=stand-in-key \
  KUMONREN_SETUP_INPUT_PRICE=1 KUMONREN_SETUP_OUTPUT_PRICE=1 \
  sh /releases/install.sh
running 1.0.0
# `install` goes on when setup fails; this does not.
kumonren setup --non-interactive --provider compatible --model stand-in \
  --url http://host.docker.internal:8089/v1
say_in tell "Remember my code word $word." "Memory says"

step 'update to 1.0.1, which adds a migration'
publish 1.0.1
echo 'create table public.scenario_added (id int);' >"$work/9001_scenario__added.sql"
change_image migrate 1.0.1 'COPY 9001_scenario__added.sql /migrations/' "$work/9001_scenario__added.sql"
kumonren update
running 1.0.1
[ "$(sql "select to_regclass('public.scenario_added')")" = scenario_added ] || fail "the migration did not run"
say_in ask-1 "What is my code word?" "$word"

step 'update to 1.0.2, which is broken'
publish 1.0.2
printf 'create table public.scenario_broken (id int);\ntruncate memory.record cascade;\n' \
  >"$work/9002_scenario__broken.sql"
# It carries the migration of 1.0.1 too, as a real release would.
change_image migrate 1.0.2 'COPY 9001_scenario__added.sql /migrations/' "$work/9001_scenario__added.sql"
change_image migrate 1.0.2 'COPY 9002_scenario__broken.sql /migrations/' "$work/9002_scenario__broken.sql"
change_image hub 1.0.2 'ENTRYPOINT ["false"]'
if kumonren update; then fail "a broken update succeeded"; fi
running 1.0.1
[ -z "$(sql "select to_regclass('public.scenario_broken')")" ] || fail "the broken schema is still there"
say_in ask-2 "What is my code word?" "$word"

step 'uninstall and install again, which keeps the files of a sandbox'
in_sandbox "echo $word >note.txt" >/dev/null || fail "no command runs in a sandbox"
kumonren uninstall
inside env KUMONREN_RELEASES=file:///releases KUMONREN_REGISTRY=localhost:5000 \
  sh /releases/install.sh --version 1.0.1
running 1.0.1
reply=$(in_sandbox 'cat note.txt') || fail "no command runs in the sandbox that was kept"
case $reply in
  *"$word"*) ;;
  *) fail "the file of the sandbox is gone: $reply" ;;
esac

step passed
