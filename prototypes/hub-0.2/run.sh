#!/bin/sh
set -eu
cd "$(dirname "$0")"

mode="${1:-test}"
case "$mode" in
  test|trial|reset|trials|mutations) ;;
  *) echo "usage: $0 test|trial|reset|trials|mutations [N]" >&2; exit 2 ;;
esac

# Every tool version below is pinned; see docs/STACK.md and prototypes/delegation-handoff/run.sh.
# Base image: erlang:29.2-alpine on Docker Hub, pinned by digest.
OTP_IMAGE='erlang:29.2-alpine@sha256:463b431546b7383020e41774206aaa72b08317ed825b8c1cfc161dcaf8c4b32b'
# Gleam release tarball from github.com/gleam-lang/gleam (vX.Y.Z-<arch>-unknown-linux-musl.tar.gz).
GLEAM_VERSION='1.19.2'
# PostgreSQL from the Alpine v3.25 main repo of the base image, exact versions.
PG_PACKAGES='postgresql19=19.0-r1 postgresql19-client=19.0-r1'

mkdir -p "$(dirname "$0")/out"

docker run --rm -e MODE="$mode" -e TRIALS="${2:-12}" -e MUTATION="${I2_MUTATION:-}" \
  -e BYTEPLUS_API_KEY \
  -e GLEAM_VERSION="$GLEAM_VERSION" -e PG_PACKAGES="$PG_PACKAGES" \
  -v "$PWD:/input:ro" \
  -v "$PWD/../../docs/acceptance/g0/synthetic-pair:/pair:ro" \
  -v "$PWD/out:/out" "$OTP_IMAGE" \
  sh -ec '
    # shellcheck disable=SC2086 # PG_PACKAGES is a deliberate list of name=version pins
    apk add -q --no-cache ca-certificates $PG_PACKAGES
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
    createdb i2_test
    export PGDATABASE=i2_test I2_ALLOW_RESET=1 I2_PAIR_DIR=/pair
    psql -Xq -v ON_ERROR_STOP=1 -d i2_test -f schema.sql
    case "$MODE" in
      test) I2_TRANSPORT=fake gleam test ;;
      reset) I2_MODE=reset gleam run -m main ;;
      trial)
        I2_TRANSPORT=real I2_MODE=trial I2_TRIAL_ID="${I2_TRIAL_ID:-t-1}" \
          I2_OUT="${I2_OUT:-/out/t-1.json}" gleam run -m main ;;
      trials)
        I2_TRANSPORT=real I2_MODE=reset gleam run -m main
        rm -rf /out/trials
        mkdir -m 755 /out/trials
        missing=0
        i=1
        while [ "$i" -le "$TRIALS" ]; do
          n=$(printf "%02d" "$i")
          if ! I2_TRANSPORT=real I2_MODE=trial I2_TRIAL_ID="t-$n" I2_OUT="/out/trials/t-$n.json" \
              gleam run -m main > "/out/trials/t-$n.log" 2>&1; then
            echo "trial t-$n ended non-zero; record kept for scoring" >&2
          fi
          if [ ! -s "/out/trials/t-$n.json" ]; then
            echo "trial t-$n wrote no record" >&2
            missing=$((missing+1))
          fi
          i=$((i+1))
        done
        written=$(find /out/trials -maxdepth 1 -name 't-*.json' | wc -l)
        echo "trials written=$written expected=$TRIALS missing=$missing"
        if [ "$missing" -ne 0 ] || [ "$written" -ne "$TRIALS" ]; then
          exit 1
        fi
        ls -1 /out/trials/t-*.json ;;
      mutations)
        : > /out/mutations.txt
        for m in guard_off citation_off reserve_after_send leak_blind cancel_as_lost cursor_off_by_one kill_release; do
          if I2_TRANSPORT=fake I2_MUTATION="$m" gleam test > "/out/mutation-$m.log" 2>&1; then
            echo "$m SURVIVED" >> /out/mutations.txt
          else
            echo "$m FAILED" >> /out/mutations.txt
          fi
        done
        cat /out/mutations.txt ;;
    esac
  '
