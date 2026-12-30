//// The erasure of what people set to start.

import gleam/result
import pog
import storage
import triggers/erase/sql

/// Deletes the triggers and wakes of this person with their history.
pub fn of_person(
  transaction: pog.Connection,
  person_id: String,
) -> Result(Nil, storage.Failure) {
  storage.write(transaction, sql.erase_of_person(_, person_id))
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

/// Deletes these conversations' wakes and the texts and events of their runs.
pub fn of_sessions(
  transaction: pog.Connection,
  session_ids: List(String),
) -> Result(Nil, storage.Failure) {
  use _ <- result.try(
    sql.erase_loops(transaction, session_ids)
    |> result.map_error(storage.failure),
  )
  sql.erase_run_texts(transaction, session_ids)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}
