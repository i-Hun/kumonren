//// The engine confirms a stop on a real PostgreSQL.

import gleam/list
import sessions
import sessions/support

pub fn confirm_refusals_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let confirm = fn(turn_id, claim_number) {
    sessions.confirm_stop(turns, turn_id:, claim_number:)
  }
  assert confirm(support.fresh("turn"), 1) == Error(sessions.UnknownTurn)
  let sequence = support.message(messages, session_id, "the question")
  let turn_id = support.open_turn(turns, session_id, sequence)
  assert confirm(turn_id, 1) == Error(sessions.NotClaimed)
  let assert Ok(sessions.Claimed(claim_number: 1, ..)) =
    sessions.claim_turn(
      turns,
      claim_key: support.fresh("worker"),
      lease_seconds: 60,
      sandboxes: sessions.without_sandboxes,
    )
  // An engine cannot end the turn as stopped on its own.
  assert confirm(turn_id, 1) == Error(sessions.StopNotRequested)
  assert confirm(turn_id, 2) == Error(sessions.ClaimLost)
  assert support.state(turns, session_id) == sessions.Running
  assert sessions.fail_turn(
      turns,
      turn_id:,
      claim_number: 1,
      code: "engine_crashed",
    )
    == Ok(sessions.TurnFailed)
  assert confirm(turn_id, 1) == Error(sessions.TurnFinished)
  assert support.kinds(support.events(database, turn_id))
    == ["turn.opened", "turn.claimed", "turn.failed"]
}

pub fn a_late_confirmation_still_ends_the_turn_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let turn_id = support.claimed_briefly(turns, messages, session_id)
  assert sessions.stop_turn(turns, session_id:, turn_id:)
    == Ok(sessions.StopAsked)
  support.wait_for_the_end_of_a_short_lease()
  assert sessions.confirm_stop(turns, turn_id:, claim_number: 1)
    == Ok(sessions.StopConfirmed)
  let assert Ok(last) = list.last(support.events(database, turn_id))
  assert support.code_fact(last, "by") == Ok("engine")
}
