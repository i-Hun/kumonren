//// A write for a turn that goes on, whichever claim holds it.

import pog
import sessions
import sessions/support
import storage
import unfinished_turn

fn lock(
  database: pog.Connection,
  session_id: String,
  turn_id: String,
) -> Result(Nil, sessions.Refusal) {
  use transaction <- storage.transaction(database, fn(_) { sessions.TryAgain })
  unfinished_turn.lock(transaction, session_id:, turn_id:)
}

pub fn a_turn_is_writable_until_it_ends_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let turn_id = support.claimed_briefly(turns, messages, session_id)
  assert lock(database, session_id, turn_id) == Ok(Nil)
  assert lock(database, "other", turn_id) == Error(sessions.UnknownTurn)
  assert lock(database, session_id, "unknown") == Error(sessions.UnknownTurn)

  // It holds without a live claim and gives none back.
  support.wait_for_the_end_of_a_short_lease()
  assert lock(database, session_id, turn_id) == Ok(Nil)
  let assert Ok(sessions.Claimed(claim_number: 2, ..)) =
    sessions.claim_turn(
      turns,
      support.fresh("next"),
      60,
      sessions.without_sandboxes,
    )
  assert lock(database, session_id, turn_id) == Ok(Nil)
  assert sessions.renew_claim(
      turns,
      turn_id:,
      claim_number: 1,
      lease_seconds: 60,
    )
    == Error(sessions.ClaimLost)

  let assert Ok(_) =
    sessions.fail_turn(turns, turn_id:, claim_number: 2, code: "ended")
  assert lock(database, session_id, turn_id) == Error(sessions.TurnFinished)
}

pub fn a_stopped_turn_is_not_writable_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let session_id = support.fresh("session")
  let turn_id =
    support.claimed_turn(turns, messages, session_id, "the question")
  let assert Ok(sessions.StopAsked) =
    sessions.stop_turn(turns, session_id:, turn_id:)
  assert lock(database, session_id, turn_id) == Error(sessions.TurnStopped)
}
