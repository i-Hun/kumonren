//// One cwd decision for the user work of the whole turn, not for its admin
//// commands. A broken selection never becomes an ordinary home directory.

import agent_loop
import engine/commands.{type Commands}
import engine/hub_client.{type Turn}
import engine/launcher.{type Launcher}
import engine/sandbox
import engine/worktree_claim
import engine/worktree_fs
import gleam/option.{None, Some}

pub type Scope {
  Home
  CheckedHome(key: String)
  Checkout(path: String)
  Busy
  Blocked
}

pub fn of_turn(turn: Turn, launcher: Launcher, door: Commands) -> Scope {
  case turn.worktree, turn.sandbox {
    Some(worktree_claim.Worktree(key, _)),
      Some(hub_client.Sandbox(home: hub_client.Kept, ..))
    -> {
      let look = fn(command, seconds) {
        sandbox.look(launcher, door, command, seconds)
      }
      case worktree_fs.inspect(look, key) {
        Ok(None) -> Home
        Ok(Some(path)) -> Checkout(path)
        Error(worktree_fs.SandboxFailure(failure))
          if failure == agent_loop.sandbox_not_running
        ->
          case launcher.state() {
            // Do not create a sandbox just to inspect it. When a tool starts
            // it, check that the disk it got has no outstanding selection.
            Ok(launcher.Absent) -> CheckedHome(key)
            Ok(launcher.Running)
            | Ok(launcher.Stopped)
            | Ok(launcher.Changing)
            | Ok(launcher.Broken)
            | Error(_) -> Blocked
          }
        Error(worktree_fs.SandboxFailure(_))
        | Error(worktree_fs.InvalidKey)
        | Error(worktree_fs.InvalidCommit)
        | Error(worktree_fs.TimedOut)
        | Error(worktree_fs.UnsafeCheckout)
        | Error(worktree_fs.UnavailableCommit)
        | Error(worktree_fs.Failed) -> Blocked
      }
    }
    Some(worktree_claim.Worktree(..)),
      Some(hub_client.Sandbox(home: hub_client.MainBusy, ..))
    -> Busy
    None, Some(hub_client.Sandbox(..))
    | None, None
    | Some(worktree_claim.Worktree(..)), None
    | Some(worktree_claim.Worktree(..)),
      Some(hub_client.Sandbox(home: hub_client.OneTurn, ..))
    | Some(worktree_claim.Worktree(..)),
      Some(hub_client.Sandbox(home: hub_client.TaskDisk, ..))
    -> Home
  }
}

pub fn prefix(scope: Scope) -> String {
  case scope {
    Home | Busy -> ""
    Checkout(path) -> worktree_fs.prefix(path)
    CheckedHome(key) -> worktree_fs.unselected_prefix(key)
    Blocked ->
      "printf '%s\\n' 'The selected working directory is unavailable; no command was run.' >&2\nexit 41\n"
  }
}

pub fn notice(scope: Scope) -> String {
  case scope {
    Home | CheckedHome(_) -> ""
    Checkout(_) ->
      "\nRelative shell and file work starts in this conversation's selected checkout."
    Busy ->
      "\nThe kept disk and any selected worktree are unavailable for this turn. Shell and file work use the temporary sandbox."
    Blocked ->
      "\nThe conversation's working directory could not be verified. Shell and file work will not run in the usual sandbox directory instead."
  }
}
