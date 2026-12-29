//// How a text looks in a message of Mattermost.

import gleam/list
import gleam/string

/// The longest message that Mattermost takes, in characters.
pub const message_limit = 16_000

/// The text as Mattermost takes it, with the recipient's truncation label.
pub fn limit(text: String, truncated: String) -> String {
  let points = string.to_utf_codepoints(text)
  case list.drop(points, message_limit) {
    [] -> text
    _ -> {
      let note = "\n… (" <> truncated <> ")"
      let kept = message_limit - list.length(string.to_utf_codepoints(note))
      string.from_utf_codepoints(list.take(points, kept)) <> note
    }
  }
}
