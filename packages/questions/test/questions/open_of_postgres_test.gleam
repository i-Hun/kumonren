//// The open questions of many turns at once, on a real PostgreSQL.

import gleam/dict
import questions
import questions/database

pub fn only_open_questions_of_the_asked_turns_are_found_test() -> Nil {
  use conn <- database.with_db
  let #(open, expired, other) = #(
    database.fresh("turn"),
    database.fresh("turn"),
    database.fresh("turn"),
  )
  let question = database.asked(conn, open)
  database.expire(conn, database.asked(conn, expired))
  let _ = database.asked(conn, other)
  let asked = questions.Asked(question.id, question.text)
  assert questions.open_of(conn, [open, expired, "none"])
    == Ok(dict.from_list([#(open, asked)]))
}
