//// The commands that a turn runs outside the model, in its sandbox: the check
//// of a goal after the model and the script of a trigger before it

import agent_loop.{type PortError}
import engine/checkpoint
import engine/commands
import engine/hub_client.{type Check, type Checked, type Send, type Turn, Call}
import engine/launcher.{type Launcher}
import engine/sandbox
import gleam/bool
import gleam/dynamic/decode
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// The characters of the output of a command that the hub keeps.
const output_limit = 8000

/// What the script of a turn says about it.
pub type Scripted {
  NoScript
  /// It ended with 0: this is the answer, and no model is called.
  Nothing(answer: String)
  /// The model is called and reads this after the message.
  Something(note: String)
}

/// A script that cannot run is no sign that all is well.
pub fn without_sandbox(turn: Turn) -> Scripted {
  case turn.script {
    None -> NoScript
    Some(_) -> Something("The script did not run: there is no sandbox for it.")
  }
}

/// Runs the script of the turn, if it has one.
pub fn run(
  turn: Turn,
  launcher: Launcher,
  door: commands.Commands,
  prefix: String,
) -> Scripted {
  case turn.script {
    None -> NoScript
    Some(script) -> {
      keep(turn, launcher, door)
      said(command(script, launcher, door, prefix))
    }
  }
}

pub type CheckSandbox {
  CheckSandbox(launcher: Launcher, door: commands.Commands, prefix: String)
}

/// Looks up a marked goal's block before deciding whether to run its command.
pub fn check(
  send: Send,
  turn: Turn,
  sandbox: Option(CheckSandbox),
  answer: String,
) -> Result(Option(Checked), PortError) {
  case turn.check {
    None -> Ok(None)
    Some(check) -> {
      use blocked <- result.map(result_blocked(send, turn, check.precheck))
      use <- bool.guard(blocked, None)
      // On personal cards an older agent can report a block in its answer.
      use <- bool.guard(
        check.blocked_prefix
          && string.starts_with(string.trim(answer), "Blocked:"),
        None,
      )
      case sandbox {
        None -> None
        Some(CheckSandbox(launcher, door, prefix)) -> {
          keep(turn, launcher, door)
          command(check, launcher, door, prefix)
        }
      }
    }
  }
}

/// Ask once for marked checks, including after the model loses the tool.
fn result_blocked(
  send: Send,
  turn: Turn,
  precheck: Bool,
) -> Result(Bool, PortError) {
  use <- bool.guard(!precheck, Ok(False))
  Call(
    path: hub_client.path(turn, "pre-check"),
    token: turn.token,
    key: "pre-check",
    body: "{}",
    timeout_ms: hub_client.renew_period_ms(turn),
  )
  |> send
  |> hub_client.decode_reply(decode.at(["blocked"], decode.bool))
}

/// Both commands may change files, also before any tool of the model has.
fn keep(turn: Turn, launcher: Launcher, door: commands.Commands) -> Nil {
  checkpoint.of_turn(turn, door, fn(command, seconds) {
    sandbox.run(launcher, door, command, seconds)
  })
}

fn said(ran: Option(Checked)) -> Scripted {
  case ran {
    None -> Something("The script could not be run.")
    Some(hub_client.Checked(exit_code: 0, output:)) ->
      Nothing(case string.trim(output) {
        "" -> "The script found nothing to report."
        _ -> "The script found nothing to report. Its output:\n\n" <> output
      })
    Some(hub_client.Checked(exit_code:, output:)) ->
      Something(
        "The script ended with "
        <> int.to_string(exit_code)
        <> ". Its output:\n\n"
        <> output,
      )
  }
}

/// Without a result the hub takes a goal as not met: a sandbox that failed is
/// no success. None when the command did not run.
fn command(
  check: Check,
  launcher: Launcher,
  door: commands.Commands,
  prefix: String,
) -> Option(Checked) {
  // Foreground bash reports the remote status as text, not an exit code.
  use <- bool.guard(string.starts_with(check.command, "kumonren-get "), None)
  case
    sandbox.run(launcher, door, prefix <> check.command, check.timeout_seconds)
  {
    Error(_) -> None
    Ok(output) -> {
      let exit_code = case
        output.ending == agent_loop.timed_out && output.exit_code == 0
      {
        True -> 124
        False -> output.exit_code
      }
      let length = string.length(output.text)
      let text = case length > output_limit {
        True -> string.slice(output.text, length - output_limit, output_limit)
        False -> output.text
      }
      Some(hub_client.Checked(exit_code:, output: text))
    }
  }
}
