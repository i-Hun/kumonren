//// Deterministic checks of the team's current authored statements.

import gleam/list
import gleam/option.{Some}
import gleam/order
import gleam/result
import gleam/set
import gleam/string
import gleam/time/duration
import gleam/time/timestamp
import gleam/uri
import pog
import storage
import wiki
import wiki/store/sql

pub type Finding {
  Finding(id: String, title: String, issues: List(String))
}

/// The caller has checked access to this team. Read only current statements,
/// never the unbounded version history.
pub fn inspect(
  database: pog.Connection,
  scope: String,
) -> Result(List(Finding), wiki.Refusal) {
  use found <- result.map(
    sql.checks(database, scope)
    |> result.map_error(storage.failure)
    |> result.map_error(wiki.Failed),
  )
  let now = timestamp.system_time()
  let ids =
    list.fold(found.rows, set.new(), fn(ids, row) { set.insert(ids, row.id) })
  list.filter_map(found.rows, fn(row) {
    case issues(now, row.confirmed_at, row.texts, row.citations, ids) {
      [] -> Error(Nil)
      problems -> Ok(Finding(row.id, row.title, problems))
    }
  })
}

@internal
pub fn issues(
  now: timestamp.Timestamp,
  confirmed: timestamp.Timestamp,
  texts: List(String),
  citations: List(String),
  ids: set.Set(String),
) -> List(String) {
  let missing =
    citations == []
    || list.any(citations, fn(source) {
      case source {
        "" | "person:" <> _ -> True
        _ -> False
      }
    })
  let problems = case missing {
    True -> ["missing_citation"]
    False -> []
  }
  let cutoff = timestamp.subtract(now, duration.hours(90 * 24))
  let problems = case timestamp.compare(confirmed, cutoff) {
    order.Gt -> problems
    _ -> ["stale", ..problems]
  }
  let broken =
    list.any(texts, broken_link(_, ids))
    || list.any(citations, broken_link(_, ids))
  case broken {
    True -> ["broken_link", ..problems]
    False -> problems
  }
}

fn broken_link(text: String, ids: set.Set(String)) -> Bool {
  case string.contains(text, ":") || string.contains(text, "/wiki/") {
    False -> False
    True -> {
      let separators = [
        "\n",
        "\r",
        "\t",
        "(",
        ")",
        "<",
        ">",
        "\"",
        "'",
        "`",
        ",",
        ";",
      ]
      list.fold(separators, text, fn(words, separator) {
        string.replace(words, separator, " ")
      })
      |> string.split(" ")
      |> list.any(fn(word) { broken_word(word, ids) })
    }
  }
}

fn broken_word(word: String, ids: set.Set(String)) -> Bool {
  case word {
    "[" <> rest -> broken_word(rest, ids)
    "wiki:" <> target | "/wiki/" <> target -> {
      let id = target |> before("#") |> before("?") |> before("]")
      let id = case string.ends_with(id, ".") || string.ends_with(id, "!") {
        True -> string.drop_end(id, 1)
        False -> id
      }
      !set.contains(ids, id)
    }
    "h" <> _ | "H" <> _ ->
      case string.lowercase(word) {
        "http:" <> _ | "https:" <> _ -> malformed(word)
        _ -> False
      }
    _ -> False
  }
}

// Syntax only. Even for a valid URL we never contact the host.
fn malformed(word: String) -> Bool {
  case uri.parse(word) {
    Ok(uri.Uri(port: Some(port), ..)) if port > 65_535 -> True
    Ok(uri.Uri(host: Some(host), ..)) ->
      host == ""
      || string.starts_with(host, ".")
      || string.contains(host, "..")
      || string.contains(host, "\\")
    _ -> True
  }
}

fn before(text: String, separator: String) -> String {
  case string.split_once(text, separator) {
    Ok(#(prefix, _)) -> prefix
    Error(_) -> text
  }
}
