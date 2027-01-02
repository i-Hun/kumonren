//// What the agent wrote, as a chat shows it. Where the bot switches previews
//// off, it reads as text and its links work. Mattermost and Teams would fetch
//// an image or a link by themselves, so there it stays in a code block.

import gleam/list
import gleam/string
import mattermost/surface.{
  type Surface, Discord, Mattermost, Slack, Teams, Telegram, WhatsApp,
}

const fence = "```"

pub fn answer(surface: Surface, text: String) -> String {
  case surface {
    Mattermost | Teams -> surface.code_block(surface, text)
    Slack | Telegram | WhatsApp -> lines(surface, text)
    // Discord shows `[name](address)` as a link with another name, and does not
    // end a block where this does: none may be left anywhere.
    Discord ->
      lines(surface, text)
      |> string.replace("](", "]\u{200B}(")
  }
}

fn lines(surface: Surface, text: String) -> String {
  string.split(text, "\n")
  |> list.map_fold(False, fn(in_code, line) {
    let found = string.trim_start(line)
    // A block opens and closes with a line of its own, without a language.
    let turns =
      string.starts_with(found, fence)
      && !string.contains(string.drop_start(found, 3), fence)
    case turns, in_code {
      True, _ -> #(!in_code, fence)
      False, True -> #(True, line)
      False, False -> #(False, prose(surface, line))
    }
  })
  |> fn(mapped) { string.join(mapped.1, "\n") }
}

fn prose(surface: Surface, line: String) -> String {
  let line = heading(surface, links(line))
  // Every other piece stands between backticks and stays as it is.
  string.split(line, "`")
  |> list.index_map(fn(piece, index) {
    case index % 2 == 0 {
      True -> outside_code(surface, piece, index == 0)
      False -> piece
    }
  })
  |> string.join("`")
}

fn outside_code(surface: Surface, piece: String, first: Bool) -> String {
  case surface {
    Slack | WhatsApp -> string.replace(piece, "**", "*")
    // A name after an `@` would call that person.
    Telegram -> unnamed(piece, first)
    Mattermost | Discord | Teams -> piece
  }
}

/// `[name](address)` as the name and the whole address, an image likewise.
fn links(line: String) -> String {
  case string.split_once(line, "](") {
    Error(Nil) -> line
    Ok(#(before, after)) ->
      case
        list.reverse(string.split(before, "[")),
        string.split_once(after, ")")
      {
        [name, first, ..rest], Ok(#(address, tail)) ->
          case web(address) {
            True -> {
              let head =
                list.reverse([first, ..rest])
                |> string.join("[")
                |> without_mark
              head <> named(name, address) <> links(tail)
            }
            False -> before <> "](" <> links(after)
          }
        _, _ -> before <> "](" <> links(after)
      }
  }
}

fn web(address: String) -> Bool {
  let address = case string.starts_with(address, "<") {
    True -> string.drop_start(address, 1)
    False -> address
  }
  string.starts_with(address, "https://")
  || string.starts_with(address, "http://")
}

/// The `!` of an image goes: nothing is shown in place of the name.
fn without_mark(head: String) -> String {
  case string.ends_with(head, "!") {
    True -> string.drop_end(head, 1)
    False -> head
  }
}

fn named(name: String, address: String) -> String {
  case name == "" || name == address {
    True -> address
    False -> name <> " (" <> address <> ")"
  }
}

/// Discord shows headings itself.
fn heading(surface: Surface, line: String) -> String {
  case surface {
    Discord -> line
    Mattermost | Slack | Telegram | Teams | WhatsApp ->
      case line {
        "# " <> title | "## " <> title | "### " <> title ->
          "**" <> string.replace(title, "**", "") <> "**"
        _ -> line
      }
  }
}

fn unnamed(piece: String, first: Bool) -> String {
  let piece = string.replace(piece, " @", " @\u{2060}")
  case first, piece {
    True, "@" <> rest -> "@\u{2060}" <> rest
    _, _ -> piece
  }
}
