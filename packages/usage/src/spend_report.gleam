//// Public entry for the report of spend that people read. `usage` is the entry
//// for money that moves.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage
import usage/read_report/postgres

/// What one row of a report stands for.
pub type Key {
  /// The day in UTC, as `2026-12-25`.
  ByDay
  ByModel
  ByTurn
  /// `person/<person id>`, empty for a request that no person pays.
  ByPerson
  /// `team/<name>`, empty for a request of no team. A request counts for each
  /// team of its person, so the sum may be more than was spent.
  ByTeam
}

/// `held_micro` is the maximums of the requests whose price is not known. It is
/// never added to the settled money.
pub type Row {
  Row(key: String, requests: Int, settled_micro: Int, held_micro: Int)
}

/// The sent requests of a period, by key. `of` keeps only what counts for one
/// account; `None` is everything.
pub fn read(
  db: pog.Connection,
  period period: String,
  of account: Option(String),
  by key: Key,
) -> Result(List(Row), storage.Failure) {
  let #(column, share) = case key {
    ByDay -> #("day", "")
    ByModel -> #("model", "")
    ByTurn -> #("turn", "")
    ByPerson -> #("share", "person/%")
    ByTeam -> #("share", "team/%")
  }
  let account = case account {
    Some(account) -> account
    None -> ""
  }
  use rows <- result.map(postgres.report(db, period, account, column, share))
  use #(key, requests, settled_micro, held_micro) <- list.map(rows)
  Row(key:, requests:, settled_micro:, held_micro:)
}
