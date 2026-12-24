//// The answer that a turn must end with, from its reports and its last text.
//// The first of the pair is what the turn stores, the second its private draft.

import agent_loop.{type TurnEntry}
import gleam/json
import gleam/result
import gleam/string
import hub/answer

/// Why the turn cannot end with this text.
pub type Unfit {
  BlankText
  ReportRefused(agent_loop.Refusal)
  NotNormalized(answer.AnswerError)
  /// A turn compares two reports or has none.
  OtherReportCount(reports: List(String))
}

/// The same checks that the engine and the hub made when the turn ended.
pub fn check(
  reports: List(String),
  entries: List(TurnEntry),
  text: String,
) -> Result(#(String, String), Unfit) {
  case reports {
    [] -> {
      let body = json.object([#("text", json.string(text))]) |> json.to_string
      case string.trim(text) {
        "" -> Error(BlankText)
        _ -> Ok(#(body, ""))
      }
    }
    [a, b] -> {
      let task = agent_loop.task(report_a: a, report_b: b)
      use checked <- result.try(
        agent_loop.report_answer(task, entries:, text:)
        |> result.map_error(ReportRefused),
      )
      use normalized <- result.map(
        answer.normalize(agent_loop.answer_json(checked))
        |> result.map_error(NotNormalized),
      )
      #(normalized, checked.draft)
    }
    _ -> Error(OtherReportCount(reports:))
  }
}
