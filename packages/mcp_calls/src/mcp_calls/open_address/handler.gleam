//// Slice: whether a tool may open an address without asking a person. It may when
//// a person wrote the address in the conversation, or when a tool of the same
//// server showed it there. Any other one was made up by the model, and with it a
//// page could make the model carry what it knows to the owner of a host.

import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/uri.{type Uri, Uri}
import mcp_calls/ports.{type Records, type StoreError}

pub type Command {
  Command(
    session_id: String,
    server: String,
    address: String,
    /// What people wrote in the conversation.
    written: List(String),
  )
}

pub fn handle(records: Records, command: Command) -> Result(Bool, StoreError) {
  let Command(session_id:, server:, address:, written:) = command
  let address = plain(address)
  use <- bool.guard(!is_web(address), Ok(False))
  let forms = forms(address)
  let by_person =
    list.any(written, fn(text) { list.any(forms, mentions(text, _)) })
  use <- bool.guard(by_person, Ok(True))
  use answers <- result.map(records.answers(session_id, server))
  use answer <- list.any(answers)
  // Markdown puts a backslash before the marks inside of an address.
  let text = string.replace(answer.text, "\\", "")
  list.any(forms, mentions(text, _))
  || case answer.address {
    None -> False
    Some(page) -> list.contains(links(answer.text, page), encoded(address))
  }
}

/// An address without what does not tell pages apart: `http` or `https`, `www`,
/// the place inside of the page, a slash at the end.
fn plain(address: String) -> String {
  same_start(address) |> before("#") |> without_slash
}

fn without_slash(address: String) -> String {
  case string.ends_with(address, "/") {
    True -> without_slash(string.drop_end(address, 1))
    False -> address
  }
}

fn same_start(text: String) -> String {
  string.replace(text, "http://", "https://")
  |> string.replace("https://www.", "https://")
}

fn is_web(address: String) -> Bool {
  case uri.parse(encoded(address)) {
    Ok(Uri(scheme: Some("https"), userinfo: None, host: Some(host), ..)) ->
      host != ""
    _ -> False
  }
}

/// Without the characters that people write in addresses and `uri` does not take.
fn encoded(address: String) -> String {
  string.to_graphemes(address)
  |> list.map(fn(letter) {
    case string.byte_size(letter) > 1 || string.contains("|{}^`", letter) {
      True -> uri.percent_encode(letter)
      False -> letter
    }
  })
  |> string.concat
}

/// A model writes a letter that is not Latin either way. A mix of both ways, or
/// `%61` for `a`, is refused: the choice of letters could be a message.
fn forms(address: String) -> List(String) {
  case uri.percent_decode(address) {
    Ok(plain) if plain != address ->
      case encoded(plain) == address {
        True -> [address, plain]
        False -> [address]
      }
    _ -> [address, encoded(address)]
  }
}

/// Whether the address stands in a text as it is, or as the beginning of a longer
/// one that goes on with another part: the site of a page counts, a part of the
/// name of its host does not.
fn mentions(text: String, address: String) -> Bool {
  case string.split(same_start(text), address) {
    [_, ..after] -> list.any(after, ends)
    [] -> False
  }
}

fn ends(after: String) -> Bool {
  case string.pop_grapheme(after) {
    Error(Nil) -> True
    Ok(#(next, rest)) ->
      case next {
        // The end of a sentence, or a longer name: `example.com.evil.org`.
        "." | ":" -> ends(rest)
        _ -> !string.contains(inside, string.lowercase(next))
      }
  }
}

/// What may follow in the same part of an address.
const inside = "abcdefghijklmnopqrstuvwxyz0123456789%_-~+=@$*"

/// Where the links of a page lead that do not name their host. The page may have
/// moved to the same address with a slash, and then they lead one level deeper.
fn links(markdown: String, page: String) -> List(String) {
  let page = before(page, "#") |> encoded
  let bases = [page, page <> "/"] |> list.filter_map(uri.parse)
  let targets =
    string.replace(markdown, "\\)", bracket)
    |> string.split("](")
    |> list.drop(1)
    |> list.filter_map(target)
  use base <- list.flat_map(bases)
  use target <- list.filter_map(targets)
  uri.merge(base, target)
  |> result.map(fn(address) { uri.to_string(address) |> plain })
}

/// Stands for a closing bracket that belongs to an address.
const bracket = "\u{0001}"

/// The address of a link, without its title.
fn target(after: String) -> Result(Uri, Nil) {
  before(after, ")")
  |> before(" ")
  |> string.replace(bracket, ")")
  |> string.replace("\\", "")
  |> string.replace("<", "")
  |> string.replace(">", "")
  |> encoded
  |> uri.parse
}

fn before(text: String, mark: String) -> String {
  case string.split_once(text, mark) {
    Ok(#(start, _)) -> start
    Error(Nil) -> text
  }
}
