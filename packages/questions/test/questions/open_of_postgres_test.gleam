//// The open questions of many turns at once, on a real PostgreSQL.

import gleam/dict
import questions
import questions/db

pub fn only_open_questions_of_the_asked_turns_are_found_test() -> Nil {
  use conn <- db.with_db
  let #(open, expired, other) = #(
    db.fresh("turn"),
    db.fresh("turn"),
    db.fresh("turn"),
  )
  let question = db.asked(conn, open)
  db.expire(conn, db.asked(conn, expired))
  let _ = db.asked(conn, other)
  let asked = questions.Asked(question.id, question.text)
  assert questions.open_of(conn, [open, expired, "none"])
    == Ok(dict.from_list([#(open, asked)]))
}
