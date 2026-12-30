//// Automatic checkpoints of the files in a sandbox. These are the
//// texts of the shell commands: the engine takes a checkpoint, the hub lists,
//// compares and restores them. A private git directory beside the files holds
//// them, so a repository of the person is never touched.

import agent_loop/sandbox_tools/script_mailboxes as mailboxes
import gleam/int
import gleam/list
import gleam/string

/// Where the checkpoints are, below the working directory of commands.
pub const directory = ".kumonren-checkpoints"

/// Exit code: the sandbox has no git.
pub const no_git = 3

/// Exit code: more files, or more bytes, than a checkpoint takes.
pub const too_large = 4

/// Exit code: there is no checkpoint with this name.
pub const unknown = 5

/// Most bytes of the output of `changes`.
const changes_limit = 60_000

const script_mailboxes = mailboxes.directory

pub const worktrees = ".kumonren/worktrees"

// A snapshot from before either path was reserved may still have it.
const checked_paths =
  " -- ':(top,exclude,literal)"
  <> script_mailboxes
  <> "' ':(top,exclude,literal)"
  <> worktrees
  <> "'"

/// How long one of these commands may run.
pub const seconds = 60

/// Saves the files as `name`, once. `name` is safe to use unquoted: see
/// `is_name`.
pub fn take(name: String) -> String {
  script([
    "git rev-parse -q --verify " <> ref(name) <> " >/dev/null && exit 0",
    // One try for each turn: a later one would take files that the turn has
    // changed already.
    "[ \"$(cat \"$store/tried\" 2>/dev/null)\" = " <> name <> " ] && exit 0",
    "printf %s " <> name <> " > \"$store/tried\"",
    "save " <> name,
    // Only the newest checkpoints are kept.
    "git for-each-ref --sort=-committerdate --format='%(refname)' refs/checkpoints"
      <> " | tail -n +51 | while read -r old; do git update-ref -d \"$old\";"
      <> " for part in left modes; do"
      <> " git update-ref -d \"refs/$part/${old#refs/checkpoints/}\"; done; done",
    // In the background it would keep the lock.
    "git -c gc.autoDetach=false gc --auto -q >/dev/null 2>&1 || true",
  ])
}

/// One line for each checkpoint, the newest first: its name and Unix time.
pub fn list_all() -> String {
  "[ -d "
  <> directory
  <> "/git ] || exit 0\n"
  <> script([
    "git for-each-ref --sort=-committerdate --format='%(refname:lstrip=2) %(committerdate:unix)' refs/checkpoints",
  ])
}

/// What has changed since the checkpoint, of what it can speak of: the names of
/// the files with their status, an empty line, then the patch. A file that was
/// left out then is not listed. Long output is cut.
pub fn changes(name: String) -> String {
  let diff = "git -c core.quotePath=false diff-tree -r --no-renames "
  script([
    exists(name),
    "compare " <> name,
    "now=$(git write-tree)",
    "{ "
      <> diff
      <> "--name-status "
      <> ref(name)
      <> " \"$now\""
      <> checked_paths
      <> "; echo; "
      <> "fits || echo 'Too many files to save them first: new files are not listed and stay. Replaced files go to .kumonren-checkpoints/replaced.'; "
      <> diff
      <> "-p --no-color --no-ext-diff --no-textconv "
      <> ref(name)
      <> " \"$now\""
      <> checked_paths
      <> "; } | head -c "
      <> int.to_string(changes_limit),
  ])
}

/// Puts back every file that the checkpoint holds. The files as they are now
/// are saved first as `undo`, if they fit into a checkpoint, and files added
/// since are removed only if it holds them. What `undo` does not hold and is in
/// the way is moved to `replaced/<undo>` beside the checkpoints, never deleted.
/// Files that were left out at the checkpoint stay.
pub fn restore(name: String, undo undo: String) -> String {
  let differ = fn(filter, into) {
    "git diff-tree -r --no-renames --name-only -z --diff-filter="
    <> filter
    <> " "
    <> ref(name)
    <> " \"$now\""
    <> checked_paths
    <> " > \"$store/"
    <> into
    <> "\""
  }
  script([
    exists(name),
    ": > \"$store/held\"",
    "if fits; then save "
      <> undo
      <> "; git ls-tree -r -z --name-only "
      <> ref(undo)
      <> " | sort -z > \"$store/held\"; fi",
    "remember_closed_parent",
    "open_up " <> name,
    "compare " <> name,
    "now=$(git write-tree)",
    differ("A", "added"),
    differ("DMT", "back"),
    // A file at the parent cannot be restored over reserved state.
    "if keep_admin_parent; then sed -zi '/^\\.kumonren$/d' \"$store/back\"; fi",
    "export REPLACED=\"$store/replaced/" <> undo <> "\"",
    "remove_added",
    "xargs -0 -r sh -c \"$clear_the_way\" sh < \"$store/back\"",
    "keep_replaced",
    "git read-tree " <> ref(name),
    "git ls-files -z -- "
      <> script_mailboxes
      <> " "
      <> worktrees
      <> " | git update-index -z --force-remove --stdin",
    "put_back " <> name,
  ])
}

/// A checkpoint of the list. Its name is the id of a turn; with
/// `.undo-<number>` it holds the files as they were before a restore.
pub type Saved {
  Saved(name: String, turn_id: String, time: Int, before_restore: Bool)
}

/// A file that differs: `added`, `removed` or `changed`.
pub type File {
  File(status: String, path: String)
}

/// The output of `changes`. `cut` tells that only the beginning is there.
pub type Changes {
  Changes(files: List(File), patch: String, cut: Bool)
}

/// The output of `list_all`. Other lines, such as warnings, are left out.
pub fn parse_list(output: String) -> List(Saved) {
  use line <- list.filter_map(string.split(output, "\n"))
  case string.split(line, " ") {
    [name, time] ->
      case int.parse(time), is_name(name) {
        Ok(time), True -> Ok(saved(name, time))
        _, _ -> Error(Nil)
      }
    _ -> Error(Nil)
  }
}

fn saved(name: String, time: Int) -> Saved {
  case string.split_once(name, ".undo-") {
    Ok(#(turn_id, _)) -> Saved(name, turn_id, time, True)
    Error(Nil) -> Saved(name, name, time, False)
  }
}

pub fn parse_changes(output: String) -> Changes {
  let #(names, patch) = case string.split_once(output, "\n\n") {
    Ok(parts) -> parts
    Error(Nil) -> #(output, "")
  }
  let files = {
    use line <- list.filter_map(string.split(names, "\n"))
    case string.split_once(line, "\t") {
      Ok(#("A", path)) -> Ok(File("added", path))
      Ok(#("D", path)) -> Ok(File("removed", path))
      Ok(#(_, path)) -> Ok(File("changed", path))
      Error(Nil) -> Error(Nil)
    }
  }
  Changes(
    files:,
    patch:,
    cut: string.code_unit_size(output) >= changes_limit - 4,
  )
}

/// Whether `text` may name a checkpoint.
pub fn is_name(text: String) -> Bool {
  text != ""
  && string.length(text) <= 200
  && !string.starts_with(text, ".")
  && !string.ends_with(text, ".")
  && !string.contains(text, "..")
  && list.all(string.to_graphemes(text), string.contains(
    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.",
    _,
  ))
}

fn ref(name: String) -> String {
  "refs/checkpoints/" <> name
}

fn exists(name: String) -> String {
  "git rev-parse -q --verify "
  <> ref(name)
  <> " >/dev/null || exit "
  <> int.to_string(unknown)
}

fn script(steps: List(String)) -> String {
  prelude <> "\n" <> string.join(steps, "\n")
}

/// `sync` puts the files of the working directory into the private index;
/// `save` commits it, and notes the files that it leaves out: too large, not
/// readable, or gone while they were read. A directory that cannot be read ends
/// with a slash there. It also notes the permissions, of which git keeps one
/// bit. `compare`
/// makes the index what is there now of what a checkpoint can speak of. Ignore
/// rules and filters of the person are not applied: the files are kept byte for
/// byte. Repositories below are read as plain files. The agent can write into
/// the private repository, so its settings are written anew on every run. A git
/// that was killed leaves its lock file there; only the holder of the lock runs
/// git in it, so such a file is stale and removed.
const prelude = "set -e
export LC_ALL=C
command -v git >/dev/null || exit 3
store=\"$PWD/" <> directory <> "\"
mkdir -p \"$store\"
printf '*\\n' > \"$store/.gitignore\"
if command -v flock >/dev/null; then
  exec 9>\"$store/lock\"; flock -w 30 9
  [ ! -d \"$store/git\" ] || find \"$store/git\" -type f -name '*.lock' -delete
fi
export GIT_DIR=\"$store/git\" GIT_WORK_TREE=\"$PWD\" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=kumonren GIT_AUTHOR_EMAIL=checkpoint@localhost GIT_COMMITTER_NAME=kumonren GIT_COMMITTER_EMAIL=checkpoint@localhost
[ -d \"$GIT_DIR\" ] || git init -q
rm -rf \"$GIT_DIR/config\" \"$GIT_DIR/commondir\" \"$GIT_DIR/info/attributes\"
printf '[core]\\nrepositoryformatversion = 0\\nbare = false\\nautocrlf = false\\nhooksPath = /dev/null\\nfsmonitor = false\\nbigFileThreshold = 8m\\n' > \"$GIT_DIR/config\"
mkdir -p \"$GIT_DIR/info\"
printf '* -text -eol -filter -ident -working-tree-encoding\\n' > \"$GIT_DIR/info/attributes\"
# What vanishes meanwhile makes find fail, but it has listed all the rest.
walk() {
  find . \\( -name .git -o -name node_modules -o -name .venv -o -name venv -o -name __pycache__ -o -name target -o -name .cache -o -path ./" <> directory <> " -o -path ./" <> script_mailboxes <> " -o -path ./" <> worktrees <> " -o -path ./.npm -o -path ./.cargo -o -path ./.rustup -o -path ./.local \\) -prune -o \\( \"$@\" \\) || true
}
has_admin_children() {
  for leaf in " <> script_mailboxes <> " " <> worktrees <> "; do
    [ ! -e \"$1/${leaf#*/}\" ] && [ ! -L \"$1/${leaf#*/}\" ] || return 0
  done
  return 1
}
keep_admin_parent() {
  [ -d ./.kumonren ] && [ ! -L ./.kumonren ] &&
    { [ ! -x ./.kumonren ] || has_admin_children ./.kumonren; }
}
closed() { walk -type d \\( ! -readable -o ! -executable \\) -prune \"$@\"; }
files() { closed -o \\( -type f -size -8192k -readable -o -type l \\) \"$@\"; }
left_out() { closed -printf '%P/\\0' -o -type f \\( ! -size -8192k -o ! -readable \\) -printf '%P\\0'; }
modes() { closed -o \\( -type f -size -8192k -readable -o -type d \\) \"$@\" -printf '%m %P\\0'; }
fits() { files -printf '%s\\n' | awk '{ n += 1; b += $1 } END { exit (n > 20000 || b > 536870912) }'; }
hold() {
  git ls-files -z | sort -z | comm -z -23 - \"$store/now\" | git update-index -z --force-remove --stdin &&
    git update-index -z --add --replace --remove --stdin < \"$store/now\"
}
# Other programs may change the files meanwhile: look again.
sync() {
  fits || exit 4
  for try in 1 2 3; do
    files -printf '%P\\0' | sort -z > \"$store/now\"
    if hold; then return; fi
  done
  exit 1
}
save() {
  sync
  { left_out; git ls-files -z | sort -z | comm -z -13 - \"$store/now\"; } > \"$store/left\"
  git update-ref \"refs/left/$1\" \"$(git hash-object -w --stdin < \"$store/left\")\"
  modes > \"$store/modes\"
  git update-ref \"refs/modes/$1\" \"$(git hash-object -w --stdin < \"$store/modes\")\"
  commit=$(git commit-tree \"$(git write-tree)\" -m checkpoint)
  git update-ref \"refs/checkpoints/$1\" \"$commit\"
}
compare() {
  if fits; then sync; else
    git read-tree \"refs/checkpoints/$1\"
    git ls-files -z | sort -z > \"$store/tracked\"
    files -printf '%P\\0' | sort -z | comm -z -12 \"$store/tracked\" - > \"$store/now\"
    hold
  fi
  git cat-file blob \"refs/left/$1\" > \"$store/left\"
  git update-index -z --force-remove --stdin < \"$store/left\"
  # All that is below a directory that could not be read then.
  sed -nz 's|/$||p' \"$store/left\" | GIT_LITERAL_PATHSPECS=1 xargs -0 -r git ls-files -z -- | git update-index -z --force-remove --stdin
  mark=$(echo 'a file of 8 MiB or more, or one that cannot be read' | git hash-object -w --stdin)
  left_out | sort -z > \"$store/left\"
  git ls-tree -r -z --name-only \"refs/checkpoints/$1\" | sort -z | comm -z -12 - \"$store/left\" | xargs -0 -r printf \"100644 $mark\\t%s\\0\" | git update-index -z --add --replace --index-info
}
# Files added since the checkpoint that the undo holds, and the directories that
# they leave empty.
remove_added() {
  sort -z \"$store/added\" | comm -z -12 - \"$store/held\" > \"$store/now\"
  mv \"$store/now\" \"$store/added\"
  xargs -0 -r rm -f -- < \"$store/added\"
  xargs -0 -r dirname -z -- < \"$store/added\" | sort -zu | { grep -zvx '\\.' || true; } | xargs -0 -r rmdir -p --ignore-fail-on-non-empty -- 2>/dev/null || true
}
# Keeps what is about to be written over and is not held by the undo. A hard
# link keeps the content, because git removes a file before it writes it.
keep_replaced() {
  walk ! -type d -printf '%P\\0' | sort -z | comm -z -23 - \"$store/held\" > \"$store/present\"
  sort -z \"$store/back\" | comm -z -12 - \"$store/present\" > \"$store/aside\"
  [ ! -s \"$store/aside\" ] || { mkdir -p \"$REPLACED\"; xargs -0 -r cp -P -l --parents -t \"$REPLACED\" -- < \"$store/aside\"; }
}
# A closed admin parent may hold reserved state. Keep its entry mode on failure.
remember_closed_parent() {
  [ ! -L ./.kumonren ] && [ -d ./.kumonren ] &&
    ! { [ -r ./.kumonren ] && [ -x ./.kumonren ]; } || return 0
  script_parent=$(stat -c '%d:%i:%a' -- ./.kumonren)
  trap 'status=$?
    if ! close_script_parent && [ \"$status\" -eq 0 ]; then status=1; fi
    exit \"$status\"' EXIT
}
close_script_parent() (
  [ ! -L ./.kumonren ] && [ -x ./.kumonren ] || return 0
  current=$(stat -c '%d:%i' -- ./.kumonren) || return 1
  [ \"$current\" = \"${script_parent%:*}\" ] || return 0
  # Pin the directory for chmod so a rename after the check cannot redirect it.
  cd -P ./.kumonren || return 1
  current=$(stat -c '%d:%i:%a' -- .) || return 1
  [ \"${current%:*}\" = \"${script_parent%:*}\" ] && [ \"$current\" != \"$script_parent\" ] || return 0
  has_admin_children . || return 0
  chmod \"0000${script_parent##*:}\" -- .
)
# Opens to their owner the directories that the checkpoint could read and that
# are closed now, the outer ones first: their files are compared and written like
# all others, and give_modes sets the mode at the end. Never through a link.
open_up() {
  git cat-file blob \"refs/modes/$1\" 2>/dev/null | xargs -0 -r sh -c '
    for entry; do
      p=./${entry#* }
      case \"$p\" in ./" <> script_mailboxes <> "|./" <> script_mailboxes <> "/*|./" <> worktrees <> "|./" <> worktrees <> "/*) continue ;; esac
      if [ -d \"$p\" ] && ! { [ -r \"$p\" ] && [ -x \"$p\" ]; } && [ \"$(realpath -- \"$p\")\" = \"$(pwd -P)/${entry#* }\" ]; then chmod u+rwx \"$p\" || true; fi
    done' sh
}
# Writes the files, then gives all that the checkpoint knows its permissions, also
# when a file could not be written. Until then nobody else can read a file. An
# old checkpoint has no permissions.
put_back() {
  if git rev-parse -q --verify \"refs/modes/$1\" >/dev/null; then
    failed=
    (umask 077; git checkout-index -f -z --stdin < \"$store/back\") || failed=1
    give_modes \"$1\"
    [ -z \"$failed\" ]
  else
    git checkout-index -f -z --stdin < \"$store/back\"
  fi
}
# One chmod for each mode. Zeros in front also clear the setgid of a directory.
give_modes() {
  modes ! -path . -user \"$(id -u)\" | sort -z > \"$store/modes\"
  # Leave reserved state reachable even when the saved parent mode was closed.
  if keep_admin_parent; then sed -zi '/^[0-7]* \\.kumonren$/d' \"$store/modes\"; fi
  sed -z 's/^[0-7]* //' \"$store/modes\" | sort -z > \"$store/mine\"
  git cat-file blob \"refs/modes/$1\" | sort -z | comm -z -23 - \"$store/modes\" > \"$store/differ\"
  for mode in $(sed -nz 's/^\\([0-7]\\{1,4\\}\\) .*/\\1/p' \"$store/differ\" | sort -zu | tr '\\0' ' '); do
    sed -nz \"s/^$mode //p\" \"$store/differ\" | sort -z | comm -z -12 - \"$store/mine\" | xargs -0 -r chmod \"0000$mode\" -- || failed=1
  done
}
# Moves away a directory where a file of the checkpoint was, and a file or a
# link where its directory was. Only those few start a process.
clear_the_way='
aside() { mkdir -p \"$REPLACED/$(dirname -- \"$1\")\"; mv -- \"./$1\" \"$REPLACED/$1\"; }
for p; do
  d= rest=$p
  while case $rest in */*) true ;; *) false ;; esac; do
    d=$d${rest%%/*} rest=${rest#*/}
    if [ -L \"./$d\" ] || { [ -e \"./$d\" ] && [ ! -d \"./$d\" ]; }; then aside \"$d\"; fi
    d=$d/
  done
  if [ -d \"./$p\" ] && [ ! -L \"./$p\" ]; then
    find \"./$p\" -depth -type d -empty -delete
    if [ -e \"./$p\" ]; then aside \"$p\"; fi
  fi
done
'"
