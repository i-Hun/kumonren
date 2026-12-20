#!/bin/sh
set -eu
cd "$(dirname "$0")"

mode="${1:-test}"
case "$mode" in
  test|demo) ;;
  *) echo "usage: $0 test|demo" >&2; exit 2 ;;
esac

docker run --rm -e MODE="$mode" -v "$PWD:/input:ro" \
  alpine@sha256:69447917796609cfd4bc55d0e4989e311549510ca3c5ee4eb768e25dce5f78bc \
  sh -ec '
    apk add -q --no-cache gleam erlang erlang-dev rebar3 postgresql postgresql-client
    mkdir /work && cd /work
    cp -R /input/src /input/test /input/*.toml /input/schema.sql .
    gleam format --check src test
    gleam deps download
    gleam build
    mkdir -m 700 /sandbox && chown postgres /sandbox
    export PGHOST=/sandbox PGUSER=postgres
    su postgres -c "initdb -A trust -D /sandbox/data >/dev/null && pg_ctl -D /sandbox/data -l /sandbox/log -o \"-k /sandbox -c listen_addresses=\" -w start"
    createdb handoff_test
    export PGDATABASE=handoff_test HANDOFF_ALLOW_RESET=1
    psql -Xq -v ON_ERROR_STOP=1 -d handoff_test -f schema.sql
    case "$MODE" in
      test) gleam test ;;
      demo) gleam run -m demo ;;
    esac
  '
