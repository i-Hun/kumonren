#!/bin/sh
# Fail unless every artifact carries LICENSE and NOTICE of this checkout:
#   scripts/check_notices.sh ARTIFACT...
# An ARTIFACT is a bundle (.tar.gz), a packaged chart (.tgz) or else an image.
set -eu
[ $# -gt 0 ] || { echo "usage: check_notices.sh ARTIFACT..." >&2; exit 2; }
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
container=
cleanup() {
  [ -z "$container" ] || docker rm "$container" >/dev/null
  rm -rf -- "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

for artifact; do
  rm -rf -- "$work/got" && mkdir "$work/got"
  case $artifact in
    *.tar.gz) tar -xzf "$artifact" -C "$work/got" ;;
    *.tgz)
      tar -xzf "$artifact" -C "$work/got" --strip-components=1
      ;;
    *)
      container=$(docker create "$artifact")
      docker cp "$container:/licenses/." "$work/got" ||
        { echo "$artifact has no /licenses" >&2; exit 1; }
      docker rm "$container" >/dev/null
      container=
      ;;
  esac
  for name in LICENSE NOTICE; do
    [ -f "$work/got/$name" ] && cmp -s "$root/$name" "$work/got/$name" ||
      { echo "$artifact lacks $name" >&2; exit 1; }
  done
  echo "$artifact carries LICENSE and NOTICE"
done
