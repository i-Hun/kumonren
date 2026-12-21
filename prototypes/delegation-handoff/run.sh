#!/bin/sh
set -eu
cd "$(dirname "$0")"

mode="${1:-test}"
case "$mode" in
  test|demo) ;;
  *) echo "usage: $0 test|demo" >&2; exit 2 ;;
esac

# Every tool version below is pinned; see VERSIONS.md for the facts and sources.
# Base image: erlang:29.2-alpine on Docker Hub, pinned by digest (tag updated 2026-12-18).
OTP_IMAGE='erlang:29.2-alpine@sha256:463b431546b7383020e41774206aaa72b08317ed825b8c1cfc161dcaf8c4b32b'
# Gleam release tarball from github.com/gleam-lang/gleam (vX.Y.Z-<arch>-unknown-linux-musl.tar.gz).
GLEAM_VERSION='1.19.2'
# PostgreSQL from the Alpine v3.25 main repo of the base image, exact versions.
PG_PACKAGES='postgresql19=19.0-r1 postgresql19-client=19.0-r1'

docker run --rm -e MODE="$mode" -e GLEAM_VERSION="$GLEAM_VERSION" -e PG_PACKAGES="$PG_PACKAGES" \
  -v "$PWD:/input:ro" "$OTP_IMAGE" \
  sh -ec '
    # shellcheck disable=SC2086 # PG_PACKAGES is a deliberate list of name=version pins
    apk add -q --no-cache $PG_PACKAGES
    case "$(uname -m)" in
      x86_64)  gleam_sha256=2ba2afb66ca9f6dcc01a4a6e9169b6942963bad6483bec9571ddc078cfe6f41f ;;
      aarch64) gleam_sha256=d1d1a9d53f6b317c0563a4806873c8ccace54291ead023373728af379402d4f1 ;;
      *) echo "unsupported arch: $(uname -m)" >&2; exit 1 ;;
    esac
    tarball="gleam-v${GLEAM_VERSION}-$(uname -m)-unknown-linux-musl.tar.gz"
    wget -q -O /tmp/gleam.tar.gz \
      "https://github.com/gleam-lang/gleam/releases/download/v${GLEAM_VERSION}/${tarball}"
    echo "${gleam_sha256}  /tmp/gleam.tar.gz" | sha256sum -c - >/dev/null
    tar -xzf /tmp/gleam.tar.gz -C /usr/local/bin gleam
    chmod 755 /usr/local/bin/gleam
    rm /tmp/gleam.tar.gz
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
