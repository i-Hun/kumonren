//// Public entry of the questions module. Other packages import only this file.
////
//// A turn asks its person one question with a choice of answers. It names the
//// option that it takes by itself when nobody answers in time. An answer is
//// information: it permits no action, and nothing here knows of approvals.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import questions/domain
import questions/postgres
import questions/sql
import storage

/// What a turn wants to ask.
pub type Draft {
  Draft(
    text: String,
    /// Two to five.
    options: List(String),
    /// The option that the turn takes without an answer.
    fallback: String,
    wait_seconds: Int,
  )
}

pub type State {
  Open
  Answered(text: String)
  /// Nobody answered before the deadline. The turn goes on with `fallback`.
  Lapsed
}

pub type Question {
  Question(
    id: String,
    turn_id: String,
    text: String,
    options: List(String),
    fallback: String,
    state: State,
    /// RFC 3339 in UTC.
    expires_at: String,
  )
}

/// A question for which the turn heard that nobody answered.
pub type Lapse {
  Lapse(text: String, fallback: String)
}

/// An answer that was stored now, or was stored before.
pub type Outcome {
  Stored
  Repeated
}

pub type Refusal {
  /// What the question or the answer has to be.
  Invalid(rule: String)
  /// The call asked something else before.
  CallReused
  UnknownQuestion
  /// It has another answer already.
  AlreadyAnswered
  /// The deadline passed without an answer.
  Expired
  NotStored(storage.Failure)
}

/// The beginning of every id of a question.
pub const id_prefix = domain.prefix

/// Asks once for one call of a turn. A repeat gives the same question with what
/// became of it and never moves the deadline, so `wait_seconds` is not compared.
/// The state is final but for `Open`.
pub fn ask(
  db: pog.Connection,
  turn_id turn_id: String,
  call_id call_id: String,
  draft draft: Draft,
) -> Result(Question, Refusal) {
  let Draft(text:, options:, fallback:, wait_seconds:) = draft
  use _ <- result.try(
    domain.check_question(text:, options:, fallback:, wait_seconds:)
    |> result.map_error(invalid),
  )
  let id = domain.id(turn_id, call_id)
  use tx <- storage.transaction(db, NotStored)
  use _ <- result.try(
    postgres.add(tx, id, turn_id, text, options, fallback, wait_seconds)
    |> result.map_error(NotStored),
  )
  use question <- result.try(locked(tx, id))
  let before = #(question.text, question.options, question.fallback)
  use <- bool.guard(
    when: before != #(text, options, fallback),
    return: Error(CallReused),
  )
  case question.state {
    Open | Answered(_) -> Ok(question)
    Lapsed ->
      postgres.lapse(tx, id, turn_id)
      |> result.replace(question)
      |> result.map_error(NotStored)
  }
}

/// Stores the first answer, in the transaction of the caller, which locks the
/// session and the turn first and rolls back on a refusal. `person` is an
/// identity that the hub has verified and that may use the session.
pub fn answer(
  tx: pog.Connection,
  id id: String,
  turn_id turn_id: String,
  person person: String,
  text text: String,
) -> Result(Outcome, Refusal) {
  use _ <- result.try(domain.check_answer(text) |> result.map_error(invalid))
  use question <- result.try(locked(tx, id))
  use <- bool.guard(
    when: question.turn_id != turn_id,
    return: Error(UnknownQuestion),
  )
  case question.state {
    Open ->
      postgres.answer(tx, id, turn_id, person, text)
      |> result.replace(Stored)
      |> result.map_error(NotStored)
    Answered(text: before) if before == text -> Ok(Repeated)
    Answered(_) -> Error(AlreadyAnswered)
    Lapsed -> Error(Expired)
  }
}

pub fn find(
  db: pog.Connection,
  id: String,
) -> Result(Option(Question), storage.Failure) {
  postgres.find(db, id) |> result.map(option.map(_, question))
}

/// The question of this turn that waits for an answer now.
pub fn open(
  db: pog.Connection,
  turn_id: String,
) -> Result(Option(Question), storage.Failure) {
  postgres.open(db, turn_id) |> result.map(option.map(_, question))
}

/// An open question as a list shows it.
pub type Asked {
  Asked(id: String, text: String)
}

/// The open question of each of these turns, by turn id, in one query.
pub fn open_of(
  db: pog.Connection,
  turn_ids: List(String),
) -> Result(Dict(String, Asked), storage.Failure) {
  use found <- result.map(postgres.open_of(db, turn_ids))
  list.map(found, fn(row) { #(row.0, Asked(row.1, row.2)) })
  |> dict.from_list
}

/// The questions for which this turn went on with its default, oldest first.
pub fn lapsed(
  db: pog.Connection,
  turn_id: String,
) -> Result(List(Lapse), storage.Failure) {
  use found <- result.map(postgres.lapsed(db, turn_id))
  use #(text, fallback) <- list.map(found)
  Lapse(text:, fallback:)
}

/// The option that a person means by its text or its number, counted from 1.
pub fn option_named(question: Question, written: String) -> Option(String) {
  domain.option_named(question.options, written)
}

fn locked(tx: pog.Connection, id: String) -> Result(Question, Refusal) {
  case postgres.lock(tx, id) {
    Ok(Some(row)) -> Ok(question(row))
    Ok(None) -> Error(UnknownQuestion)
    Error(failure) -> Error(NotStored(failure))
  }
}

fn question(row: postgres.Stored) -> Question {
  let state = case row.answer, row.expired {
    Some(text), _ -> Answered(text)
    None, True -> Lapsed
    None, False -> Open
  }
  Question(
    id: row.question_id,
    turn_id: row.turn_id,
    text: row.text,
    options: row.options,
    fallback: row.fallback,
    state:,
    expires_at: row.expires_at,
  )
}

fn invalid(rule: domain.Rule) -> Refusal {
  Invalid(rule.text)
}

/// Deletes the questions of these turns and their answers (ADR-0103).
pub fn erase(
  tx: pog.Connection,
  turn_ids: List(String),
) -> Result(Nil, storage.Failure) {
  sql.erase_questions(tx, turn_ids)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}
