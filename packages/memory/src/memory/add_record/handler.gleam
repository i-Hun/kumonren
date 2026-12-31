//// Slice: a person adds a record of their own, or their agent does it for them.

import gleam/option.{type Option, None, Some}
import gleam/result
import memory/add_record/postgres
import memory/domain
import memory/ports
import pog.{type Connection} as _

/// The same id with the same text is no error, with another text it is
/// `IdReused`.
pub fn handle(
  database: Connection,
  person person: String,
  record_id record_id: String,
  text text: String,
  turn turn: Option(String),
  agent agent: Option(String),
) -> Result(domain.Step, ports.StoreError) {
  use _ <- result.try(
    domain.check_id(record_id, "record_id")
    |> result.try(fn(_) { domain.check_text(text) })
    |> result.try(fn(_) {
      case turn {
        Some(turn_id) -> domain.check_id(turn_id, "turn_id")
        None -> Ok(Nil)
      }
    })
    |> result.try(fn(_) {
      case agent {
        Some(name) -> domain.check_agent(name)
        None -> Ok(Nil)
      }
    })
    |> result.map_error(ports.Refused),
  )
  postgres.add(database, person, record_id, text, turn, agent)
}
