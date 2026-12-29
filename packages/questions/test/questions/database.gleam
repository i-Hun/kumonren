//// Helpers of the postgres tests: one pool, unique ids and the question that
//// most tests ask.

import audit
import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import pog
import questions
import questions/database/sql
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
pub fn asked(database: pog.Connection, turn_id: String) -> questions.Question {
  let assert Ok(question) =
    questions.ask(database, turn_id:, call_id: "c1", draft: draft())
  question
}

/// The answer of ann in a transaction of its own.
pub fn answer(
  database: pog.Connection,
  question: questions.Question,
  text: String,
) -> Result(questions.Outcome, questions.Refusal) {
  use transaction <- storage.transaction(database, questions.NotStored)
  let questions.Question(id:, turn_id:, ..) = question
  questions.answer(transaction, id:, turn_id:, person: "ann", text:)
}

pub fn expire(database: pog.Connection, question: questions.Question) -> Nil {
  let assert Ok(pog.Returned(count: 1, ..)) =
    sql.expire_question(database, question.id)
  Nil
}

pub fn events(database: pog.Connection, turn_id: String) -> List(audit.Event) {
  let assert Ok(events) = audit.events(database, turn_id)
  list.map(events, fn(recorded) { recorded.event })
}

pub fn kinds(database: pog.Connection, turn_id: String) -> List(String) {
  list.map(events(database, turn_id), fn(event) { event.kind })
}
