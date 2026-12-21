//// Rules of a command and the shape of its result. Pure.

import gleam/bool
import gleam/int
import gleam/list
import gleam/result
import gleam/string

/// Longest run of one command.
pub const seconds_limit = 600

/// Most output that is kept, in bytes.
pub const output_limit = 200_000

const text_limit = 100_000

/// A command that passed every rule. Only `new` can build one.
pub opaque type Command {
  Command(text: String, seconds: Int)
}

pub type Invalid {
  EmptyCommand
  CommandTooLong
  NullCharacter
  InvalidTimeout
}

pub type Output {
  Output(text: String, exit_code: Int, timed_out: Bool, cut: Bool)
}

pub fn new(
  text text: String,
  seconds seconds: Int,
) -> Result(Command, Invalid) {
  use <- bool.guard(string.trim(text) == "", Error(EmptyCommand))
  use <- bool.guard(string.code_unit_size(text) > text_limit, Error(CommandTooLong))
  use <- bool.guard(string.contains(text, "\u{0000}"), Error(NullCharacter))
  use <- bool.guard(
    seconds < 1 || seconds > seconds_limit,
    Error(InvalidTimeout),
  )
  Ok(Command(text:, seconds:))
}

pub fn text(command: Command) -> String {
  command.text
}

pub fn seconds(command: Command) -> Int {
  command.seconds
}

/// Reads what `run-command.sh` prints: the output and a last line with three
/// numbers. An error means the script itself did not work.
pub fn read(printed: String) -> Result(Output, Nil) {
  case string.split(printed, "\n") |> list.reverse {
    [last, ..lines] -> {
      use numbers <- result.try(
        string.split(last, " ") |> list.try_map(int.parse),
      )
      case numbers {
        [exit_code, timed_out, cut] ->
          Ok(Output(
            text: lines |> list.reverse |> string.join("\n"),
            exit_code:,
            timed_out: timed_out == 1,
            cut: cut == 1,
          ))
        _ -> Error(Nil)
      }
    }
    [] -> Error(Nil)
  }
}
