//// Slice: the owner unblocks, accepts or returns an attempt.

import gleam/option.{type Option, None, Some}
import gleam/result
import pog.{type Connection} as _
import tasks/answer/postgres
import tasks/checks
import tasks/domain
import tasks/failure
import tasks/persistence
import tasks/submission

/// The caller has checked that it is the owner who answers.
pub fn handle(
  database: Connection,
  journal: persistence.Journal,
  tell: persistence.Tell,
  attempt: domain.Attempt,
  answer: domain.Answer,
  note: Option(String),
) -> Result(domain.Step, failure.Error) {
  let checked = {
    use _ <- result.try(checks.check_attempt(attempt))
    checks.check_note(note)
  }
  use _ <- result.try(result.map_error(checked, failure.Refused))
  postgres.answer(database, journal, tell, attempt, answer, note, None)
}

pub fn reviewed(
  database: Connection,
  journal: persistence.Journal,
  tell: persistence.Tell,
  attempt: domain.Attempt,
  proof: submission.ReviewProof,
) -> Result(domain.Step, failure.Error) {
  use _ <- result.try(
    checks.check_attempt(attempt) |> result.map_error(failure.Refused),
  )
  postgres.answer(
    database,
    journal,
    tell,
    attempt,
    domain.Accepted,
    None,
    Some(proof),
  )
}
