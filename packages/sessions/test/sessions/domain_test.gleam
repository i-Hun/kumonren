//// Rules of a turn, without a database.

import gleam/option.{None, Some}
import gleam/string
import sessions/domain
import sessions/read_session/rows

pub fn impossible_rows_are_defects_test() {
  let assert Error(_) = domain.state("running", None, Some("a"), None)
  let assert Error(_) = domain.state("done", None, Some("a"), None)
  let assert Error(_) = domain.state("done", Some("c"), Some("a"), Some("d"))
  let assert Error(_) = domain.state("failed", None, None, None)
  let assert Error(_) = domain.state("failed", Some("c"), Some("a"), None)
  let assert Error(_) = domain.state("lost", None, None, None)
  let row = rows.TurnRow("t-1", "done", None, None, None, None)
  let assert Error(_) = rows.entry(1, "text", Some(row))
  let assert Ok(entry) = rows.entry(1, "text", None)
  assert entry.turn == None
}

pub fn limits_pass_test() {
  let long_answer = string.repeat("a", domain.answer_limit)
  let assert Ok(_) = domain.complete("t-1", 1, long_answer, "")
  let code = string.repeat("a", 64)
  let assert Ok(_) = domain.fail("t-1", 1, code)
  let assert Ok(_) = domain.open("t-1", "s-1", 1)
  let assert Ok(_) = domain.claim("worker-1", 1)
  let assert Ok(_) = domain.claim("worker-1", 3600)
  let assert Ok(_) = domain.renew("t-1", 1, 3600)
  let assert Ok(_) = domain.read("s-1")
}
