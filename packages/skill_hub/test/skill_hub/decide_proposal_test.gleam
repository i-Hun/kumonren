//// Validation of proposal decisions and the finality rule.

import gleam/option.{None, Some}
import registry
import skill_hub
import skill_hub/database
import skill_hub/domain.{Decided, Declined}

pub fn invalid_input_is_refused_before_a_proposal_is_looked_up_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let scope = database.fresh()
  let decide = fn(id, decision, person) {
    skill_hub.decide_proposal(store, scopes: [scope], id:, decision:, person:)
  }
  let invalid = fn(field) { Error(skill_hub.Refused(registry.Invalid(field))) }
  assert decide("", skill_hub.Take(4), "ann") == invalid("id")
  assert decide("p1", skill_hub.Decline(""), "ann") == invalid("answer")
  assert decide("p1", skill_hub.Take(4), "") == invalid("person")
}

pub fn a_decision_is_final_test() -> Nil {
  let decide = fn(last, result) { domain.decide(last, result:, person: "ann") }
  assert decide(None, Ok(4)) == Ok(domain.Done)
  let taken = Some(Decided(Ok(4), "ann"))
  assert decide(taken, Ok(4)) == Ok(domain.Repeated)
  assert decide(taken, Ok(5)) == Error(domain.AlreadyDecided)
  assert decide(taken, Error(Declined("No."))) == Error(domain.AlreadyDecided)
  let declined = Some(Decided(Error(Declined("No.")), "ann"))
  assert decide(declined, Error(Declined("No."))) == Ok(domain.Repeated)
  assert decide(declined, Ok(4)) == Error(domain.AlreadyDecided)
  assert decide(Some(Decided(Ok(4), "bob")), Ok(4))
    == Error(domain.AlreadyDecided)
}
