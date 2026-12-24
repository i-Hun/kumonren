//// The load that the operator sees. The counts are of the whole database, so
//// every test compares them with what was there before.

import gleam/option.{Some}
import pog
import sessions
import sessions/forced_end/sql as forced
import sessions/support

const later = "2999-01-01T00:00:00Z"

fn load(db: pog.Connection, sandboxes: Bool) -> sessions.Load {
  let assert Ok(load) = sessions.load(db, sandboxes:)
  load
}

fn open(
  turns: sessions.TurnStore,
  messages: sessions.MessageStore,
  sandbox: String,
) -> String {
  let session = support.fresh("load")
  let sequence = support.message_in(messages, session, sandbox, "go")
  support.open_turn(turns, session, sequence)
}

fn claim(turns: sessions.TurnStore) -> #(String, Int) {
  let assert Ok(sessions.Claimed(turn_id:, claim_number:, ..)) =
    sessions.claim_turn(turns, support.fresh("claim"), 600, True)
  #(turn_id, claim_number)
}

pub fn a_turn_behind_a_busy_sandbox_is_blocked_and_not_queued_test() -> Nil {
  use turns, messages, db <- support.with_turns
  support.drain(turns, 0)
  let box = support.fresh("box")
  let first = open(turns, messages, box)
  let #(claimed, number) = claim(turns)
  assert claimed == first
  let before = load(db, True)
  let _ = open(turns, messages, box)
  let after = load(db, True)
  assert after.blocked == before.blocked + 1
  assert after.queued == 0
  assert after.queue_age_seconds == 0
  let assert Ok(_) = sessions.fail_turn(turns, first, number, "over")
  assert load(db, True).queued == 1
  support.drain(turns, 0)
}

pub fn without_sandboxes_a_turn_that_needs_one_is_blocked_test() -> Nil {
  use turns, messages, db <- support.with_turns
  support.drain(turns, 0)
  let turn = open(turns, messages, support.fresh("box"))
  let #(claimed, _) = claim(turns)
  assert claimed == turn
  let off = load(db, False)
  let on = load(db, True)
  let assert Ok(_) = forced.expire_lease(db, turn)
  assert load(db, False).blocked == off.blocked + 1
  assert load(db, False).queued == 0
  assert load(db, True).queued == on.queued + 1
  support.drain(turns, 0)
}

pub fn a_woken_turn_is_queued_from_the_answer_on_test() -> Nil {
  use turns, messages, db <- support.with_turns
  support.drain(turns, 0)
  let session = support.fresh("load")
  let turn =
    support.open_turn(turns, session, support.message(messages, session, "go"))
  let #(claimed, number) = claim(turns)
  assert claimed == turn
  let assert Ok(_) =
    pog.transaction(db, fn(tx) {
      sessions.wait_claim(tx, turn, number, Some(later))
    })
  // The person answers after an hour.
  let assert Ok(_) = forced.age_lease(db, turn)
  let assert Ok(_) =
    pog.transaction(db, fn(tx) { sessions.wake_turn(tx, session, turn) })
  let woken = load(db, True)
  assert woken.queued == 1
  assert woken.queue_age_seconds < 60
  support.drain(turns, 0)
}

pub fn only_turns_that_ended_lately_are_counted_test() -> Nil {
  use turns, messages, db <- support.with_turns
  support.drain(turns, 0)
  let turn = open(turns, messages, support.fresh("box"))
  let #(claimed, number) = claim(turns)
  assert claimed == turn
  let before = load(db, True)
  let assert Ok(_) = sessions.fail_turn(turns, turn, number, "over")
  assert load(db, True).failed == before.failed + 1
  let assert Ok(_) = forced.age_finish(db, turn)
  assert load(db, True).failed == before.failed
}
