//// Slice: the owner of a skill takes a proposal or declines it.

import gleam/result
import pog.{type Connection} as _
import skill_hub/decide_proposal/postgres
import skill_hub/domain
import skill_hub/store

/// Validate before opening the transaction with the registry.
pub fn handle(
  database: Connection,
  command: domain.NewDecision,
) -> Result(domain.Outcome, store.Refusal) {
  let domain.NewDecision(id:, result: decided, person:, ..) = command
  use _ <- result.try(domain.check_identifier(id, "id"))
  use _ <- result.try(case decided {
    // The registry checks the number together with the draft.
    Ok(_) -> Ok(Nil)
    Error(domain.Declined(answer:)) -> domain.check_sentence(answer, "answer")
  })
  use _ <- result.try(domain.check_identifier(person, "person"))
  postgres.decide(database, command)
}
