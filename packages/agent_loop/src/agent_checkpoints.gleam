//// Automatic checkpoints of the files in a sandbox. These are the
//// texts of the shell commands: the engine takes a checkpoint, the hub lists,
//// compares and restores them. A private git directory beside the files holds
//// them, so a repository of the person is never touched.

import agent_checkpoints/shell
import gleam/int
import gleam/list
import gleam/string

/// Where the checkpoints are, below the working directory of commands.
pub const directory = shell.directory

/// Exit code: the sandbox has no git.
pub const no_git = 3

/// Exit code: more files, or more bytes, than a checkpoint takes.
pub const too_large = 4

/// Exit code: there is no checkpoint with this name.
pub const unknown = 5

/// Most bytes of the output of `changes`.
const changes_limit = 60_000

const script_mailboxes = shell.script_mailboxes

pub const worktrees = shell.worktrees

pub const worktree_selections = shell.worktree_selections

const checked_paths =
  " -- ':(top,exclude,literal)"
  <> script_mailboxes
  <> "' ':(top,exclude,literal)"
  <> worktrees
  <> "' ':(top,exclude,literal)"
  <> worktree_selections
  <> "'"

/// How long one of these commands may run.
pub const seconds = 60

/// Work that goes on gets a checkpoint again after this many minutes.
pub const minutes = 10

/// Most tries without a checkpoint that are remembered.
const missed_limit = 20

/// Of the later checkpoints of turns so many of the newest stay, and before them
/// as many again with one of an hour.
const later_limit = 12

/// Most checkpoints of all kinds.
const limit = 50

/// Saves the files for a turn that is about to change them: at its first change,
/// and again when the last try is `minutes` old. The first checkpoint has the id
/// of the turn as its name. `turn_id` is safe to use unquoted: see `is_name`.
pub fn take(turn_id: String) -> String {
  script([
    "now=$(date +%s)",
    "name=" <> turn_id,
    "if [ \"$(cat \"$store/tried\" 2>/dev/null)\" = " <> turn_id <> " ]; then",
    "  [ -z \"$(find \"$store/tried\" -mmin -"
      <> int.to_string(minutes)
      <> ")\" ] || exit 0",
    "  name=$name.at-$now",
    // Never over the files of the start, should `tried` be gone.
    "elif git rev-parse -q --verify "
      <> ref(turn_id)
      <> " >/dev/null; then name=$name.at-$now; fi",
    "printf %s " <> turn_id <> " > \"$store/tried\"",
    // Counts as missed until it is saved, also when this script is killed.
    "{ tail -n "
      <> int.to_string(missed_limit - 1)
      <> " \"$store/missed\" 2>/dev/null || true; echo \""
      <> turn_id
      <> " $now 1\"; } > \"$store/missing\"",
    "mv \"$store/missing\" \"$store/missed\"",
    "trap '[ $? != "
      <> int.to_string(too_large)
      <> " ] || sed -i \"\\$s/1\\$/"
      <> int.to_string(too_large)
      <> "/\" \"$store/missed\"' EXIT",
    "save \"$name\"",
    "sed -i '$d' \"$store/missed\"",
    forget_old(and: repack),
    // In the background it would keep the lock.
    "git -c gc.autoDetach=false -c gc.pruneExpire=now gc --auto -q >/dev/null 2>&1 || true",
  ])
}

/// Long work must not push out the starts of turns, so its later checkpoints
/// have a share of their own. What only a forgotten one held is deleted, because
/// a turn may save large files many times.
fn forget_old(and more: String) -> String {
  "git for-each-ref --sort=-committerdate --format='%(refname:lstrip=2) %(committerdate:unix)' refs/checkpoints | awk -v most="
  <> int.to_string(later_limit)
  <> " -v limit="
  <> int.to_string(limit)
  <> " '
  $1 ~ /[.]at-/ && ++later > most && (hour[int($2 / 3600)]++ || ++older > most) { print $1; next }
  ++kept > limit { print $1 }' > \"$store/old\"
if [ -s \"$store/old\" ]; then
  while read -r old; do
    for part in checkpoints left modes; do git update-ref -d \"refs/$part/$old\"; done
  done < \"$store/old\"
  "
  <> more
  <> "
  git prune --expire=now
fi"
}

/// A pack keeps what nothing needs any more. To write it anew reads the whole
/// store, so that happens once a day at most, without a search for similar
/// files, and never for longer than leaves time for the checkpoint itself.
const repack =
  "if ls \"$GIT_DIR\"/objects/pack/*.pack >/dev/null 2>&1 && [ -z \"$(find \"$store/packed\" -mmin -1440 2>/dev/null)\" ]; then
    touch \"$store/packed\"
    timeout 20 git -c pack.window=0 repack -adq || true
  fi"

/// One line for each checkpoint, the newest first: its name and Unix time. Then
/// one for each try that saved nothing: `missed`, the turn, its time and the exit
/// code.
pub fn list_all() -> String {
  // The sandbox may be new, but without git it will never have one.
  "command -v git >/dev/null || exit "
  <> int.to_string(no_git)
  <> "\n[ -d "
  <> directory
  <> "/git ] || exit 0\n"
  <> script([
    "git for-each-ref --sort=-committerdate --format='%(refname:lstrip=2) %(committerdate:unix)' refs/checkpoints",
    "sed 's/^/missed /' \"$store/missed\" 2>/dev/null || true",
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
      <> " "
      <> worktree_selections
      <> " | git update-index -z --force-remove --stdin",
    "put_back " <> name,
    // The files are back: no failure here may tell otherwise.
    "( " <> forget_old(and: "") <> " ) || true",
  ])
}

/// A checkpoint of the list. The name of the first of a turn is the id of the
/// turn, a later one adds `.at-<time>`; with `.undo-<number>` it holds the files
/// as they were before a restore.
pub type Saved {
  Saved(name: String, turn_id: String, time: Int, before_restore: Bool)
}

/// A try of a turn that saved nothing.
pub type Missed {
  Missed(turn_id: String, time: Int, too_large: Bool)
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

/// Of the same output, the newest first.
pub fn parse_missed(output: String) -> List(Missed) {
  use missed, line <- list.fold(string.split(output, "\n"), [])
  case string.split(line, " ") {
    ["missed", turn_id, time, code] ->
      case int.parse(time), is_name(turn_id) {
        Ok(time), True -> [
          Missed(turn_id, time, code == int.to_string(too_large)),
          ..missed
        ]
        _, _ -> missed
      }
    _ -> missed
  }
}

fn saved(name: String, time: Int) -> Saved {
  Saved(
    name:,
    turn_id: turn_of(name),
    time:,
    before_restore: string.contains(name, ".undo-"),
  )
}

/// The turn that a checkpoint belongs to.
pub fn turn_of(name: String) -> String {
  let before = fn(name, mark) {
    case string.split_once(name, mark) {
      Ok(#(turn_id, _)) -> turn_id
      Error(Nil) -> name
    }
  }
  name |> before(".undo-") |> before(".at-")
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
  shell.prelude <> "\n" <> string.join(steps, "\n")
}
