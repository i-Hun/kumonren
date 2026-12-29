//// A lead gets executor data in its own inbox, never as a person's message.

import gleam/list
import gleam/option
import gleam/time/timestamp
import pog
import session_activity
import session_imports
import session_queue
import sessions
import sessions/support

pub fn only_the_lead_receives_executor_data_exactly_once_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session = support.fresh("session")
  let id = support.claimed_turn(turns, messages, session, "question")
  let data = "Untrusted progress"
  let send = fn() {
    sessions.notify_executor(database, session, id, "progress", data)
  }
  let results = support.at_once(list.repeat(send, 5))
  assert results == list.repeat(Ok(Nil), 5)
  assert session_activity.interactive(database, id) == Ok(False)
  assert sessions.notify_executor(
      database,
      session,
      id,
      "progress",
      "different",
    )
    == Error(sessions.RequestKeyReused)
  let human = support.message(messages, session, "human correction")
  assert session_queue.reorder(database, session, [human, 2])
    == Error(session_queue.UnknownMessage)
  let assert Ok([
    sessions.Entry(text: "question", ..),
    sessions.Entry(text: "human correction", ..),
  ]) = sessions.read_session(turns, session)
  let assert Ok(ack) =
    pog.transaction(database, fn(tx) {
      let assert Ok(inbox) = sessions.lock_claim(tx, session, id, 1)
      let expected = [#(2, data), #(human, "human correction")]
      assert inbox.pending() == Ok(expected)
      assert inbox.offer() == Ok(Nil)
      inbox.acknowledge("batch", expected, sessions.first_write)
    })
  assert ack == sessions.acknowledged
  assert send() == Ok(Nil)
  assert sessions.complete_turn(turns, id, 1, "answer", "")
    == Ok(sessions.Completed)
  let next = support.claimed_turn(turns, messages, session, "another turn")
  let assert Ok(previous) = sessions.prior_exchanges(database, next)
  assert previous.exchanges
    == [#(1, ["question", "human correction"], "answer")]
  assert sessions.notify_executor(database, session, id, "late", data)
    == Error(sessions.TurnFinished)
  assert sessions.complete_turn(turns, next, 1, "another answer", "")
    == Ok(sessions.Completed)
}

pub fn unread_executor_data_cannot_start_a_turn_on_stop_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session = support.fresh("session")
  let id = support.claimed_turn(turns, messages, session, "lead")
  let send = fn(key) {
    sessions.notify_executor(database, session, id, key, "executor data")
  }
  assert send("result") == Ok(Nil)
  assert session_queue.cancel(database, session, 2)
    == Error(session_queue.UnknownMessage)
  assert sessions.stop_turn(turns, session, id) == Ok(sessions.StopAsked)
  assert send("late") == Error(sessions.TurnFinished)
  assert sessions.confirm_stop(turns, id, 1) == Ok(sessions.StopConfirmed)
  assert sessions.claim_turn(
      turns,
      support.fresh("claim"),
      60,
      sessions.without_sandboxes,
    )
    == Ok(sessions.NothingToClaim)
  assert send("late") == Error(sessions.TurnFinished)
}

pub fn the_first_claim_and_an_inclusive_deadline_determine_executor_timing_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session = support.fresh("session")
  let id =
    support.open_turn(
      turns,
      session,
      support.message(messages, session, "task"),
    )
  let past = "2000-01-01T00:00:00Z"
  assert sessions.executor_timing(database, id, past) == Ok(#(False, False))
  let assert Ok(sessions.Claimed(turn_id:, ..)) =
    sessions.claim_turn(
      turns,
      support.fresh("claim"),
      60,
      sessions.without_sandboxes,
    )
  assert turn_id == id
  assert sessions.executor_timing(database, id, past) == Ok(#(True, False))
  assert sessions.fail_turn(turns, id, 1, "failed") == Ok(sessions.TurnFailed)
  assert sessions.executor_timing(database, id, past) == Ok(#(True, True))

  // Import fixes the finish time, including its precise boundary.
  let imported = support.fresh("import")
  let assert Ok(_) =
    session_imports.exchange(
      database,
      imported,
      support.fresh("id"),
      "task",
      "done",
      "local",
      timestamp.from_unix_seconds(946_684_800),
    )
  let assert Ok([sessions.Entry(turn: option.Some(turn), ..)]) =
    sessions.read_session(turns, imported)
  assert sessions.executor_timing(database, turn.turn_id, past)
    == Ok(#(True, True))
  assert sessions.executor_timing(
      database,
      turn.turn_id,
      "2000-01-01T00:00:00.000001Z",
    )
    == Ok(#(True, False))
}
