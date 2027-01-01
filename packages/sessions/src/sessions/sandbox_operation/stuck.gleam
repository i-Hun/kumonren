//// Sandboxes whose launcher never told the end of the work in them, because it
//// died or because nobody heard it.

import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import sessions/sandbox_operation/postgres.{type Mark}
import sessions/sandbox_operation/sql
import storage

/// A sandbox for the caller to stop. `close` is for after it was seen stopped:
/// it closes what was open there, and `note` runs in the same transaction.
/// Until then no other turn gets the sandbox. A caller that gives up leaves it
/// to be taken again later.
pub type Stuck {
  Stuck(turn_id: String, session_id: String, name: String, close: Mark)
}

/// Takes one sandbox where every open operation is older than `seconds` and has
/// lost its turn: that ended, waits or is with another claim. No call of a
/// launcher may last that long.
pub fn take(
  database: pog.Connection,
  older_than_seconds seconds: Int,
) -> Result(Option(Stuck), storage.Failure) {
  use taken <- result.map(
    storage.write(database, sql.take_stuck(_, seconds))
    |> result.map_error(storage.failure),
  )
  case taken.rows {
    [] -> None
    [row, ..] ->
      Some(
        Stuck(row.turn_id, row.session_id, row.sandbox_name, close(
          database,
          row.operation_id,
          seconds,
          _,
        )),
      )
  }
}

fn close(
  database: pog.Connection,
  operation_id: String,
  seconds: Int,
  note: fn(pog.Connection) -> Result(Nil, storage.Failure),
) -> Result(Nil, storage.Failure) {
  use transaction <- storage.transaction(database, fn(error) { error })
  use closed <- result.try(
    sql.close_stuck(transaction, operation_id, seconds)
    |> result.map_error(storage.failure),
  )
  case closed.rows {
    [] -> Ok(Nil)
    _ -> note(transaction)
  }
}
