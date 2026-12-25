//// The commands that a turn runs outside the model, in its sandbox: the check
//// of a goal after the model (ADR-0076) and the script of a trigger before it
//// (ADR-0094).

import agent_loop
import engine/commands
import engine/hub_client.{type Check, type Checked, type Turn}
import engine/launcher.{type Launcher}
import engine/sandbox
import gleam/int
import gleam/option.{type Option, None, Some}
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
) -> Scripted {
  case turn.script {
    None -> NoScript
    Some(script) -> said(command(script, launcher, door))
  }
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
pub fn command(
  check: Check,
  launcher: Launcher,
  door: commands.Commands,
) -> Option(Checked) {
  case sandbox.run(launcher, door, check.command, check.timeout_seconds) {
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
