#!/bin/sh
# Installs the unpacked client for this person, or updates it. No root, no
# Erlang and no Gleam.
set -eu

die() { echo "install.sh: $*" >&2; exit 1; }

from=$(cd "$(dirname "$0")" && pwd)
home=$HOME/.local/share/kumonren-cli
link=$HOME/.local/bin/kumonren-cli

[ -x "$from/bin/kumonren-cli" ] || die "unpack the whole archive and run it there"
[ "$from" != "$home" ] || die "this is the installed copy"
libraries=$(find "$from/erlang" -name '*.so' -exec ldd "$from/erlang/erts/bin/beam.smp" {} + 2>&1) || :
missing=$(printf '%s\n' "$libraries" | grep 'not found' | sort -u) || :
[ -z "$missing" ] || die "this system lacks:
$missing"
"$from/bin/kumonren-cli" help >/dev/null || die "the client does not start here"

mkdir -p "$HOME/.local/bin" "$HOME/.local/share"
rm -rf -- "$home.new" "$home.old"
cp -R "$from" "$home.new"
[ ! -d "$home" ] || mv "$home" "$home.old"
mv "$home.new" "$home"
ln -sfn "$home/bin/kumonren-cli" "$link"
rm -rf -- "$home.old"
# A running connector goes on with the new files.
systemctl --user try-restart kumonren-machine.service 2>/dev/null || :

echo "Installed $link"
case ":$PATH:" in
  *:"$HOME/.local/bin":*) ;;
  *) echo "$HOME/.local/bin is not in PATH: add it, or call $link" ;;
esac
