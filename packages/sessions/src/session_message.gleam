//// Public entry for one message of a conversation and the turn that answers it,
//// for who waits for the answer: a long conversation costs no more than a new
//// one. `sessions.read_session` gives the whole conversation.

import gleam/list
import gleam/option.{type Option, None}
import gleam/result
import pog
import sessions.{type Entry, type Refusal, type Turn}
import sessions/activity/postgres as activity
import sessions/read_session/handler
import storage

/// The message with the turn that it opened, its state and its answer. `None`
/// for a message that is not there.
pub fn read(
  database: pog.Connection,
  session_id session_id: String,
  sequence sequence: Int,
) -> Result(Option(Entry), Refusal) {
  handler.message(database, handler.Command(session_id:), sequence)
  |> result.map(option.map(_, sessions.domain_entry_to_public))
  |> result.map_error(sessions.refused)
}

/// The turn that took this message in while it worked, or has it to read.
pub fn joined_turn(
  database: pog.Connection,
  session_id session_id: String,
  sequence sequence: Int,
) -> Result(Option(Turn), Refusal) {
  use members <- result.try(
    activity.turn_messages(database, session_id, sequence)
    |> result.map_error(failed),
  )
  case list.find(members, fn(one) { one.opens }) {
    Error(Nil) -> Ok(None)
    Ok(opener) ->
      read(database, session_id:, sequence: opener.sequence)
      |> result.map(option.then(_, fn(entry) { entry.turn }))
  }
}

/// What a failed step beside the store of the sessions is for its caller.
pub fn failed(failure: storage.Failure) -> Refusal {
  case failure {
    storage.Unavailable -> sessions.TryAgain
    storage.Constraint(name) -> sessions.StoreDefect(name)
    storage.Defect(detail) -> sessions.StoreDefect(detail)
  }
}
