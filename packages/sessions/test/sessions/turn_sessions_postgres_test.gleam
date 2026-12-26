//// The session of each of many turns, on a real PostgreSQL.

import gleam/dict
import sessions/support
import turn_sessions

pub fn each_turn_names_its_session_test() -> Nil {
  use turns, messages, db <- support.with_turns
  let first = support.fresh("session")
  let second = support.fresh("session")
  let one =
    support.open_turn(turns, first, support.message(messages, first, "a"))
  let two =
    support.open_turn(turns, second, support.message(messages, second, "b"))
  assert turn_sessions.read(db, [one, two, support.fresh("turn")])
    == Ok(dict.from_list([#(one, first), #(two, second)]))
  assert turn_sessions.read(db, []) == Ok(dict.new())
}
