//// Reads the stored settings and opens the sealed ones.

import gleam/dict.{type Dict}
import gleam/list
import gleam/result
import installation/domain.{type Row}
import installation/load/postgres
import installation/ports.{type Seals, type StoreError}
import pog.{type Connection} as _

/// `closed` names the settings that do not open: another secret sealed them, or
/// a row was changed by hand. They have no value, as if they were not stored.
pub type Stored {
  Stored(
    values: Dict(String, String),
    closed: List(String),
    revision: Int,
    applied: Int,
  )
}

pub fn handle(
  database: Connection,
  seals: Seals,
) -> Result(Stored, StoreError) {
  // The revision first: a save in between then counts as not applied.
  use #(revision, applied) <- result.try(postgres.revision(database))
  use rows <- result.map(postgres.rows(database))
  let #(values, closed) = opened_values(seals, rows)
  Stored(values:, closed:, revision:, applied:)
}

/// The name of a setting that does not open.
type Closed {
  Closed(name: String)
}

/// The values that open, and the names of the others.
pub fn opened_values(
  seals: Seals,
  rows: List(Row),
) -> #(Dict(String, String), List(String)) {
  let #(values, closed) =
    rows
    |> list.filter(fn(row) { domain.allowed(row.name) })
    |> list.map(open(seals, _))
    |> result.partition
  #(
    dict.from_list(values),
    list.reverse(closed) |> list.map(fn(one) { one.name }),
  )
}

fn open(seals: Seals, row: Row) -> Result(#(String, String), Closed) {
  case row.sealed {
    False -> Ok(#(row.name, row.value))
    True ->
      seals.open(row.name, row.value)
      |> result.map(fn(value) { #(row.name, value) })
      |> result.replace_error(Closed(row.name))
  }
}
