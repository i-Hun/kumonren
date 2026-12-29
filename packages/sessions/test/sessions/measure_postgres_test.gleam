//// The load that the operator sees. The counts are of the whole database, so
//// every test compares them with what was there before.

import gleam/option.{Some}
import pog
import sessions
import sessions/forced_end/sql as forced
import sessions/support

const later = "2999-01-01T00:00:00Z"

fn load(
  database: pog.Connection,
  sandboxes: sessions.Sandboxes,
) -> sessions.Load {
  let assert Ok(load) =
    sessions.measures.load(database, sandboxes, sessions.turns_per_person)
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
    sessions.claim_turn(
      turns,
      support.fresh("claim"),
      600,
      sessions.with_sandboxes,
    )
  #(turn_id, claim_number)
}

pub fn a_turn_beside_a_busy_sandbox_is_queued_while_there_is_a_place_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 0)
  let box = support.fresh("box")
  let first = open(turns, messages, box)
  let #(claimed, _) = claim(turns)
  assert claimed == first
  let _ = open(turns, messages, box)
  assert load(database, sessions.with_sandboxes).queued == 1
  // With one turn of a person at a time it waits for the disk.
  let assert Ok(single) =
    sessions.measures.load(database, sessions.with_sandboxes, 1)
  assert single.queued == 0
  support.drain(turns, 0)
}

pub fn a_turn_with_no_place_beside_a_busy_sandbox_is_blocked_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 0)
  let box = support.fresh("box")
  let first = open(turns, messages, box)
  let #(claimed, number) = claim(turns)
  assert claimed == first
  support.crowd(turns, messages, box)
  let before = load(database, sessions.with_sandboxes)
  let _ = open(turns, messages, box)
  let after = load(database, sessions.with_sandboxes)
  assert after.blocked == before.blocked + 1
  assert after.queued == 0
  assert after.queue_age_seconds == 0
  assert sessions.claim_turn(
      turns,
      support.fresh("claim"),
      600,
      sessions.with_sandboxes,
    )
    == Ok(sessions.NothingToClaim)
  let assert Ok(_) = sessions.fail_turn(turns, first, number, "over")
  assert load(database, sessions.with_sandboxes).queued == 1
  support.drain(turns, 0)
}

pub fn without_sandboxes_a_turn_that_needs_one_is_blocked_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 0)
  let turn = open(turns, messages, support.fresh("box"))
  let #(claimed, _) = claim(turns)
  assert claimed == turn
  let off = load(database, sessions.without_sandboxes)
  let on = load(database, sessions.with_sandboxes)
  let assert Ok(_) = forced.expire_lease(database, turn)
  assert load(database, sessions.without_sandboxes).blocked == off.blocked + 1
  assert load(database, sessions.without_sandboxes).queued == 0
  assert load(database, sessions.with_sandboxes).queued == on.queued + 1
  support.drain(turns, 0)
}

pub fn a_woken_turn_is_queued_from_the_answer_on_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 0)
  let session = support.fresh("load")
  let turn =
    support.open_turn(turns, session, support.message(messages, session, "go"))
  let #(claimed, number) = claim(turns)
  assert claimed == turn
  let assert Ok(_) =
    pog.transaction(database, fn(transaction) {
      sessions.wait_claim(transaction, turn, number, Some(later))
    })
  // The person answers after an hour.
  let assert Ok(_) = forced.age_lease(database, turn)
  let assert Ok(_) =
    pog.transaction(database, fn(transaction) {
      sessions.wake_turn(transaction, session, turn)
    })
  let woken = load(database, sessions.with_sandboxes)
  assert woken.queued == 1
  assert woken.queue_age_seconds < 60
  support.drain(turns, 0)
}

pub fn only_turns_that_ended_lately_are_counted_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 0)
  let turn = open(turns, messages, support.fresh("box"))
  let #(claimed, number) = claim(turns)
  assert claimed == turn
  let before = load(database, sessions.with_sandboxes)
  let assert Ok(_) = sessions.fail_turn(turns, turn, number, "over")
  assert load(database, sessions.with_sandboxes).failed == before.failed + 1
  let assert Ok(_) = forced.age_finish(database, turn)
  assert load(database, sessions.with_sandboxes).failed == before.failed
}

pub fn a_conversation_with_files_on_the_busy_disk_is_blocked_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 0)
  let box = support.fresh("box")
  let session = support.fresh("load")
  let ask = fn() {
    let sequence = support.message_in(messages, session, box, "go")
    support.open_turn(turns, session, sequence)
  }
  let turn = ask()
  let #(_, number) = claim(turns)
  let operation = support.operation()
  assert sessions.sandbox_operations.admit(
      database,
      operation,
      box,
      "command",
      turn,
      session,
      number,
      fn(_, _) { Ok(Nil) },
    )
    == Ok(sessions.operation_changed)
  assert sessions.sandbox_operations.finish(database, operation)
    == Ok(sessions.operation_changed)
  let assert Ok(_) = sessions.fail_turn(turns, turn, number, "over")
  // Another conversation of the person has the disk now.
  let _ = open(turns, messages, box)
  let _ = claim(turns)
  let before = load(database, sessions.with_sandboxes)
  let _ = ask()
  let after = load(database, sessions.with_sandboxes)
  assert after.blocked == before.blocked + 1
  assert after.queued == 0
  support.drain(turns, 0)
}
