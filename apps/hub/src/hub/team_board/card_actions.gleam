//// What a run of a card did that a new run would do again.

import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import history
import hub/context.{type Context}
import hub/team_board/shared.{type Problem}
import tasks

/// Tools that only read. Any other call may have changed something, also one
/// that failed or has no result.
const reading = [
  "read", "search", "view_image", "wiki_read", "wiki_search", "recall",
  "find_tools", "describe_tool", "read_prerequisite", "session_search",
  "card_blocked",
]

/// A call and what the journal says of it. An answer may be a refusal or an
/// error; a held call waited for a person and may have run in part.
pub type Made {
  Made(call: history.ToolCall, outcome: String)
}

/// The calls of this conversation that may have changed something, the oldest
/// first. None when a history cannot be read.
pub fn done(
  context: Context,
  session_id: String,
) -> Result(Option(List(Made)), Problem) {
  use entries <- result.try(shared.entries(context, session_id))
  let turns =
    list.filter_map(entries, fn(entry) {
      case entry.turn {
        Some(turn) -> Ok(turn.turn_id)
        None -> Error(Nil)
      }
    })
    |> list.unique
  list.try_fold(turns, Some([]), fn(found, turn_id) {
    case history.read_history(context.history, turn_id:) {
      Ok(events) -> Ok(option.map(found, list.append(_, changing(events))))
      Error(history.TryAgain) -> Error(shared.Refused(tasks.TryAgain))
      Error(history.InvalidTurnId)
      | Error(history.InvalidRequestKey)
      | Error(history.InvalidToolCall)
      | Error(history.EmptySummary)
      | Error(history.InvalidNumber)
      | Error(history.EventTooLarge(..))
      | Error(history.EmptyText)
      | Error(history.NullCharacter)
      | Error(history.RequestKeyReused)
      | Error(history.CallsOpen)
      | Error(history.UnknownCall)
      | Error(history.CallStartedBefore)
      | Error(history.CallNotStarted)
      | Error(history.UnsafeCut)
      | Error(history.UnknownResult)
      | Error(history.Failed(..)) -> Ok(None)
    }
  })
}

/// A call that was held after it started counts too: a program or a list of
/// calls may have made some of them.
fn changing(events: List(history.Recorded)) -> List(Made) {
  let #(named, outcomes, started) =
    list.fold(events, #(dict.new(), dict.new(), []), fn(seen, record) {
      let #(named, outcomes, started) = seen
      case record.event {
        history.Said(history.ModelReply(tool_calls:, ..)) -> #(
          list.fold(tool_calls, named, fn(named, call) {
            dict.insert(named, call.id, call)
          }),
          outcomes,
          started,
        )
        history.CallStarted(call_id:) -> #(
          named,
          dict.insert(outcomes, call_id, "no result"),
          [call_id, ..started],
        )
        history.CallHeld(call_id:) -> #(
          named,
          dict.insert(outcomes, call_id, "held"),
          started,
        )
        history.Said(history.ToolResult(call_id:, ..)) ->
          case dict.has_key(outcomes, call_id) {
            True -> #(
              named,
              dict.insert(outcomes, call_id, "answered"),
              started,
            )
            False -> seen
          }
        history.Said(history.System(..))
        | history.Said(history.User(..))
        | history.Compacted(..) -> seen
      }
    })
  list.reverse(started)
  |> list.unique
  |> list.filter_map(fn(id) {
    use call <- result.try(dict.get(named, id))
    use outcome <- result.try(dict.get(outcomes, id))
    case list.contains(reading, call.name) {
      True -> Error(Nil)
      False -> Ok(Made(call, outcome))
    }
  })
}
