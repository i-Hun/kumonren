#!/bin/sh
set -eu
cd "$(dirname "$0")"
docker run --rm -v "$PWD:/input:ro" alpine@sha256:69447917796609cfd4bc55d0e4989e311549510ca3c5ee4eb768e25dce5f78bc sh -ec '
  apk add -q --no-cache gleam erlang erlang-dev rebar3 postgresql postgresql-client
  mkdir /work && cd /work
  cp -R /input/src /input/test /input/*.toml /input/schema.sql .
  gleam format --check src test
  gleam test
  mkdir -m 700 /sandbox && chown postgres /sandbox
  export PGHOST=/sandbox PGUSER=postgres
  su postgres -c "initdb -A trust -D /sandbox/data >/dev/null && pg_ctl -D /sandbox/data -l /sandbox/log -o \"-k /sandbox -c listen_addresses=\" -w start"
  postgres --version
  for i in 1 2 3 4 5; do
    createdb run$i
    export PGDATABASE=run$i
    psql -Xq -v ON_ERROR_STOP=1 -f schema.sql
    gleam run -m probe
  done'
