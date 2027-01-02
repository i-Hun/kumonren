#!/bin/sh
# Installs Kumonren on this computer for one person:
#   curl -fsSL <site>/install.sh | sh
#   curl -fsSL <site>/install.sh | sh -s -- --version X
# Everything is inside main, so a cut download runs nothing.
set -eu

die() { echo "install.sh: $*" >&2; exit 1; }

fetch() { # URL FILE
  curl -fsSL -o "$2" "$1" || die "cannot download $1"
}

main() {
  releases=${KUMONREN_RELEASES:-https://github.com/i-Hun/kumonren/releases}
  version=${KUMONREN_VERSION:-}
  while [ $# -gt 0 ]; do
    case "$1" in
      --version)
        [ $# -ge 2 ] || die "--version needs a value"
        version=$2
        shift 2
        ;;
      *) die "unknown argument: $1 (only --version X)" ;;
    esac
  done
  for tool in curl tar sha256sum bash mktemp; do
    command -v "$tool" >/dev/null || die "$tool is missing: install it and run this again"
  done

  tmp=$(mktemp -d)
  trap 'rm -rf -- "$tmp"' EXIT
  trap 'exit 1' INT TERM HUP
  if [ -z "$version" ]; then
    fetch "$releases/latest/download/version" "$tmp/latest"
    version=$(cat "$tmp/latest")
  fi
  version=${version#v}
  case "$version" in
    '' | [!0-9]* | *[!A-Za-z0-9._-]*) die "not a version: $version" ;;
  esac

  file=kumonren-compose.tar.gz
  fetch "$releases/download/v$version/$file" "$tmp/$file"
  fetch "$releases/download/v$version/$file.sha256" "$tmp/$file.sha256"
  want=$(cut -d ' ' -f 1 <"$tmp/$file.sha256")
  got=$(sha256sum <"$tmp/$file" | cut -d ' ' -f 1)
  [ "$want" = "$got" ] || die "the download is damaged: its sha256 differs"
  mkdir "$tmp/release"
  tar -xzf "$tmp/$file" -C "$tmp/release"
  # The script may come through a pipe: nothing after it may read the rest.
  KUMONREN_RELEASES=$releases KUMONREN_WEB_SEARCH=${KUMONREN_WEB_SEARCH:-} \
    bash "$tmp/release/kumonren" install </dev/null
}

main "$@"
