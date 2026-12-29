//// The `plan` of a card in a body of the board API.

import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/option.{type Option, None, Some}
import task_goals.{type Goal}

/// None when the body names no plan, `Some(None)` for a classic card.
pub fn field(next: fn(Option(Option(Goal))) -> Decoder(a)) -> Decoder(a) {
  decode.optional_field("plan", None, decode.optional(plan()), next)
}

/// A classic card has none of the fields of a goal.
fn plan() -> Decoder(Option(Goal)) {
  use mode <- decode.field("mode", decode.string)
  case mode {
    "goal" -> decode.map(goal(), Some)
    "classic" -> {
      use criterion <- text("criterion")
      use command <- text("check_command")
      use max_cycles <- number("max_cycles")
      use budget_micro <- number("budget_micro")
      use deadline <- number("deadline")
      case criterion, command, max_cycles, budget_micro, deadline {
        None, None, None, None, None -> decode.success(None)
        _, _, _, _, _ -> decode.failure(None, "a classic plan")
      }
    }
    _ -> decode.failure(None, "a plan")
  }
}

/// The fields of a goal without the mode.
pub fn goal() -> Decoder(Goal) {
  use criterion <- decode.field("criterion", decode.string)
  use command <- text("check_command")
  use max_cycles <- number("max_cycles")
  use budget_micro <- number("budget_micro")
  use deadline <- number("deadline")
  decode.success(task_goals.Goal(
    criterion:,
    check: case command {
      Some(command) -> task_goals.Command(command)
      None -> task_goals.Judge
    },
    max_cycles: option.unwrap(max_cycles, task_goals.default_cycles),
    budget_micro:,
    deadline:,
  ))
}

fn text(name: String, next: fn(Option(String)) -> Decoder(a)) -> Decoder(a) {
  decode.optional_field(name, None, decode.optional(decode.string), next)
}

fn number(name: String, next: fn(Option(Int)) -> Decoder(a)) -> Decoder(a) {
  decode.optional_field(name, None, decode.optional(decode.int), next)
}

/// The goal as a part of the digest of a request.
pub fn digested(goal: Goal) -> json.Json {
  let command = case goal.check {
    task_goals.Command(text) -> json.string(text)
    task_goals.Judge -> json.null()
  }
  json.preprocessed_array([
    json.string(goal.criterion),
    command,
    json.int(goal.max_cycles),
    json.nullable(goal.budget_micro, json.int),
    json.nullable(goal.deadline, json.int),
  ])
}
