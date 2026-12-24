//// The answer that a turn must end with, from its reports and its last text.
//// The first of the pair is what the turn stores, the second its private draft.

import agent_loop.{type TurnEntry}
import gleam/json
import gleam/result
import gleam/string
import hub/answer

pub fn check(
  reports: List(String),
  entries: List(TurnEntry),
  text: String,
) -> Result(#(String, String), Nil) {
  case reports {
    [] -> {
      let body = json.object([#("text", json.string(text))]) |> json.to_string
      case string.trim(text) {
        "" -> Error(Nil)
        _ -> Ok(#(body, ""))
      }
    }
    [a, b] -> {
      let task = agent_loop.task(report_a: a, report_b: b)
      use checked <- result.try(
        agent_loop.report_answer(task, entries:, text:)
        |> result.replace_error(Nil),
      )
      use normalized <- result.map(
        answer.normalize(agent_loop.answer_json(checked)),
      )
      #(normalized, checked.draft)
    }
    _ -> Error(Nil)
  }
}
