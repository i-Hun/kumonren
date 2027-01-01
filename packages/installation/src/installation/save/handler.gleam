//// Stores settings of the installation: only allowed names, secrets sealed.

import gleam/list
import gleam/result
import installation/domain.{type Row, Row}
import installation/ports.{type Seals, type StoreError}
import installation/save/postgres
import pog.{type Connection} as _

pub type Failure {
  NotAllowed(name: String)
  NotSealed
  NotStored(StoreError)
}

pub fn handle(
  database: Connection,
  seals: Seals,
  revision: Int,
  replaced: List(String),
  values: List(#(String, String)),
) -> Result(Int, Failure) {
  use rows <- result.try(prepare(seals, replaced, values))
  postgres.write(database, revision, replaced, rows)
  |> result.map_error(NotStored)
}

/// An empty value means that the setting is off, and is no secret.
pub fn prepare(
  seals: Seals,
  replaced: List(String),
  values: List(#(String, String)),
) -> Result(List(Row), Failure) {
  let names = list.append(replaced, list.map(values, fn(pair) { pair.0 }))
  use Nil <- result.try(
    list.try_each(names, fn(name) {
      case domain.allowed(name) {
        True -> Ok(Nil)
        False -> Error(NotAllowed(name))
      }
    }),
  )
  list.try_map(values, row(seals, _))
}

fn row(seals: Seals, pair: #(String, String)) -> Result(Row, Failure) {
  let #(name, value) = pair
  case domain.secret(name) && value != "" {
    False -> Ok(Row(name, value, False))
    True ->
      seals.seal(name, value)
      |> result.map(Row(name, _, True))
      |> result.replace_error(NotSealed)
  }
}
