//// One message with its turn, on a real PostgreSQL.

import gleam/list
import gleam/option.{None, Some}
import pog
import session_message
import sessions
import sessions/support

pub fn one_message_is_read_as_the_whole_conversation_shows_it_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let turn_id = support.claimed_turn(turns, messages, session_id, "one")
  let accept = fn(text) {
    let assert Ok(receipt) =
      sessions.accept_message(
        messages,
        session_id:,
        request_key: support.fresh("key"),
        text:,
        sandbox_name: session_id,
      )
    receipt.sequence
  }
  let joined = accept("two")
  agree(turns, database, session_id)
  let assert Ok(Some(turn)) =
    session_message.joined_turn(database, session_id:, sequence: joined)
  assert turn == sessions.Turn(turn_id, sessions.Running)
}

/// Each entry of the conversation is what its message alone gives.
fn agree(
  turns: sessions.TurnStore,
  database: pog.Connection,
  session_id: String,
) -> Nil {
  let assert Ok(entries) = sessions.read_session(turns, session_id:)
  assert list.length(entries) == 2
  use entry <- list.each(entries)
  assert session_message.read(database, session_id:, sequence: entry.sequence)
    == Ok(Some(entry))
}

pub fn a_message_that_is_not_there_is_none_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let _ = support.claimed_turn(turns, messages, session_id, "one")
  let read = fn(session_id, sequence) {
    session_message.read(database, session_id:, sequence:)
  }
  assert read(session_id, 9) == Ok(None)
  // Zero is no message, not all of them.
  assert read(session_id, 0) == Ok(None)
  assert read(support.fresh("session"), 1) == Ok(None)
  assert read("", 1) == Error(sessions.InvalidSessionId)
  assert session_message.joined_turn(database, session_id:, sequence: 9)
    == Ok(None)
}
