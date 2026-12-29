//// Reads the action log for its tests.

import audit
import gleam/http/response
import gleam/list
import gleam/option.{type Option}
import gleam/string
import pog
import wisp

/// Every entry after this id.
pub fn after(database: pog.Connection, id: Int) -> List(audit.RecordedAction) {
  let assert Ok(page) = audit.actions(database, after: id, limit: 500)
  case list.last(page) {
    Ok(last) -> list.append(page, after(database, last.id))
    Error(Nil) -> []
  }
}

/// The id of the newest entry: what a test writes comes after it.
pub fn mark(database: pog.Connection) -> Int {
  case list.last(after(database, 0)) {
    Ok(last) -> last.id
    Error(Nil) -> 0
  }
}

pub type Who =
  #(String, audit.Actor, Option(String), audit.Outcome)

pub fn who(entries: List(audit.RecordedAction)) -> List(Who) {
  list.map(entries, fn(entry) {
    let audit.Action(actor:, on_behalf_of:, name:, outcome:, ..) = entry.action
    #(name, actor, on_behalf_of, outcome)
  })
}

pub fn targeting(
  entries: List(audit.RecordedAction),
  target: String,
) -> List(audit.RecordedAction) {
  list.filter(entries, fn(entry) { entry.action.target == target })
}

pub fn named(
  entries: List(audit.RecordedAction),
  name: String,
) -> List(audit.RecordedAction) {
  list.filter(entries, fn(entry) { entry.action.name == name })
}

pub fn cookie(page: wisp.Response) -> String {
  let assert Ok(header) = response.get_header(page, "set-cookie")
  let assert Ok(#(value, _)) = string.split_once(header, ";")
  value
}
