//// Rules of the run plan of a card. Pure.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import tasks

pub const most_cycles = 100

/// The characters that gaps and the output of a command are clipped to.
pub const text_limit = 8000

/// The characters of a criterion and of a check command.
const source_limit = 4000

/// The biggest number that a column holds.
const biggest = 9_223_372_036_854_775_807

/// `Error` names the field that is refused.
pub fn check(
  criterion: String,
  command: Option(String),
  max_cycles: Int,
  budget_micro: Option(Int),
  deadline: Option(Int),
) -> Result(Nil, tasks.Refusal) {
  let text = fn(value, field) {
    // As the database counts: code points, and no null character.
    let size = list.length(string.to_utf_codepoints(value))
    refuse_if(
      string.trim(value) == ""
        || size > source_limit
        || string.contains(value, "\u{0000}"),
      field,
    )
  }
  use _ <- result.try(text(criterion, "criterion"))
  use _ <- result.try(case command {
    Some(command) -> text(command, "check_command")
    None -> Ok(Nil)
  })
  use _ <- result.try(refuse_if(
    max_cycles < 1 || max_cycles > most_cycles,
    "max_cycles",
  ))
  let low = fn(value: Option(Int)) {
    case value {
      Some(value) -> !storable(value)
      None -> False
    }
  }
  use _ <- result.try(refuse_if(low(budget_micro), "budget_micro"))
  refuse_if(low(deadline), "deadline")
}

/// A positive number that a column holds.
pub fn storable(value: Int) -> Bool {
  value > 0 && value <= biggest
}

fn refuse_if(refused: Bool, field: String) -> Result(Nil, tasks.Refusal) {
  bool.guard(refused, Error(tasks.Invalid(field)), fn() { Ok(Nil) })
}

/// PostgreSQL counts code points, and its text holds no null character. The end
/// of an output says most.
pub fn clip(text: String) -> String {
  let points =
    text |> string.replace("\u{0000}", "") |> string.to_utf_codepoints
  list.drop(points, list.length(points) - text_limit)
  |> string.from_utf_codepoints
}

/// A column that is 0 holds nothing.
pub fn positive(value: Int) -> Option(Int) {
  case value > 0 {
    True -> Some(value)
    False -> None
  }
}

pub fn present(value: String) -> Option(String) {
  case value {
    "" -> None
    value -> Some(value)
  }
}
