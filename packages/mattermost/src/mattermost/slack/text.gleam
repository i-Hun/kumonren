//// Text between Slack and the bot.

import gleam/list
import gleam/result
import gleam/string
import mattermost/parts

/// `&`, `<` and `>` are how Slack writes links and mentions. Escaped, the text
/// has none.
pub fn escape(text: String) -> String {
  text
  |> string.replace("&", "&amp;")
  |> string.replace("<", "&lt;")
  |> string.replace(">", "&gt;")
}

/// What the person wrote, from the text that Slack delivers.
pub fn plain(text: String) -> String {
  let marked_off = case string.split(text, "<") {
    [] -> ""
    [first, ..rest] ->
      list.fold(rest, first, fn(done, part) {
        case string.split_once(part, ">") {
          Ok(#(inner, after)) -> done <> marked(inner) <> after
          Error(Nil) -> done <> "<" <> part
        }
      })
  }
  marked_off
  |> string.replace("&lt;", "<")
  |> string.replace("&gt;", ">")
  |> string.replace("&amp;", "&")
}

/// What stands between `<` and `>`: a mention or a link, `address|shown`.
fn marked(inner: String) -> String {
  let #(address, shown) =
    string.split_once(inner, "|") |> result.unwrap(#(inner, ""))
  case address, shown {
    "#" <> _, "" | "@" <> _, "" -> address
    "#" <> _, _ -> "#" <> shown
    "@" <> _, _ -> "@" <> shown
    "!" <> word, "" -> "@" <> word
    "!" <> _, _ -> shown
    "mailto:" <> mail, "" -> mail
    _, "" -> address
    _, _ ->
      case
        address == shown
        || address == "mailto:" <> shown
        || address == "http://" <> shown
      {
        True -> shown
        False -> shown <> " (" <> address <> ")"
      }
  }
}

/// A part of a long text that Slack takes as one message. A longer one it cuts
/// itself, which would leave the end of a code block outside of it.
const part_limit = 3500

/// The text in messages of at most `part_limit` characters before escaping.
pub fn parts(text: String) -> List(String) {
  parts.split(text, limit: part_limit, size: string.length)
}
