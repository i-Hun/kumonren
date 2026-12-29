//// The language a person chose for the interface and notifications.

import gleam/option.{type Option, None}
import gleam/result
import people/database
import people/language/sql
import people/ports
import pog
import storage

pub fn read(
  database: pog.Connection,
  person_id: String,
) -> Result(Option(String), ports.StoreError) {
  use found <- result.map(
    sql.read_language(database, person_id) |> database.query,
  )
  case found.rows {
    [row, ..] -> row.language
    [] -> None
  }
}

pub fn save(
  database: pog.Connection,
  person_id: String,
  language: String,
) -> Result(Bool, ports.StoreError) {
  storage.write(database, sql.set_language(_, person_id, language))
  |> database.found
}
