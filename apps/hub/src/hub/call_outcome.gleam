//// What became of a tool call, by the report paired with its result.

import agent_loop
import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import history
import hub/replay/input

pub type Outcome {
  Returned
  Failed
  Aborted
  Unknown
  Waiting
  NotRun
}

pub fn label(outcome: Outcome) -> String {
  case outcome {
    Returned -> "returned"
    Failed -> "failed"
    Unknown -> "unknown"
    Aborted -> "aborted"
    Waiting -> "held"
    NotRun -> "not run"
  }
}

/// The outcome of a started call that has a result.
pub fn reported(
  reports: Dict(String, Outcome),
  call: history.ToolCall,
  content: String,
) -> Outcome {
  case dict.get(reports, call.id) {
    Ok(Returned) -> Returned
    Ok(Failed) ->
      case
        agent_loop.sandbox_outcome_unknown(content)
        || string.starts_with(content, "outcome unknown: ")
        || { call.name == "call_tools" && unknown_in_list(content) }
      {
        True -> Unknown
        False -> Failed
      }
    Ok(Aborted) -> Aborted
    Ok(Unknown) | Ok(Waiting) | Ok(NotRun) | Error(Nil) -> Unknown
  }
}

// An errored list may include an unknown line even if saving the file failed.
fn unknown_in_list(content: String) -> Bool {
  case string.split_once(content, " with an unknown outcome.") {
    Ok(#(before, _)) -> !string.ends_with(before, ", 0")
    Error(_) -> False
  }
}

/// Decode once per batch, even when many reads completed together. A duplicate
/// report cannot establish an outcome, even if the reports agree.
pub fn reports(replay: Option(String)) -> Dict(String, Outcome) {
  case replay {
    None -> dict.new()
    Some(text) ->
      case input.read(text) {
        Ok(input.Reports(rows)) ->
          list.fold(rows, dict.new(), fn(index, row) {
            let outcome = case row.outcome {
              "returned" -> Returned
              "errored" -> Failed
              "aborted" -> Aborted
              _ -> Unknown
            }
            dict.upsert(index, row.call_id, fn(previous) {
              case previous {
                None -> outcome
                Some(_) -> Unknown
              }
            })
          })
        Ok(input.Opening(..))
        | Ok(input.Completion(..))
        | Ok(input.Record)
        | Error(_) -> dict.new()
      }
  }
}
