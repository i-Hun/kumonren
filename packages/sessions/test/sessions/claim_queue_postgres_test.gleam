//// A claim walks the queue from its oldest turn and keeps the lock of one
//// session, whatever it passes on the way.

import audit
import gleam/dict
import gleam/erlang/process
import pog
import sessions
import sessions/lock_holder/sql as locks
import sessions/support
import storage

const minute = 60

fn waiting(
  turns: sessions.TurnStore,
  messages: sessions.MessageStore,
  sandbox: String,
) -> #(String, String) {
  let session_id = support.fresh("session")
  let sequence = support.message_in(messages, session_id, sandbox, "task")
  #(session_id, support.open_turn(turns, session_id, sequence))
}

fn await_blocked_claim(transaction: pog.Connection, attempts: Int) -> Nil {
  let assert Ok(waiting) = locks.waiting_on_us(transaction)
  case waiting.rows {
    [] if attempts > 0 -> {
      process.sleep(10)
      await_blocked_claim(transaction, attempts - 1)
    }
    _ -> {
      assert waiting.count == 1
    }
  }
}

pub fn a_claim_locks_only_the_session_it_takes_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let busy = support.fresh("sandbox")
  let #(_, running) = waiting(turns, messages, busy)
  let claim = fn() {
    sessions.claim_turn(
      turns,
      support.fresh("engine"),
      minute,
      sessions.with_sandboxes,
    )
  }
  let assert Ok(sessions.Claimed(turn_id:, ..)) = claim()
  assert turn_id == running
  support.crowd(turns, messages, busy)
  // In the order of the queue: a turn whose sandbox is busy, one whose session
  // somebody has locked, a free one and one that the claim need not look at.
  let #(_, blocked) = waiting(turns, messages, busy)
  let #(_, locked) = waiting(turns, messages, support.fresh("sandbox"))
  let name = support.fresh("sandbox")
  let #(session_id, free) = waiting(turns, messages, name)
  let #(_, later) = waiting(turns, messages, support.fresh("sandbox"))

  let taken = process.new_subject()
  let assert Ok(Nil) = {
    use transaction <- storage.transaction(database, fn(_) { Nil })
    let assert Ok(_) = locks.hold_session(transaction, locked)
    // The claim takes its turn and then waits for the counter of the journal.
    let assert Ok(Nil) =
      audit.record(transaction, audit.Event(free, "step", dict.new()))
    process.spawn(fn() { process.send(taken, claim()) })
    await_blocked_claim(transaction, 200)
    let is_free = fn(turn_id) {
      let assert Ok(found) = locks.free_session(database, turn_id)
      found.count == 1
    }
    assert is_free(blocked)
    assert !is_free(locked)
    assert !is_free(free)
    assert is_free(later)
    Ok(Nil)
  }
  assert process.receive(taken, within: 2000)
    == Ok(Ok(sessions.Claimed(free, session_id, "task", 1, name)))
}
