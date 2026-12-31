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

const selections = agent_checkpoints.worktree_selections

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
      <> write_selection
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
    locations <> isolated_checkout.locking <> write_selection <> clear_selected,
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
        locations <> read_selection <> "read_selection\n[[ $base == off ]]\n",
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
state=" <> selections <> "/$key
selector=$state/selected
checkout_parents=(.kumonren " <> namespace <> " \"$root\")
state_parents=(" <> selections <> " \"$state\")
[[ -x . ]] || exit 41
entry() { [[ -e $1 || -L $1 ]]; }
existing() {
  local dir
  for dir; do
    entry \"$dir\" || return 1
    directory \"$dir\"
    [[ -x $dir ]] || exit 41
  done
}
state_exists() { existing \"${state_parents[@]}\"; }
checkout_exists() { existing \"${checkout_parents[@]}\"; }
published() {
  local base=$1 dir=$root/$1
  existing \"${checkout_parents[@]}\" \"$dir\" \"$dir/work\" \"$dir/work/.git\" || exit 41
  owned \"$dir/work/.git/" <> marker <> "\" \"" <> marker <> ":$key:$base\"
}
"

const read_selection =
  "read_selection() {
  base=off
  if state_exists; then
    regular \"$selector\"
    IFS= read -r base < <(head -c 41 -- \"$selector\") || exit 41
    [[ $base == off || $base =~ ^[0-9a-f]{40}$ ]] || exit 41
    owned \"$selector\" \"$base\"
  elif checkout_exists; then
    # A registered checkout without routing metadata needs an explicit switch or off.
    exit 41
  fi
}
"

const write_selection =
  "ensure_directories() {
  local dir
  for dir; do
    ensure_directory \"$dir\"
    [[ -x $dir ]] || exit 41
  done
}
locked_selector() {
  state_exists || exit 41
  [[ $state -ef /proc/self/fd/9 ]] || exit 41
  selector=/proc/self/fd/9/selected
  if entry \"$selector\"; then regular \"$selector\"; fi
}
lock_selector() {
  created=no
  ensure_directories \"${state_parents[0]}\"
  if ! entry \"$state\" && mkdir -- \"$state\"; then
    created=yes
  fi
  lock_directory \"$state\"
  locked_selector
}
publish_selection() {
  locked_selector
  pending=$(mktemp /proc/self/fd/9/.selected.XXXXXXXX)
  trap 'rm -f -- \"$pending\"' EXIT
  printf '%s\\n' \"$1\" > \"$pending\"
  mv -Tf -- \"$pending\" \"$selector\"
  trap - EXIT
}
"

const set_selected = "base=$2
lock_selector
# Leave a failed first attempt explicitly off; never repair a lost selection this way.
if [[ $created == yes ]] && ! entry \"$selector\" && ! checkout_exists; then
  publish_selection off
fi
ensure_directories \"${checkout_parents[@]}\" \"$root/$base\"
prepare \"$root/$base\" \"$base\" \"worktree-$key\" " <> marker <> " \"" <> marker <> ":$key:$base\"
published \"$base\"
publish_selection \"$base\"
"

const clear_selected =
  "state_exists || checkout_exists || exit 0
lock_selector
publish_selection off
"

const read_selected = read_selection <> "read_selection
[[ $base != off ]] || exit 43
published \"$base\"
printf '%s\\n' \"$base\"
"
