//// The working copy of the successful exchanges before a turn. The owning
//// session and the upper bound both come from the turn, never the engine.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import sessions/sql
import storage

pub type Conversation {
  Conversation(
    summary: Option(String),
    exchanges: List(#(Int, List(String), String)),
  )
}

fn latest(
  db: pog.Connection,
  turn_id: String,
) -> Result(#(Int, Option(String)), storage.Failure) {
  use rows <- result.map(
    sql.latest_summary(db, turn_id) |> result.map_error(storage.failure),
  )
  case rows.rows {
    [row, ..] -> #(row.through_sequence, Some(row.body))
    [] -> #(0, None)
  }
}

pub fn read(
  db: pog.Connection,
  turn_id: String,
) -> Result(Conversation, storage.Failure) {
  use #(through, summary) <- result.try(latest(db, turn_id))
  use rows <- result.map(
    sql.list_exchanges(db, turn_id, through)
    |> result.map_error(storage.failure),
  )
  Conversation(
    summary,
    list.map(rows.rows, fn(row) {
      #(row.sequence, [row.question, ..row.corrections], row.answer)
    }),
  )
}

pub fn find(
  tx: pog.Connection,
  turn_id: String,
  key: String,
) -> Result(Option(#(Int, String)), storage.Failure) {
  use found <- result.map(
    sql.find_summary(tx, turn_id, key) |> result.map_error(storage.failure),
  )
  case found.rows {
    [row, ..] -> Some(#(row.through_sequence, row.body))
    [] -> None
  }
}

pub type Outcome {
  Saved
  UnsafeCut
  KeyReused
}

/// Called under the session and turn locks in the claim transaction. Check
/// replay before progress, even if a later round has advanced the cut.
pub fn save(
  tx: pog.Connection,
  turn_id: String,
  key: String,
  through: Int,
  text: String,
) -> Result(Outcome, storage.Failure) {
  use found <- result.try(find(tx, turn_id, key))
  case found {
    Some(#(cut, body)) if cut == through && body == text -> Ok(Saved)
    Some(_) -> Ok(KeyReused)
    None -> {
      use #(covered, _) <- result.try(latest(tx, turn_id))
      case through <= covered {
        True -> Ok(UnsafeCut)
        False -> {
          use saved <- result.map(
            sql.save_summary(tx, turn_id, key, through, text)
            |> result.map_error(storage.failure),
          )
          case saved.rows {
            [] -> UnsafeCut
            [_, ..] -> Saved
          }
        }
      }
    }
  }
}
