//// Texts in the form that Mattermost shows. Pure.

import gleam/list
import gleam/string

/// The longest message that Mattermost takes, in characters.
pub const message_limit = 16_000

/// The text as Mattermost takes it.
pub fn limit(text: String) -> String {
  let points = string.to_utf_codepoints(text)
  case list.drop(points, message_limit) {
    [] -> text
    _ -> {
      let note = "\n… (truncated)"
      let kept = message_limit - string.length(note)
      string.from_utf_codepoints(list.take(points, kept)) <> note
    }
  }
}

/// A block that shows the text as it is: no links, images or mentions of it
/// work. Its fence is longer than any run of backticks inside.
pub fn code_block(text: String) -> String {
  let fence = string.repeat("`", longer_than(text, "```"))
  fence <> "\n" <> text <> "\n" <> fence
}

fn longer_than(text: String, run: String) -> Int {
  case string.contains(text, run) {
    True -> longer_than(text, run <> "`")
    False -> string.length(run)
  }
}
