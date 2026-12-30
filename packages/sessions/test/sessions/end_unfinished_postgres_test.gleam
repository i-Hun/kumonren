//// Ending every unfinished turn of a restored database, on a real PostgreSQL.

import gleam/list
import gleam/option
import gleam/string
import session_sandboxes
import sessions
import sessions/support

fn states(
  turns: sessions.TurnStore,
  session_id: String,
) -> List(sessions.State) {
  let assert Ok(entries) = sessions.read_session(turns, session_id:)
  list.map(entries, fn(entry: sessions.Entry) {
    let assert option.Some(turn) = entry.turn
    turn.state
  })
}

pub fn no_turn_and_no_queued_message_survives_test() -> Nil {
  use turns, messages, database <- support.with_turns
  let assert Ok(_) = sessions.end_unfinished(database)
  let #(busy, stopping) = #(support.fresh("s"), support.fresh("s"))
  let turn = support.claimed_turn(turns, messages, busy, "first")
  let _ = support.message(messages, busy, "queued")
  let _ = support.message(messages, busy, "queued too")
  let asked = support.claimed_turn(turns, messages, stopping, "stop me")
  let assert Ok(sessions.StopAsked) =
    sessions.stop_turn(turns, session_id: stopping, turn_id: asked)

  assert sessions.end_unfinished(database) == Ok(4)
  assert states(turns, busy) == list.repeat(sessions.Failed("restored"), 3)
  assert states(turns, stopping) == [sessions.Stopped]
  assert sessions.renew_claim(
      turns,
      turn_id: turn,
      claim_number: 1,
      lease_seconds: 60,
    )
    == Error(sessions.TurnFinished)
  assert sessions.claim_turn(
      turns,
      claim_key: support.fresh("engine"),
      lease_seconds: 60,
      sandboxes: sessions.without_sandboxes,
    )
    == Ok(sessions.NothingToClaim)
  assert sessions.end_unfinished(database) == Ok(0)
}

pub fn every_operation_of_a_sandbox_is_finished_test() -> Nil {
  use turns, messages, database <- support.with_turns
  let assert Ok(_) = sessions.end_unfinished(database)
  let assert Ok(_) = session_sandboxes.finish_all(database)
  let name = support.fresh("sandbox")
  let id = support.fresh("s")
  let sequence = support.message_in(messages, id, name, "task")
  let turn = support.open_turn(turns, id, sequence)
  let assert Ok(sessions.Claimed(..)) =
    sessions.claim_turn(
      turns,
      claim_key: support.fresh("engine"),
      lease_seconds: 60,
      sandboxes: sessions.with_sandboxes,
    )
  let operation = string.repeat("0", 22) <> "1234567890"
  assert session_sandboxes.admit(
      database,
      operation,
      name,
      "command",
      turn,
      id,
      1,
      fn(_, _) { Ok(Nil) },
    )
    == Ok(sessions.operation_changed)
  assert session_sandboxes.finish_all(database) == Ok(1)
  assert session_sandboxes.finish_all(database) == Ok(0)
  let assert Ok(_) = sessions.end_unfinished(database)
  Nil
}
