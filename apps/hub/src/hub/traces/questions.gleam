//// What the person asked in a turn, for its trace. Pure.

import gleam/list
import gleam/string
import history

/// The words of the user in the turn. The note of the engine follows the
/// question, so the first message is always the question itself.
pub fn of_turn(recorded: List(history.Recorded)) -> List(String) {
  let said =
    list.filter_map(recorded, fn(item) {
      case item.event {
        history.Said(history.User(text)) -> Ok(text)
        history.Said(history.System(_))
        | history.Said(history.ModelReply(..))
        | history.Said(history.ToolResult(..))
        | history.Compacted(_)
        | history.CallStarted(_)
        | history.CallHeld(_) -> Error(Nil)
      }
    })
  case said {
    [] -> []
    [question, ..rest] -> [
      question,
      ..list.filter(rest, fn(text) {
        !string.starts_with(text, history.project_context_opening)
      })
    ]
  }
}
