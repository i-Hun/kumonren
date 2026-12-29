//// The words of a message that may be a command.

import gleam/list
import gleam/string
import mattermost_command.{type Word}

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

/// A command is its word and a code, or one word alone, and nothing else.
pub fn command(
  text: String,
  link link: fn(String) -> c,
  approve approve: fn(String) -> c,
  deny deny: fn(String) -> c,
  stop stop: c,
  start start: c,
  message message: c,
  word as_word: fn(Word) -> c,
) -> c {
  case of(text) {
    [word, code] ->
      case string.lowercase(word) {
        "link" -> link(code)
        "approve" -> approve(code)
        "deny" -> deny(code)
        _ -> message
      }
    [word] ->
      case string.lowercase(word) {
        "stop" -> stop
        "retry" -> as_word(mattermost_command.Retry)
        "undo" -> as_word(mattermost_command.Undo)
        "compact" -> as_word(mattermost_command.Compact)
        "help" -> as_word(mattermost_command.Help)
        "/start" -> start
        _ -> message
      }
    _ -> message
  }
}

/// The direct channel behind `<channel>:<thread>`, the id of a thread.
pub fn direct(channel_id: String) -> String {
  case string.split_once(channel_id, ":") {
    Ok(#(channel, _)) -> channel
    Error(Nil) -> channel_id
  }
}
