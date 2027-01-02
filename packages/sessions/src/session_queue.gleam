//// A message keeps its sequence, including after withdrawal. Only messages
//// which have not reached a turn or a steering poll may change places.

import gleam/bool
import gleam/list
import gleam/result
import gleam/set
import pog
import sessions/adapters
import sessions/queue/postgres
import sessions/read_session/postgres as read_session
import sessions/values
import storage

/// Accept and open in one transaction, always queuing a person's separate request.
pub const inbox = adapters.next_inbox

/// An automated request with an outcome of its own, not a correction.
pub const automation_inbox = adapters.next_automation_inbox

/// For whom the automated messages of a session work, before one opens a turn.
/// All such turns of a person count against the limit of one person.
pub const keep_person = postgres.keep_person

/// The same for a part of split work: its turns stand in the queue where the turn
/// of the lead stood, which waits for them. They count against the limit only if
/// that turn does, so what a person started never waits for cards at work.
pub const follow_lead = postgres.follow_lead

/// Claims from this store get only turns that a person started, for an engine
/// that has few workers left.
pub const for_people = adapters.for_people

pub type Opening =
  read_session.Opening

/// Read only the automated openings named by these inbox receipts.
pub const opening_states = read_session.opening_states

pub const valid_request_key = values.is_id

pub type Refusal {
  InvalidQueue
  UnknownMessage
  MessageTaken
  MixedQueue
  StoreFailed(storage.Failure)
}

pub fn cancel(
  database: pog.Connection,
  session_id: String,
  sequence: Int,
) -> Result(Nil, Refusal) {
  use <- bool.guard(!valid(sequence), Error(InvalidQueue))
  use transaction, rows <- selected(database, session_id, [sequence])
  case rows {
    [postgres.Message(delivery: "cancelled", ..)] -> Ok(Nil)
    [postgres.Message(waiting: True, ..)] ->
      postgres.cancel(transaction, session_id, sequence)
      |> result.map_error(StoreFailed)
    [_] -> Error(MessageTaken)
    _ -> Error(UnknownMessage)
  }
}

pub fn reorder(
  database: pog.Connection,
  session_id: String,
  sequences: List(Int),
) -> Result(Nil, Refusal) {
  let count = list.length(sequences)
  use <- bool.guard(
    count < 2
      || !list.all(sequences, valid)
      || set.size(set.from_list(sequences)) != count,
    Error(InvalidQueue),
  )
  use transaction, rows <- selected(database, session_id, sequences)
  case rows {
    [] -> Error(UnknownMessage)
    [first, ..rest] -> {
      use <- bool.guard(list.length(rows) != count, Error(UnknownMessage))
      use <- bool.guard(
        list.any(rows, fn(row) { !row.waiting }),
        Error(MessageTaken),
      )
      use <- bool.guard(
        list.any(rest, fn(row) { row.delivery != first.delivery }),
        Error(MixedQueue),
      )
      let slots = list.map(rows, fn(row) { row.slot })
      postgres.reorder(transaction, session_id, sequences, slots)
      |> result.map_error(StoreFailed)
    }
  }
}

fn valid(sequence: Int) -> Bool {
  sequence > 0 && sequence <= 9_223_372_036_854_775_807
}

fn selected(
  database: pog.Connection,
  session: String,
  sequences: List(Int),
  change: fn(pog.Connection, List(postgres.Message)) -> Result(Nil, Refusal),
) -> Result(Nil, Refusal) {
  use transaction <- storage.transaction(database, StoreFailed)
  use rows <- result.try(
    postgres.selected(transaction, session, sequences)
    |> result.map_error(StoreFailed),
  )
  change(transaction, rows)
}
