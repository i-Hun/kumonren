//// How a turn uses its sandbox: when it starts, and how a stop ends what may
//// still run there.

import agent_loop.{type SandboxFailure, type SandboxOutput}
import engine/commands.{type Commands}
import engine/launcher.{type Launcher, Absent, Stopped}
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
  let not_running = Error(agent_loop.sandbox_not_running())
  let first = send(launcher, door, command, seconds)
  case first == not_running {
    False -> first
    True ->
      case launcher.start() {
        Ok(Nil) -> send(launcher, door, command, seconds)
        Error(Nil) -> not_running
      }
  }
}

fn send(
  launcher: Launcher,
  door: Commands,
  command: String,
  seconds: Int,
) -> Result(SandboxOutput, SandboxFailure) {
  case commands.enter(door) {
    False -> Error(agent_loop.sandbox_refused("the turn is stopped"))
    True -> {
      let outcome = launcher.run(command, seconds)
      case outcome == Error(agent_loop.sandbox_unavailable()) {
        True -> Nil
        False -> commands.leave(door)
      }
      outcome
    }
  }
}

/// After `Ok` no command of the turn runs, and none will. The sandbox stops only
/// if one may still run, because other sessions of the agent work in it too.
///
/// The launcher can stop only the whole sandbox, so their commands are
/// interrupted as well. Their turns go on: the model reads that the outcome is
/// unknown, the next call starts the sandbox again, and the files are still
/// there.
pub fn silence(
  launcher: Launcher,
  door: Commands,
  limit_ms: Int,
) -> Result(Nil, Nil) {
  let deadline = ffi.monotonic_ms() + limit_ms
  use <- bool.guard(commands.close(door) == 0, Ok(Nil))
  // Either request can outlive the entire stop budget.
  let reply = process.new_subject()
  let worker =
    process.spawn(fn() {
      let outcome =
        until(deadline, launcher.stop)
        |> result.try(fn(_) { until(deadline, fn() { stopped(launcher) }) })
      process.send(reply, outcome)
    })
  let remaining = int.max(0, deadline - ffi.monotonic_ms())
  let answer = process.receive(reply, within: remaining)
  case answer, ffi.monotonic_ms() < deadline {
    Ok(outcome), True -> outcome
    Ok(_), False -> Error(Nil)
    Error(Nil), _ -> {
      renewal.stop(worker)
      let _ = process.receive(reply, within: 0)
      Error(Nil)
    }
  }
}

fn stopped(launcher: Launcher) -> Result(Nil, Nil) {
  case launcher.state() {
    Ok(Stopped) | Ok(Absent) -> Ok(Nil)
    Ok(_) | Error(Nil) -> Error(Nil)
  }
}

fn until(deadline: Int, attempt: fn() -> Result(Nil, Nil)) -> Result(Nil, Nil) {
  use <- bool.guard(ffi.monotonic_ms() >= deadline, Error(Nil))
  case attempt() {
    Ok(Nil) -> Ok(Nil)
    Error(Nil) ->
      case ffi.monotonic_ms() + poll_ms < deadline {
        True -> {
          process.sleep(poll_ms)
          until(deadline, attempt)
        }
        False -> Error(Nil)
      }
  }
}
