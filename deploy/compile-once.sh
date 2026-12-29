#!/bin/sh
# Stands in for rebar3 and elixir while app.Dockerfile builds an application. `gleam export` first
# deletes everything compiled, so a package from Hex would compile again after each change of our
# code. This keeps the output where Gleam does not delete it and compiles a package once.
set -eu
tool="${0##*/}"
real="/usr/local/bin/$tool"
case "$tool $*" in
  "rebar3 bare compile"*)
    # Gleam runs this in the directory it deletes, named after the OTP application.
    kept="/opt/once/kept/${PWD##*/}"
    if [ ! -d "$kept" ]; then
      "$real" "$@"
      mkdir -p /opt/once/kept
      cp -a . "$kept"
    else
      cp -a "$kept/." .
    fi
    ;;
  "elixir "*" -S mix compile "*)
    # This runs in build/packages, which Gleam does not delete, and Mix leaves the output there.
    [ ! -e .compiled-once ] || exit 0
    "$real" "$@"
    touch .compiled-once
    ;;
  *) exec "$real" "$@" ;;
esac
