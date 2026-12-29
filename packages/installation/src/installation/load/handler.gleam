//// Reads the stored settings and opens the sealed ones.

import gleam/dict.{type Dict}
import gleam/list
import gleam/result
import installation/domain.{type Row}
import installation/ports.{type Reader, type Seals, type StoreError}

pub type Stored {
  Stored(values: Dict(String, String), revision: Int, applied: Int)
}

pub type Failure {
  /// Another secret, or a row that was changed by hand.
  NotOpened
  NotRead(StoreError)
}

pub fn handle(reader: Reader, seals: Seals) -> Result(Stored, Failure) {
  // The revision first: a save in between then counts as not applied.
  use #(revision, applied) <- result.try(
    reader.revision() |> result.map_error(NotRead),
  )
  use rows <- result.try(reader.rows() |> result.map_error(NotRead))
  use values <- result.map(
    rows
    |> list.filter(fn(row) { domain.allowed(row.name) })
    |> list.try_map(open(seals, _)),
  )
  Stored(values: dict.from_list(values), revision:, applied:)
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
