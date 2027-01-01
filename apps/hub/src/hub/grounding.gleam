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
      // What the engine wrote is not an order of the person.
      history.User(text) ->
        string.contains(text, quote)
        && !{ instruction && history.engine_wrote(text) }
      history.ModelReply(text, ..) ->
        !instruction && string.contains(text, quote)
      history.System(_) | history.ToolResult(..) -> False
    }
  })
}
