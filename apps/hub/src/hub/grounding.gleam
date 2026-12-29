//// Whether a quote of a summary comes from the turns that it summarizes.

import gleam/list
import gleam/string
import history

/// A fact may quote a person or the model; an instruction only a person.
pub fn quoted(
  source: List(history.Message),
  quote: String,
  instruction: Bool,
) -> Bool {
  string.trim(quote) != ""
  && list.any(source, fn(row) {
    case row {
      // Project files the engine added are not orders of the person.
      history.User(text) ->
        string.contains(text, quote)
        && !{
          instruction
          && string.starts_with(text, history.project_context_opening)
        }
      history.ModelReply(text, ..) ->
        !instruction && string.contains(text, quote)
      history.System(_) | history.ToolResult(..) -> False
    }
  })
}
