//// The session of each of many turns, on a real PostgreSQL.

import gleam/dict
import sessions
import sessions/support
import storage
import turn_sessions

pub fn each_turn_names_its_session_test() -> Nil {
  use turns, messages, database <- support.with_turns
  let first = support.fresh("session")
  let second = support.fresh("session")
  let one =
    support.open_turn(turns, first, support.message(messages, first, "a"))
  let two =
    support.open_turn(turns, second, support.message(messages, second, "b"))
  assert turn_sessions.read(database, [one, two, support.fresh("turn")])
    == Ok(dict.from_list([#(one, first), #(two, second)]))
  assert turn_sessions.read(database, []) == Ok(dict.new())
}

pub fn only_automated_messages_of_the_requested_sessions_supply_turns_test() -> Nil {
  use turns, messages, database <- support.with_turns
  let first = support.fresh("session")
  let second = support.fresh("session")
  let third = support.fresh("session")
  let key = support.fresh("key")
  let automated = fn(id) {
    use transaction <- storage.transaction(database, fn(_) { sessions.TryAgain })
    let #(inbox, _) = sessions.in_transaction(transaction, True)
    sessions.accept_message(
      inbox,
      session_id: id,
      request_key: key,
      text: "task",
      sandbox_name: "local",
    )
  }
  let assert Ok(sessions.Accepted(1)) = automated(first)
  let assert Ok(sessions.Accepted(1)) = automated(third)
  let one = support.open_turn(turns, first, 1)
  let _ =
    support.open_turn(
      turns,
      second,
      support.message(messages, second, "personal"),
    )
  let _ = support.open_turn(turns, third, 1)
  assert turn_sessions.automated(database, [first, second])
    == Ok([#(first, 1, key, one)])
}

pub fn only_turns_of_the_session_give_their_opening_message_test() -> Nil {
  use turns, messages, database <- support.with_turns
  let first = support.fresh("session")
  let second = support.fresh("session")
  let one =
    support.open_turn(turns, first, support.message(messages, first, "Mine"))
  let two =
    support.open_turn(turns, second, support.message(messages, second, "b"))
  assert turn_sessions.openings(database, first, [one, two, "none"])
    == Ok(dict.from_list([#(one, "Mine")]))
}

pub fn a_sandbox_is_busy_while_a_turn_of_it_runs_test() -> Nil {
  use turns, _, database <- support.with_turns
  let session = support.fresh("session")
  let box = support.fresh("box")
  assert turn_sessions.sandbox_busy(database, box) == Ok(False)
  let assert Ok(sessions.Accepted(sequence)) =
    sessions.accept_message(
      sessions.postgres(database),
      session_id: session,
      request_key: "r-1",
      text: "task",
      sandbox_name: box,
    )
  assert turn_sessions.sandbox(database, session) == Ok(box)
  assert turn_sessions.sandbox(database, support.fresh("none")) == Ok("")
  let turn = support.open_turn(turns, session, sequence)
  // Not claimed yet, and another conversation of the person asks too.
  assert turn_sessions.sandbox_busy(database, box) == Ok(True)
  assert turn_sessions.sandbox_busy(database, support.fresh("box")) == Ok(False)
  let assert Ok(_) =
    sessions.stop_turn(turns, session_id: session, turn_id: turn)
  assert turn_sessions.sandbox_busy(database, box) == Ok(False)
}
