//// What became of a program of `run_script`, in the words that the model reads.

import agent_loop.{type SandboxOutput}
import engine/script_mailbox.{type Cursor, InFlight, Waiting}
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/string

const shown = 30_000

const effects =
  " Earlier calls may have had effects; check what happened before starting a new program."

pub type Outcome {
  Finished(made: Int, output: SandboxOutput)
  NeedsPerson
  Stopped(made: Int, why: String)
  Unknown(made: Int, why: String)
  /// Lost, with nothing left to tell how far it got.
  Untraced(why: String)
}

/// Never claim that nothing was done when that is not known.
pub fn lost(
  left: Result(Cursor, script_mailbox.Problem),
  why: String,
) -> Outcome {
  case left {
    Error(_) -> Untraced(why)
    Ok(script_mailbox.Cursor(number:, phase: Waiting(_), ..)) ->
      Stopped(
        number - 1,
        why
          <> "; call "
          <> int.to_string(number)
          <> " waited for a person and was not sent",
      )
    Ok(script_mailbox.Cursor(number:, phase: InFlight(_), ..)) ->
      Unknown(number - 1, why)
    Ok(script_mailbox.Cursor(number:, phase: script_mailbox.Ready, ..)) ->
      Stopped(number - 1, why)
  }
}

/// Whether it succeeded and what is said about it, or `None` while it waits.
pub fn text(outcome: Outcome) -> Option(#(Bool, String)) {
  case outcome {
    NeedsPerson -> None
    Finished(made, output) -> Some(finished(made, output))
    Stopped(made, why) ->
      Some(#(
        False,
        "stopped: " <> why <> "\n[" <> calls(made) <> "]" <> effects,
      ))
    Untraced(why) ->
      Some(#(
        False,
        "stopped: "
          <> why
          <> "\n[the number of tool calls that it made is not known]"
          <> effects,
      ))
    Unknown(made, why) ->
      Some(#(
        False,
        "the call outcome is unknown: "
          <> why
          <> "\n[the program stopped at call "
          <> int.to_string(made + 1)
          <> "; "
          <> int.to_string(made)
          <> " before it]"
          <> effects,
      ))
  }
}

fn finished(made: Int, output: SandboxOutput) -> #(Bool, String) {
  let cut =
    string.length(output.text) > shown || output.extent != agent_loop.whole
  let printed = case cut {
    True ->
      string.slice(output.text, 0, shown)
      <> "\n[not all output is shown: print less]"
    False -> output.text
  }
  let text = printed <> "\n[" <> calls(made) <> "]"
  case output.exit_code, output.ending {
    0, ending if ending == agent_loop.exited -> #(True, text)
    code, ending -> {
      let why = case ending == agent_loop.timed_out {
        True ->
          "\n[the program ran for more than "
          <> int.to_string(script_mailbox.seconds)
          <> " seconds]"
        False -> ""
      }
      #(
        False,
        text <> "\n[exit code " <> int.to_string(code) <> "]" <> why <> effects,
      )
    }
  }
}

fn calls(made: Int) -> String {
  case made {
    1 -> "1 tool call"
    _ -> int.to_string(made) <> " tool calls"
  }
}
