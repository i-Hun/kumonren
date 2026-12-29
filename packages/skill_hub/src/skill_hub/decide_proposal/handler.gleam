//// Slice: the owner of a skill takes a proposal or declines it.

import gleam/result
import skill_hub/domain
import skill_hub/ports

/// The command goes to the store as it is.
pub fn handle(
  store: ports.Store(refusal),
  command: ports.NewDecision,
) -> Result(domain.Outcome, domain.Refusal(refusal)) {
  let ports.NewDecision(id:, result: decided, person:, ..) = command
  use _ <- result.try(domain.check_identifier(id, "id"))
  use _ <- result.try(case decided {
    // The registry checks the number together with the draft.
    Ok(_) -> Ok(Nil)
    Error(domain.Declined(answer:)) -> domain.check_sentence(answer, "answer")
  })
  use _ <- result.try(domain.check_identifier(person, "person"))
  store.decide_proposal(command)
}
