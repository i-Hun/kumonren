//// Imported exchanges on a real database.

import gleam/option.{Some}
import gleam/time/timestamp
import pog
import session_imports
import sessions
import sessions/support

fn import_one(
  database: pog.Connection,
  session_id: String,
  id: String,
  text: String,
  answer: String,
) -> Result(sessions.Receipt, sessions.Refusal) {
  session_imports.exchange(
    database,
    session_id:,
    id:,
    text:,
    answer:,
    sandbox_name: "local",
    at: timestamp.from_unix_seconds(1_700_000_000),
  )
}

pub fn an_imported_exchange_is_done_and_no_engine_gets_it_test() -> Nil {
  use turns, messages, database <- support.with_turns
  let session = support.fresh("imported-")
  let id = support.fresh("m-")
  assert import_one(database, session, id, "Hello", "Hi.")
    == Ok(sessions.Accepted(1))
  assert import_one(database, session, id, "Hello", "Hi.")
    == Ok(sessions.Replayed(1))
  assert import_one(database, session, id, "Another", "Hi.")
    == Error(sessions.RequestKeyReused)

  let assert Ok([entry]) = sessions.read_session(turns, session_id: session)
  let assert sessions.Entry(text: "Hello", turn: Some(turn), ..) = entry
  assert turn.state == sessions.Done(answer: "Hi.", private_draft: "")
  assert session_imports.written_here(database, session_id: session)
    == Ok(False)

  // A message of a person waits for no imported turn, and is the next one.
  let sequence = support.message(messages, session, "And now?")
  assert sequence == 2
  let assert Ok(sessions.Opened(_)) =
    sessions.open_turn(
      turns,
      turn_id: support.fresh("t-"),
      session_id: session,
      message_sequence: sequence,
    )
  assert session_imports.written_here(database, session_id: session) == Ok(True)
}

pub fn a_refused_answer_leaves_no_message_test() -> Nil {
  use turns, _, database <- support.with_turns
  let session = support.fresh("imported-")
  assert import_one(database, session, support.fresh("m-"), "Hello", "  ")
    == Error(sessions.EmptyAnswer)
  assert import_one(
      database,
      session,
      support.fresh("m-"),
      "Hello",
      "a\u{0000}",
    )
    == Error(sessions.NullCharacter)
  assert sessions.read_session(turns, session_id: session)
    == Error(sessions.UnknownSession)
}

pub fn an_import_preserves_a_storage_failure_test() -> Nil {
  use database <- support.with_unavailable
  assert import_one(database, "imported-a", "m-a", "Hello", "Hi.")
    == Error(sessions.TryAgain)
}
