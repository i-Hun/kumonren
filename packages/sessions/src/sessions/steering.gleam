//// Bound to the transaction and turn of a live claim. A journal replay can
//// only repeat its original receipt; a new write consumes an ordered prefix.

import gleam/list
import gleam/result
import pog
import sessions/sql
import storage

pub type Corrections =
  List(#(Int, String))

pub type Inbox {
  Inbox(
    pending: fn() -> Result(Corrections, storage.Failure),
    acknowledge: fn(String, Corrections, Bool) -> Result(Bool, storage.Failure),
  )
}

pub fn locked(tx: pog.Connection, turn_id: String) -> Inbox {
  Inbox(
    pending: fn() {
      use rows <- result.map(
        sql.pending_corrections(tx, turn_id)
        |> result.map_error(storage.failure),
      )
      list.map(rows.rows, fn(row) { #(row.sequence, row.body) })
    },
    acknowledge: fn(key, messages, replay) {
      case replay, list.last(messages) {
        True, _ -> {
          use rows <- result.map(
            sql.recorded_corrections(tx, turn_id, key)
            |> result.map_error(storage.failure),
          )
          list.map(rows.rows, fn(row) { #(row.sequence, row.body) }) == messages
        }
        False, Error(Nil) -> Ok(True)
        False, Ok(#(through, _)) -> {
          use rows <- result.map(
            sql.acknowledge_corrections(tx, turn_id, key, through)
            |> result.map_error(storage.failure),
          )
          list.map(rows.rows, fn(row) { #(row.sequence, row.body) }) == messages
        }
      }
    },
  )
}
