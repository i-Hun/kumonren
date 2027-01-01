//// The same standalone, resumable Git checkout for tasks and conversations.

import engine/plugin_manifest
import gleam/bit_array
import gleam/list
import gleam/result
import gleam/string

pub fn hex(value: String, digits: Int) -> Bool {
  string.code_unit_size(value) == digits
  && value == string.lowercase(value)
  && result.is_ok(bit_array.base16_decode(value))
}

/// No caller Git environment, user configuration, hooks, or network.
pub fn command(arguments: List(String), script: String) -> String {
  "/usr/bin/env -i PATH=/usr/bin:/bin HOME=/dev/null LC_ALL=C GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_ALLOW_PROTOCOL=file GIT_TERMINAL_PROMPT=0 GIT_NO_REPLACE_OBJECTS=1 GIT_NO_LAZY_FETCH=1 GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null /bin/bash -euo pipefail -s -- "
  <> string.join(list.map(arguments, plugin_manifest.quoted), " ")
  <> " <<'CHECKOUT'\numask 077\n"
  <> guards
  <> script
  <> "CHECKOUT\n"
}

pub const guards =
  "directory() {
  [ ! -L \"$1\" ] && [ -d \"$1\" ] && [ -O \"$1\" ] || exit 41
}
regular() {
  [ ! -L \"$1\" ] && [ -f \"$1\" ] && [ -O \"$1\" ] &&
    [ \"$(/usr/bin/stat -c %h -- \"$1\")\" = 1 ] || exit 41
}
owned() {
  regular \"$1\"
  printf '%s\\n' \"$2\" | /usr/bin/cmp -s - \"$1\" || exit 41
}
"

pub const locking =
  "ensure_directory() {
  if [[ ! -e $1 && ! -L $1 ]]; then
    mkdir -p -- \"$1\"
  fi
  directory \"$1\"
}
lock_directory() {
  directory \"$1\"
  exec 9<\"$1\"
  flock -x 9
  directory \"$1\"
  [[ $1 -ef /proc/self/fd/9 ]] || exit 41
}
"

/// Call prepare under the task or conversation directory lock. A published
/// checkout is inspected only. Staging recovery needs its own ownership marker.
pub const prepare =
  "private_tree() {
  local bad
  bad=$(find \"$1\" \\( ! -uid \"$EUID\" -o ! -type d ! \\( \\( -type f -o -type l \\) -links 1 \\) \\) -printf x -quit)
  [[ -z $bad ]] || exit 41
}
no_links() {
  local found
  found=$(find \"$1\" -type l -printf x -quit) || exit 41
  [[ -z $found ]] || exit 41
}
inside_links() {
  local top kinds target
  top=$(cd -P -- \"$1\" && pwd -P) || exit 41
  # %Y is L for a loop, which realpath -m would not report.
  kinds=$(find \"$1\" -type l -printf %Y) || exit 41
  [[ $kinds != *[L?]* ]] || exit 41
  find \"$1\" -type l -print0 | xargs -0 -r realpath -mz -- |
    while IFS= read -r -d '' target; do
      case $target in
        \"$top\"/.git | \"$top\"/.git/*) exit 41 ;;
        \"$top\" | \"$top\"/*) ;;
        *) exit 41 ;;
      esac
    done || exit 41
}
standalone() {
  local gitdir=$1/.git entry
  directory \"$1\"
  directory \"$gitdir\"
  for entry in commondir gitdir worktrees config.worktree objects/info/alternates objects/info/http-alternates info/grafts refs/replace; do
    [[ ! -e $gitdir/$entry && ! -L $gitdir/$entry ]] || exit 41
  done
}
validate() {
  local tree=$1 base=$2 branch=$3 marker=$4 owner=$5 keys key
  private_tree \"$tree\"
  standalone \"$tree\"
  no_links \"$tree/.git\"
  inside_links \"$tree\"
  owned \"$tree/.git/$marker\" \"$owner\"
  [[ -f $tree/.git/index && -f $tree/.git/HEAD ]] || exit 41
  keys=$(git config --file \"$tree/.git/config\" --no-includes --name-only --list)
  while read -r key; do
    case $key in
      core.repositoryformatversion|core.filemode|core.bare|core.logallrefupdates|core.hookspath|user.name|user.email) ;;
      *) exit 41 ;;
    esac
  done <<< \"$keys\"
  [[ $(git -C \"$tree\" config --local core.hooksPath) == /dev/null ]] || exit 41
  [[ $(git -C \"$tree\" rev-parse --show-toplevel) == \"$PWD/$tree\" ]] || exit 41
  [[ $(git -C \"$tree\" symbolic-ref HEAD) == refs/heads/$branch ]] || exit 41
  git -C \"$tree\" merge-base --is-ancestor \"$base\" HEAD || exit 41
}
prepare() {
  local root=$1 base=$2 branch=$3 marker=$4 owner=$5
  local work=$root/work stage=$root/staging tree pending
  if [[ -e $work || -L $work ]]; then
    validate \"$work\" \"$base\" \"$branch\" \"$marker\" \"$owner\"
    return
  fi
  standalone project
  private_tree project/.git
  no_links project/.git
  [[ $(git --git-dir=project/.git cat-file -t \"$base\") == commit ]] || exit 42
  if [[ -e $stage || -L $stage ]]; then
    directory \"$stage\"
    owned \"$stage/owner\" \"$owner\"
    [[ ! -L $stage/tree ]] || exit 41
    rm -rf --one-file-system -- \"$stage/tree\"
  else
    # A crash before the marker is complete must not reserve the staging name.
    pending=$(mktemp -d \"$root/.staging.XXXXXXXX\")
    printf '%s\\n' \"$owner\" > \"$pending/owner\"
    mv -Tn -- \"$pending\" \"$stage\"
    [[ ! -e $pending ]] || exit 41
  fi
  tree=$stage/tree
  git init -q --template= \"$tree\"
  git -C \"$tree\" config core.hooksPath /dev/null
  git -C \"$tree\" fetch -q --no-tags --no-write-fetch-head --no-recurse-submodules \"$PWD/project/.git\" \"$base\" || exit 42
  [[ $(git -C \"$tree\" cat-file -t \"$base\") == commit ]] || exit 42
  git -C \"$tree\" checkout -qb \"$branch\" \"$base\"
  [[ $(git -C \"$tree\" rev-parse HEAD) == $base ]] || exit 42
  printf '%s\\n' \"$owner\" > \"$tree/.git/$marker\"
  validate \"$tree\" \"$base\" \"$branch\" \"$marker\" \"$owner\"
  mv -Tn -- \"$tree\" \"$work\"
  [[ ! -e $tree ]] || exit 41
  # A link may have stayed inside only by naming the staging directory.
  inside_links \"$work\"
  rm -- \"$stage/owner\"
  rmdir \"$stage\"
}
"
