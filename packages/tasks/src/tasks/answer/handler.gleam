//// Slice: the owner unblocks, accepts or returns an attempt.

import gleam/option.{type Option, None, Some}
import gleam/result
import tasks/checks
import tasks/domain
import tasks/ports

/// The caller has checked that it is the owner who answers.
pub fn handle(
  store: ports.Store,
  attempt: domain.Attempt,
  answer: domain.Answer,
  note: Option(String),
) -> Result(domain.Step, ports.StoreError) {
  let checked = {
    use _ <- result.try(checks.check_attempt(attempt))
    checks.check_note(note)
  }
  use _ <- result.try(result.map_error(checked, ports.Refused))
  store.answer(attempt, answer, note, None)
}

pub fn reviewed(
  store: ports.Store,
  attempt: domain.Attempt,
  proof: ports.ReviewProof,
) -> Result(domain.Step, ports.StoreError) {
  use _ <- result.try(
    checks.check_attempt(attempt) |> result.map_error(ports.Refused),
  )
  store.answer(attempt, domain.Accepted, None, Some(proof))
}
