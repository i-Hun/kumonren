//// A mailbox that cannot be cleared is tried again, less and less often.

import gleam/list
import gleam/string
import sessions
import sessions/forced_end/sql as forced
import sessions/support

pub fn a_mailbox_that_stays_is_taken_after_growing_pauses_test() -> Nil {
  use turns, messages, database <- support.with_turns
  support.drain(turns, 1)
  let id = support.fresh("session")
  let name = support.fresh("sandbox")
  let turn =
    support.open_turn(turns, id, support.message_in(messages, id, name, "task"))
  let assert Ok(sessions.Claimed(..)) =
    sessions.claim_turn(
      turns,
      support.fresh("engine"),
      60,
      sessions.with_sandboxes,
    )
  let mailboxes = sessions.script_mailboxes
  let path = ".kumonren/scripts/" <> string.repeat("A", 32)
  assert mailboxes.remember(database, turn, [path]) == Ok(Nil)
  let taken = fn() {
    let assert Ok(due) = mailboxes.due(database)
    list.any(due, fn(mailbox) { mailbox.turn_id == turn })
  }
  let pass = fn(seconds) {
    let assert Ok(_) = forced.pass_time(database, turn, seconds)
    Nil
  }
  assert !taken()
  assert sessions.fail_turn(turns, turn, 1, "failed") == Ok(sessions.TurnFailed)
  assert taken()
  assert !taken()
  // At first after two seconds, then after as long as the turn is over.
  pass(3.0)
  assert taken()
  pass(60.0)
  assert taken()
  pass(50.0)
  assert !taken()
  pass(14.0)
  assert taken()
  // Never after more than an hour.
  pass(300_000.0)
  assert taken()
  pass(3500.0)
  assert !taken()
  pass(101.0)
  assert taken()
}
