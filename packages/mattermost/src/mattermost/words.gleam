//// The words of a message that may be a command.

import gleam/list
import gleam/string

/// The first word may have the `/` that Telegram writes before a command.
/// `/start` keeps it: `start` alone is only a word.
pub fn of(text: String) -> List(String) {
  let words =
    text
    |> string.replace("\n", " ")
    |> string.replace("\t", " ")
    |> string.split(" ")
    |> list.filter(fn(word) { word != "" })
  case words {
    [] -> []
    [first, ..rest] ->
      case string.lowercase(first) {
        "/start" -> ["/start", ..rest]
        "/" <> command -> [command, ..rest]
        _ -> words
      }
  }
}
