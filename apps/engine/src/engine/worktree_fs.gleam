//// Persist the chosen checkout in the sandbox, not in conversation history.

import agent_checkpoints
import agent_loop
import engine/isolated_checkout
import engine/plugin_manifest
import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type Run =
  fn(String, Int) -> Result(agent_loop.SandboxOutput, agent_loop.SandboxFailure)

pub type Problem {
  InvalidKey
  InvalidCommit
  SandboxFailure(agent_loop.SandboxFailure)
  TimedOut
  UnsafeCheckout
  UnavailableCommit
  Failed
}

pub fn message(problem: Problem) -> String {
  case problem {
    InvalidKey -> "The conversation worktree is unavailable."
    InvalidCommit -> "Give a full lowercase commit SHA."
    SandboxFailure(_) ->
      "The sandbox did not answer; the worktree may have changed."
    TimedOut ->
      "The worktree command timed out; check or retry the same command."
    UnsafeCheckout ->
      "The worktree selection or checkout is unsafe; inspect it without resetting."
    UnavailableCommit -> "The project must contain the exact local commit."
    Failed -> "Could not access the local conversation worktree."
  }
}

const namespace = agent_checkpoints.worktrees

const marker = "kumonren-worktree"

fn root(key: String) -> String {
  namespace <> "/" <> key
}

fn work_path(key: String, base: String) -> String {
  root(key) <> "/" <> base <> "/work"
}

fn execute(
  run: Run,
  arguments: List(String),
  script: String,
  seconds: Int,
) -> Result(agent_loop.SandboxOutput, Problem) {
  use output <- result.try(
    run(isolated_checkout.command(arguments, script), seconds)
    |> result.map_error(SandboxFailure),
  )
  use <- bool.guard(output.ending != agent_loop.exited, Error(TimedOut))
  case output.exit_code {
    41 -> Error(UnsafeCheckout)
    42 -> Error(UnavailableCommit)
    _ -> Ok(output)
  }
}

fn completed(output: agent_loop.SandboxOutput) -> Result(Nil, Problem) {
  case output.exit_code {
    0 -> Ok(Nil)
    _ -> Error(Failed)
  }
}

pub fn select(run: Run, key: String, commit: String) -> Result(Nil, Problem) {
  use <- bool.guard(!isolated_checkout.hex(key, 64), Error(InvalidKey))
  use <- bool.guard(!isolated_checkout.hex(commit, 40), Error(InvalidCommit))
  use output <- result.try(execute(
    run,
    [key, commit],
    locations
      <> isolated_checkout.locking
      <> isolated_checkout.prepare
      <> set_selected,
    120,
  ))
  completed(output)
}

pub fn off(run: Run, key: String) -> Result(Nil, Problem) {
  use <- bool.guard(!isolated_checkout.hex(key, 64), Error(InvalidKey))
  use output <- result.try(execute(
    run,
    [key],
    locations <> isolated_checkout.locking <> clear_selected,
    10,
  ))
  completed(output)
}

/// The launcher reports only the canonical commit, never a path to trust.
pub fn inspect(run: Run, key: String) -> Result(Option(String), Problem) {
  use <- bool.guard(!isolated_checkout.hex(key, 64), Error(InvalidKey))
  use output <- result.try(execute(run, [key], locations <> read_selected, 10))
  case output.exit_code, output.extent == agent_loop.whole {
    43, True if output.text == "" -> Ok(None)
    0, True ->
      case string.split(output.text, "\n") {
        [commit, ""] ->
          case isolated_checkout.hex(commit, 40) {
            True -> Ok(Some(work_path(key, commit)))
            False -> Error(UnsafeCheckout)
          }
        _ -> Error(UnsafeCheckout)
      }
    _, _ -> Error(Failed)
  }
}

/// A shell prefix for the immutable per-turn selection, not the current pointer.
pub fn prefix(path: String) -> String {
  case string.split(path, "/") {
    [".kumonren", "worktrees", key, base, "work"] ->
      case isolated_checkout.hex(key, 64) && isolated_checkout.hex(base, 40) {
        True -> selected_prefix(key, base)
        False -> guarded("false")
      }
    _ -> guarded("false")
  }
}

/// A cold launcher may expose an existing disk only when a tool starts it.
pub fn unselected_prefix(key: String) -> String {
  case isolated_checkout.hex(key, 64) {
    True ->
      guarded(isolated_checkout.command(
        [key],
        locations <> "missing=0\nexisting\nselected\nexit 41\n",
      ))
    False -> guarded("false")
  }
}

fn selected_prefix(key: String, base: String) -> String {
  let root = root(key)
  let pinned = root <> "/" <> base
  let path = pinned <> "/work"
  let parents = string.join([".kumonren", namespace, root, pinned, path], " ")
  guarded(
    "__kumonren_origin=$(pwd -P) && (\n"
    <> isolated_checkout.guards
    <> "for dir in "
    <> parents
    <> "; do directory \"$dir\"; done\n) && cd -P -- "
    <> plugin_manifest.quoted("./" <> path)
    <> " && [ \"$(pwd -P)\" = \"${__kumonren_origin%/}/"
    <> path
    <> "\" ] && (\n"
    <> isolated_checkout.guards
    <> "directory .git\nowned .git/"
    <> marker
    <> " "
    <> plugin_manifest.quoted(marker <> ":" <> key <> ":" <> base)
    <> "\n)",
  )
  <> "unset __kumonren_origin\n"
}

fn guarded(command: String) -> String {
  "if ! {\n"
  <> command
  <> "\n}\nthen\n"
  <> "  printf '%s\\n' 'The conversation worktree could not be verified.' >&2\n"
  <> "  exit 41\nfi\n"
}

const locations = "key=$1
root=" <> namespace <> "/$key
selector=$root/selected
existing() {
  for dir in .kumonren " <> namespace <> " \"$root\"; do
    [[ -e $dir || -L $dir ]] || exit \"$missing\"
    directory \"$dir\"
  done
}
selected() {
  [[ -e $selector || -L $selector ]] || exit \"$missing\"
  regular \"$selector\"
}
published() {
  local base=$1 dir=$root/$1
  directory \"$dir\"
  directory \"$dir/work\"
  directory \"$dir/work/.git\"
  owned \"$dir/work/.git/" <> marker <> "\" \"" <> marker <> ":$key:$base\"
}
"

const locked_selector =
  "# Use the locked directory for selector changes.
locked_selector() {
  existing
  [[ $root -ef /proc/self/fd/9 ]] || exit 41
  selector=/proc/self/fd/9/selected
}
"

const set_selected = locked_selector <> "missing=1
base=$2
for dir in .kumonren " <> namespace <> " \"$root\"; do
  ensure_directory \"$dir\"
done
lock_directory \"$root\"
locked_selector
if [[ -e $selector || -L $selector ]]; then regular \"$selector\"; fi
ensure_directory \"$root/$base\"
prepare \"$root/$base\" \"$base\" \"worktree-$key\" " <> marker <> " \"" <> marker <> ":$key:$base\"
locked_selector
published \"$base\"
if [[ -e $selector || -L $selector ]]; then regular \"$selector\"; fi
pending=$(mktemp /proc/self/fd/9/.selected.XXXXXXXX)
trap 'rm -f -- \"$pending\"' EXIT
printf '%s\\n' \"$base\" > \"$pending\"
mv -Tf -- \"$pending\" \"$selector\"
trap - EXIT
"

const clear_selected = locked_selector <> "missing=0
existing
lock_directory \"$root\"
locked_selector
selected
rm -- \"$selector\"
"

const read_selected =
  "missing=43
existing
selected
IFS= read -r base < <(head -c 41 -- \"$selector\") || exit 41
[[ $base =~ ^[0-9a-f]{40}$ ]] || exit 41
owned \"$selector\" \"$base\"
published \"$base\"
printf '%s\\n' \"$base\"
"
