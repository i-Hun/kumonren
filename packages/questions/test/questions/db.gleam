//// Helpers of the postgres tests: one pool, unique ids and the question that
//// most tests ask.

import audit
import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import pog
import questions
import questions/db/sql
import storage

pub fn draft() -> questions.Draft {
  questions.Draft(
    text: "Which month?",
    options: ["November", "December"],
    fallback: "November",
    wait_seconds: 600,
  )
}

pub fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 4)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  // Each test would keep its connections, and PostgreSQL runs out of them.
  process.send_exit(started.pid)
}

pub fn fresh(prefix: String) -> String {
  prefix <> "-" <> int.to_string(int.random(1_000_000_000))
}

/// The question of the call `c1` of this turn.
pub fn asked(db: pog.Connection, turn_id: String) -> questions.Question {
  let assert Ok(question) =
    questions.ask(db, turn_id:, call_id: "c1", draft: draft())
  question
}

/// The answer of ann in a transaction of its own.
pub fn answer(
  db: pog.Connection,
  question: questions.Question,
  text: String,
) -> Result(questions.Outcome, questions.Refusal) {
  use tx <- storage.transaction(db, questions.NotStored)
  let questions.Question(id:, turn_id:, ..) = question
  questions.answer(tx, id:, turn_id:, person: "ann", text:)
}

pub fn expire(db: pog.Connection, question: questions.Question) -> Nil {
  let assert Ok(pog.Returned(count: 1, ..)) =
    sql.expire_question(db, question.id)
  Nil
}

pub fn events(db: pog.Connection, turn_id: String) -> List(audit.Event) {
  let assert Ok(events) = audit.events(db, turn_id)
  list.map(events, fn(recorded) { recorded.event })
}

pub fn kinds(db: pog.Connection, turn_id: String) -> List(String) {
  list.map(events(db, turn_id), fn(event) { event.kind })
}
