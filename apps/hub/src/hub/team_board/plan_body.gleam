//// The `plan` of a card in a body of the board API.

import gleam/dynamic/decode.{type Decoder}
import gleam/option.{type Option, None, Some}
import task_goals.{type Goal}

/// None when the body names no plan, `Some(None)` for a classic card.
pub fn field(next: fn(Option(Option(Goal))) -> Decoder(a)) -> Decoder(a) {
  decode.optional_field("plan", None, decode.optional(plan()), next)
}

/// A classic card has none of the fields of a goal.
fn plan() -> Decoder(Option(Goal)) {
  let text = fn(name, next) {
    decode.optional_field(name, None, decode.optional(decode.string), next)
  }
  let number = fn(name, next) {
    decode.optional_field(name, None, decode.optional(decode.int), next)
  }
  use mode <- decode.field("mode", decode.string)
  use criterion <- text("criterion")
  use command <- text("check_command")
  use max_cycles <- number("max_cycles")
  use budget_micro <- number("budget_micro")
  use deadline <- number("deadline")
  let none = Some(task_goals.Goal("", task_goals.Judge, 0, None, None))
  case mode, criterion {
    "classic", None ->
      case command, max_cycles, budget_micro, deadline {
        None, None, None, None -> decode.success(None)
        _, _, _, _ -> decode.failure(none, "a classic plan")
      }
    "goal", Some(criterion) ->
      decode.success(
        Some(task_goals.Goal(
          criterion:,
          check: case command {
            Some(command) -> task_goals.Command(command)
            None -> task_goals.Judge
          },
          max_cycles: option.unwrap(max_cycles, task_goals.default_cycles),
          budget_micro:,
          deadline:,
        )),
      )
    _, _ -> decode.failure(none, "a plan")
  }
}
