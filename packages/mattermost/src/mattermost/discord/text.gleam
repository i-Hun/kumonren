//// A text of the bot as messages of Discord.

import gleam/list
import gleam/string
import mattermost/parts

/// Discord takes 2000 characters in one message. Counted here in units of
/// UTF-16, which are never fewer.
const part_limit = 1900

/// The text in messages that Discord takes. A message without a letter is left
/// out: Discord refuses it.
pub fn messages(text: String) -> List(String) {
  unlinked(text)
  |> parts.split(limit: part_limit, size: units)
  |> list.filter(fn(found) { string.trim(found) != "" })
}

/// Discord shows `[name](address)` as a link with another name. Outside of code
/// blocks an invisible letter between the two brackets keeps them apart.
fn unlinked(text: String) -> String {
  string.split(text, "\n")
  |> list.map_fold(False, fn(in_code, line) {
    case line == "```", in_code {
      True, _ -> #(!in_code, line)
      False, True -> #(True, line)
      False, False -> #(False, string.replace(line, "](", "]\u{200B}("))
    }
  })
  |> fn(mapped) { string.join(mapped.1, "\n") }
}

fn units(text: String) -> Int {
  string.to_utf_codepoints(text)
  |> list.fold(0, fn(sum, point) {
    case string.utf_codepoint_to_int(point) >= 0x10000 {
      True -> sum + 2
      False -> sum + 1
    }
  })
}
