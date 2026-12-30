//// Reads the stored settings and opens the sealed ones.

import gleam/dict.{type Dict}
import gleam/list
import gleam/result
import installation/domain.{type Row}
import installation/load/postgres
import installation/ports.{type Seals, type StoreError}
import pog.{type Connection} as _

pub type Stored {
  Stored(values: Dict(String, String), revision: Int, applied: Int)
}

pub type Failure {
  /// Another secret, or a row that was changed by hand.
  NotOpened
  NotRead(StoreError)
}

pub fn handle(database: Connection, seals: Seals) -> Result(Stored, Failure) {
  // The revision first: a save in between then counts as not applied.
  use #(revision, applied) <- result.try(
    postgres.revision(database) |> result.map_error(NotRead),
  )
  use rows <- result.try(postgres.rows(database) |> result.map_error(NotRead))
  use values <- result.map(opened_values(seals, rows))
  Stored(values:, revision:, applied:)
}

pub fn opened_values(
  seals: Seals,
  rows: List(Row),
) -> Result(Dict(String, String), Failure) {
  rows
  |> list.filter(fn(row) { domain.allowed(row.name) })
  |> list.try_map(open(seals, _))
  |> result.map(dict.from_list)
}

fn open(seals: Seals, row: Row) -> Result(#(String, String), Failure) {
  case row.sealed {
    False -> Ok(#(row.name, row.value))
    True ->
      seals.open(row.name, row.value)
      |> result.map(fn(value) { #(row.name, value) })
      |> result.replace_error(NotOpened)
  }
}
