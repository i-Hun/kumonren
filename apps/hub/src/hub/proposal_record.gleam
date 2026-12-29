//// Which saved model answers are proposals for cards. No turn has them, so the
//// erasure of conversations would not find them otherwise.

import gleam/list
import gleam/result
import model_erasure
import models
import pog
import storage
import usage_requests

/// Written before the model is asked.
pub fn record(
  database: pog.Connection,
  person: String,
  session_id: String,
  request_id: String,
  model: String,
) -> Result(Nil, storage.Failure) {
  usage_requests.record(
    database,
    scope(person),
    "proposal",
    request_id,
    session_id,
    model,
  )
}

/// The answers of the hub, saved only while the record is there. A proposal can
/// outlive an erasure that happens while the model answers.
pub fn answers(
  database: pog.Connection,
  answers: models.Answers,
  request_id: String,
) -> models.Answers {
  model_erasure.while_present(database, answers, usage_requests.hold_proposal(
    _,
    request_id,
  ))
}

/// The same for the request of the curator, which carries the text of skills.
/// Written for `person`, who pays, before the model is asked.
pub fn curator(
  database: pog.Connection,
  person: String,
  skills: String,
  request_id: String,
  model: String,
) -> Result(Nil, storage.Failure) {
  usage_requests.record(
    database,
    curator_scope(person),
    "curator",
    request_id,
    skills,
    model,
  )
}

/// Whether the request may be sent again: an erasure takes its record.
pub fn kept(database: pog.Connection, request_id: String) -> Bool {
  usage_requests.hold_proposal(database, request_id) == Ok(True)
}

/// Forgets what the curator asked this many days ago, with the answers. Returns
/// how many requests went.
pub fn old_curations(
  transaction: pog.Connection,
  days days: Int,
) -> Result(Int, storage.Failure) {
  use turns <- result.try(usage_requests.take_old_curations(transaction, days))
  use Nil <- result.map(erase_answers(transaction, turns))
  list.length(turns)
}

pub fn of_sessions(
  transaction: pog.Connection,
  session_ids: List(String),
) -> Result(Nil, storage.Failure) {
  erase(transaction, "", session_ids)
}

pub fn of_person(
  transaction: pog.Connection,
  person: String,
) -> Result(Nil, storage.Failure) {
  use Nil <- result.try(erase(transaction, curator_scope(person), []))
  erase(transaction, scope(person), [])
}

fn curator_scope(person: String) -> String {
  "curator/" <> person
}

/// Not the name of a board, or the list of its operations would show them.
fn scope(person: String) -> String {
  "proposal/" <> person
}

fn erase(
  transaction: pog.Connection,
  scope: String,
  session_ids: List(String),
) -> Result(Nil, storage.Failure) {
  use turns <- result.try(usage_requests.take_proposals(
    transaction,
    scope,
    session_ids,
  ))
  erase_answers(transaction, turns)
}

fn erase_answers(
  transaction: pog.Connection,
  turns: List(String),
) -> Result(Nil, storage.Failure) {
  use requests <- result.try(usage_requests.of_turns(transaction, turns))
  model_erasure.erase(transaction, requests)
}
