//// How a turn uses its sandbox: when it starts, and how a stop ends what may
//// still run there.

import agent_loop.{type SandboxFailure, type SandboxOutput}
import engine/commands.{type Commands}
import engine/launcher.{
  type Launcher, type State, Absent, Broken, Changing, Running, Stopped,
}
import engine/renewal
import ffi
import gleam/bool
import gleam/erlang/process
import gleam/int
import gleam/result

const poll_ms = 250

/// The sandbox starts when a command finds it stopped. That command did not run,
/// so it is sent once more, and only then.
pub fn run(
  launcher: Launcher,
  door: Commands,
  command: String,
  seconds: Int,
) -> Result(SandboxOutput, SandboxFailure) {
  start_if_needed(launcher, fn() { send(launcher, door, command, seconds) })
}

/// Only an explicit refusal that the command did not run permits another send.
pub fn start_if_needed(
  launcher: Launcher,
  ask: fn() -> Result(value, SandboxFailure),
) -> Result(value, SandboxFailure) {
  let not_running = Error(agent_loop.sandbox_not_running)
  let first = ask()
  use <- bool.guard(first != not_running, first)
  case launcher.start() {
    Ok(Nil) -> ask()
    Error(_) -> not_running
  }
}

/// Reads what a sandbox already holds: a stopped one starts for this, and one
/// that never ran is not created.
pub fn look(
  launcher: Launcher,
  door: Commands,
  command: String,
  seconds: Int,
) -> Result(SandboxOutput, SandboxFailure) {
  let ask = fn() { send(launcher, door, command, seconds) }
  let first = ask()
  use <- bool.guard(first != Error(agent_loop.sandbox_not_running), first)
  case launcher.state() {
    Ok(Stopped) ->
      case launcher.start() {
        Ok(Nil) -> ask()
        Error(_) -> first
      }
    Ok(Running) | Ok(Absent) | Ok(Changing) | Ok(Broken) | Error(_) -> first
  }
}

/// Sends the command once and never starts the sandbox.
pub fn send(
  launcher: Launcher,
  door: Commands,
  command: String,
  seconds: Int,
) -> Result(SandboxOutput, SandboxFailure) {
  case commands.enter(door) {
    False -> Error(agent_loop.sandbox_refused("the turn is stopped"))
    True -> {
      let outcome = launcher.run(command, seconds)
      case outcome == Error(agent_loop.sandbox_unavailable) {
        True -> Nil
        False -> commands.leave(door)
      }
      outcome
    }
  }
}

/// Why a command of the turn may still run.
pub type NotSilent {
  OutOfTime
  /// The sandbox was asked to stop and has not done it yet.
  StillThere(State)
  LauncherFailed(launcher.Failure)
}

/// After `Ok` no command or background process of the turn runs, and none will. Only stop the whole
/// sandbox if something may still run. The hub serializes turns that share it.
pub fn silence(
  launcher: Launcher,
  door: Commands,
  limit_ms: Int,
) -> Result(Nil, NotSilent) {
  let deadline = ffi.monotonic_ms() + limit_ms
  use <- bool.guard(commands.close(door) == 0, Ok(Nil))
  // Either request can outlive the entire stop budget.
  let reply = process.new_subject()
  let stop = fn() { launcher.stop() |> result.map_error(LauncherFailed) }
  let worker =
    process.spawn(fn() {
      let outcome =
        until(deadline, stop)
        |> result.try(fn(_) { until(deadline, fn() { stopped(launcher) }) })
      process.send(reply, outcome)
    })
  let remaining = int.max(0, deadline - ffi.monotonic_ms())
  let answer = process.receive(reply, within: remaining)
  case answer, ffi.monotonic_ms() < deadline {
    Ok(outcome), True -> outcome
    Ok(_), False -> Error(OutOfTime)
    Error(Nil), _ -> {
      renewal.stop(worker)
      let _ = process.receive(reply, within: 0)
      Error(OutOfTime)
    }
  }
}

fn stopped(launcher: Launcher) -> Result(Nil, NotSilent) {
  case launcher.state() {
    Ok(Stopped) | Ok(Absent) -> Ok(Nil)
    Ok(Running as state) | Ok(Changing as state) | Ok(Broken as state) ->
      Error(StillThere(state))
    Error(failure) -> Error(LauncherFailed(failure))
  }
}

fn until(
  deadline: Int,
  attempt: fn() -> Result(Nil, NotSilent),
) -> Result(Nil, NotSilent) {
  use <- bool.guard(ffi.monotonic_ms() >= deadline, Error(OutOfTime))
  case attempt() {
    Ok(Nil) -> Ok(Nil)
    Error(reason) ->
      case ffi.monotonic_ms() + poll_ms < deadline {
        True -> {
          process.sleep(poll_ms)
          until(deadline, attempt)
        }
        False -> Error(reason)
      }
  }
}
