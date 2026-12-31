#!/bin/sh
# Packs apps/cli with the Erlang that runs it: bundle.sh OUTDIR
# The archive runs on this system and architecture with this glibc or a newer one.
# Needs the tools of mise.toml. It uploads nothing.
set -eu
[ $# -eq 1 ] || { echo "usage: bundle.sh OUTDIR" >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1"
out=$(cd "$1" && pwd)

# Compiled modules name their source. Build a copy, so that it is not your home.
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
case $(cd "$stage" && pwd -P)/ in
  "$(cd "$HOME" && pwd -P)"/*)
    rmdir "$stage"
    stage=$(TMPDIR=/tmp mktemp -d)
    ;;
esac
root=$stage/kumonren-cli
mkdir -p "$root/bin" "$root/erlang/lib" "$root/erlang/releases"
mkdir "$stage/source"
tar -C "$here/../.." --exclude=build --exclude=node_modules -cf - apps/cli packages |
  tar -C "$stage/source" -xf -
app=$stage/source/apps/cli
(cd "$app" && gleam export erlang-shipment)
cp -R "$app/build/erlang-shipment" "$root/app"
rm "$root/app/entrypoint.sh" "$root/app/entrypoint.ps1"

# Only the libraries of Erlang that some package names, and what those need.
SHIPMENT=$root/app erl -noinput -eval '
  All = fun All(App, Seen) ->
    case lists:member(App, Seen) of
      true -> Seen;
      false ->
        case application:load(App) of
          ok -> ok;
          {error, {already_loaded, App}} -> ok;
          {error, _} -> io:format(standard_error, "not packed: ~s~n", [App])
        end,
        Needs = [N || Key <- [applications, included_applications],
          {ok, Names} <- [application:get_key(App, Key)], N <- Names],
        lists:foldl(All, [App | Seen], Needs)
    end
  end,
  Ebins = filelib:wildcard(os:getenv("SHIPMENT") ++ "/*/ebin"),
  code:add_paths(Ebins),
  Own = [list_to_atom(filename:basename(F, ".app"))
    || E <- Ebins, F <- filelib:wildcard(E ++ "/*.app")],
  Lib = code:lib_dir(),
  [io:format("~s~n", [Dir]) || App <- lists:foldl(All, [], [kernel, stdlib | Own]),
    Dir <- [code:lib_dir(App)], is_list(Dir), lists:prefix(Lib, Dir)],
  halt().' >"$stage/libraries"
while read -r library; do
  mkdir "$root/erlang/lib/${library##*/}"
  for part in ebin priv; do
    [ ! -d "$library/$part" ] || cp -RL "$library/$part" "$root/erlang/lib/${library##*/}/"
  done
done <"$stage/libraries"

erlang=$(erl -noinput -eval 'io:put_chars(code:root_dir()), halt().')
erts=$(erl -noinput -eval 'io:put_chars(erlang:system_info(version)), halt().')
release=$(erl -noinput -eval 'io:put_chars(erlang:system_info(otp_release)), halt().')
mkdir -p "$root/erlang/erts/bin"
for program in beam.smp erlexec erl_child_setup inet_gethost; do
  cp "$erlang/erts-$erts/bin/$program" "$root/erlang/erts/bin/"
done
cp "$erlang/releases/$release/no_dot_erlang.boot" "$root/erlang/releases/"
find "$root/erlang" -type f \( -path '*/erts/bin/*' -o -name '*.so' \) -exec strip {} +

# Debug information names more directories. Look also into packed files.
MODULES=$root erl -noinput -eval '
  Files = filelib:wildcard(os:getenv("MODULES") ++ "/**/*"),
  {ok, _} = beam_lib:strip_files([F || F <- Files, filename:extension(F) =:= ".beam"]),
  Home = unicode:characters_to_binary(os:getenv("HOME") ++ "/"),
  Named = [F || F <- Files, {ok, Bytes} <- [file:read_file(F)],
    Plain <- [try zlib:gunzip(Bytes) catch error:_ -> Bytes end],
    binary:match(Plain, Home) =/= nomatch],
  [io:format(standard_error, "names your home directory: ~ts~n", [F]) || F <- Named],
  halt(min(length(Named), 1)).'

cp "$here/kumonren-cli" "$root/bin/"
cp "$here/install.sh" "$here/../../LICENSE" "$here/../../NOTICE" "$root/"
chmod -R u+rwX,go+rX,go-w "$root"
chmod 755 "$root/bin/kumonren-cli" "$root/install.sh"

file=kumonren-cli-$(uname -s | tr '[:upper:]' '[:lower:]')-$(uname -m).tar.gz
tar --owner=0 --group=0 -czf "$out/$file" -C "$stage" kumonren-cli
(cd "$out" && sha256sum "$file" >"$file.sha256")
echo "$out/$file"
