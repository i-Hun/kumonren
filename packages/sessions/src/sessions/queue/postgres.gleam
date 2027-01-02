import gleam/list
import gleam/result
import pog
import sessions/domain
import sessions/queue/sql
import sessions/sql as shared
import storage

pub type Message {
  Message(delivery: String, waiting: Bool, slot: Int)
}

/// The lock and the fresh snapshot stay with the caller until it commits.
pub fn selected(
  transaction: pog.Connection,
  session: String,
  sequences: List(Int),
) -> Result(List(Message), storage.Failure) {
  use locked <- result.try(
    shared.lock_session(transaction, session)
    |> result.map_error(storage.failure),
  )
  case locked.rows {
    [] -> Ok([])
    [_, ..] -> {
      use rows <- result.map(
        sql.selected(transaction, session, sequences)
        |> result.map_error(storage.failure),
      )
      use row <- list.map(rows.rows)
      let waiting =
        domain.waiting(row.delivery, row.started, row.recorded, row.offered)
      Message(row.delivery, waiting, row.slot)
    }
  }
}

pub fn cancel(
  transaction: pog.Connection,
  session: String,
  sequence: Int,
) -> Result(Nil, storage.Failure) {
  sql.cancel(transaction, session, sequence)
  |> result.map_error(storage.failure)
  |> result.replace(Nil)
}

pub fn reorder(
  transaction: pog.Connection,
  session: String,
  sequences: List(Int),
  slots: List(Int),
) -> Result(Nil, storage.Failure) {
  sql.reorder(transaction, session, sequences, slots)
  |> result.map_error(storage.failure)
  |> result.replace(Nil)
}

pub fn keep_person(
  transaction: pog.Connection,
  session: String,
  person: String,
) -> Result(Nil, storage.Failure) {
  sql.keep_person(transaction, session, person)
  |> result.map_error(storage.failure)
  |> result.replace(Nil)
}

pub fn follow_lead(
  transaction: pog.Connection,
  session: String,
  lead_turn: String,
) -> Result(Nil, storage.Failure) {
  sql.follow_lead(transaction, session, lead_turn)
  |> result.map_error(storage.failure)
  |> result.replace(Nil)
}
