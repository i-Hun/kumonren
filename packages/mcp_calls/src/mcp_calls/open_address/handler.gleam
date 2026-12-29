//// Slice: whether a tool may open an address without asking a person. It may when
//// a person wrote the address in the conversation, or when a tool of the same
//// server showed it there. Any other one was made up by the model, and with it a
//// page could make the model carry what it knows to the owner of a host.

import gleam/bit_array
import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/uri.{type Uri, Uri}
import mcp_calls/ports.{type Records, type Shown, type StoreError}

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
  case page(address) {
    Error(NotAPage(_)) -> Ok(False)
    Ok(page) -> {
      let by_person = list.any(written, person_names(_, page))
      use <- bool.guard(by_person, Ok(True))
      use answers <- result.map(records.answers(session_id, server))
      list.any(answers, shows(_, page))
    }
  }
}

/// The text is not an address of a page.
type NotAPage {
  NotAPage(text: String)
}

/// How an address may begin. The model chooses freely among these, and nothing
/// after them: with every free choice it could tell a host something.
const beginnings = ["https://", "http://", "https://www.", "http://www."]

/// What is left of an address without its beginning, without the place inside of
/// the page, which no host gets, and without one slash at the end.
fn page(address: String) -> Result(String, NotAPage) {
  use rest <- result.try(case address {
    "https://www." <> rest | "http://www." <> rest -> Ok(rest)
    "https://" <> rest | "http://" <> rest -> Ok(rest)
    _ -> Error(NotAPage(address))
  })
  let page = before(rest, "#")
  let page = case string.ends_with(page, "/") {
    True -> string.drop_end(page, 1)
    False -> page
  }
  case uri.parse("https://" <> encoded(page)) {
    Ok(Uri(userinfo: None, host: Some(host), ..)) if host != "" -> Ok(page)
    _ -> Error(NotAPage(address))
  }
}

/// People leave the beginning out, and start with a capital letter.
fn person_names(text: String, page: String) -> Bool {
  use form <- list.any(forms(page))
  names(text, form) || names_in_capitals(text, form)
}

fn names(text: String, page: String) -> Bool {
  has_address(text, page)
  || stands(text, page, begins)
  || stands(text, "www." <> page, begins)
}

/// The size of letters means nothing in the name of a host, only after it. The
/// model may write the host in small letters and the rest as it is.
fn names_in_capitals(text: String, page: String) -> Bool {
  let #(host, path) = case string.split_once(page, "/") {
    Ok(parts) -> parts
    Error(Nil) -> #(page, "")
  }
  host == string.lowercase(host)
  && string.contains(text, path)
  && names(string.lowercase(text), string.lowercase(page))
}

fn shows(answer: Shown, page: String) -> Bool {
  // Markdown puts a backslash before the marks inside of an address, and JSON
  // writes the end of a line and a tab with one.
  let text =
    ["\\n", "\\r", "\\t"]
    |> list.fold(answer.text, fn(text, mark) { string.replace(text, mark, " ") })
    |> string.replace("\\", "")
  list.any(forms(page), has_address(text, _))
  || case answer.address {
    None -> False
    Some(opened) -> list.contains(links(answer.text, opened), encoded(page))
  }
}

fn has_address(text: String, page: String) -> Bool {
  use beginning <- list.any(beginnings)
  stands(text, beginning <> page, fn(_) { True })
}

/// Without the characters that people write in addresses and `uri` does not take.
fn encoded(address: String) -> String {
  string.to_graphemes(address)
  |> list.map(fn(letter) {
    let latin = bit_array.byte_size(<<letter:utf8>>) == 1
    case latin && !string.contains("|{}^`[]", letter) {
      True -> letter
      False -> uri.percent_encode(letter)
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

/// Whether an address stands in a text as it is, or as the beginning of a longer
/// one that goes on with another part: the site of a page counts, a part of the
/// name of its host does not. `begins` gets the text before it.
fn stands(text: String, address: String, begins: fn(String) -> Bool) -> Bool {
  string.split(text, address)
  |> list.window_by_2
  |> list.any(fn(around) { begins(around.0) && ends(around.1) })
}

fn begins(before: String) -> Bool {
  case string.last(before) {
    Error(Nil) -> True
    Ok(last) -> !string.contains(inside <> "./:", string.lowercase(last))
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

/// What may follow in the same part of an address. The marks of Markdown for thick
/// letters are not here, because they stand around an address too.
const inside = "abcdefghijklmnopqrstuvwxyz0123456789%-+=@$"

/// Where the links of a page lead that do not name their host. The page may have
/// moved to the same address with a slash, and then they lead one level deeper.
fn links(markdown: String, opened: String) -> List(String) {
  let opened = before(opened, "#") |> encoded
  let bases = [opened, opened <> "/"] |> list.filter_map(uri.parse)
  let targets =
    string.replace(markdown, "\\)", bracket)
    |> string.split("](")
    |> list.drop(1)
    |> list.filter_map(target)
  use base <- list.flat_map(bases)
  use target <- list.filter_map(targets)
  uri.merge(base, target)
  |> result.replace_error(NotAPage(uri.to_string(target)))
  |> result.try(fn(address) { uri.to_string(address) |> page })
}

/// Stands for a closing bracket that belongs to an address.
const bracket = "\u{0001}"

/// The address of a link, without its title.
fn target(after: String) -> Result(Uri, NotAPage) {
  before(after, ")")
  |> before(" ")
  |> string.replace(bracket, ")")
  |> string.replace("\\", "")
  |> string.replace("<", "")
  |> string.replace(">", "")
  |> encoded
  |> uri.parse
  |> result.replace_error(NotAPage(after))
}

fn before(text: String, mark: String) -> String {
  case string.split_once(text, mark) {
    Ok(#(start, _)) -> start
    Error(Nil) -> text
  }
}
