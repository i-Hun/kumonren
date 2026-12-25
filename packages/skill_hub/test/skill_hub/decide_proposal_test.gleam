//// Behaviour of the decide slice with a fake store, and its rule.

import gleam/option.{None, Some}
import registry
import skill_hub
import skill_hub/domain.{Decided, Declined}
import skill_hub/fake
import skill_hub/ports

fn decide(
  store: skill_hub.Store,
  id: String,
  decision: skill_hub.Decision,
  person: String,
) -> Result(registry.Outcome, skill_hub.Refusal) {
  skill_hub.decide_proposal(
    store,
    scopes: ["team/finance"],
    id:,
    decision:,
    person:,
  )
}

pub fn both_decisions_reach_the_store_test() -> Nil {
  let store = fn(result) {
    ports.Store(..fake.unreachable(), decide_proposal: fn(new) {
      assert new
        == ports.NewDecision(
          scopes: ["team/finance"],
          id: "p1",
          result:,
          person: "ann",
        )
      Ok(domain.Done)
    })
  }
  assert decide(store(Ok(4)), "p1", skill_hub.Take(4), "ann")
    == Ok(registry.Done)
  assert decide(
      store(Error(Declined("No."))),
      "p1",
      skill_hub.Decline("No."),
      "ann",
    )
    == Ok(registry.Done)
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let store = fake.unreachable()
  let invalid = fn(field) { Error(skill_hub.Refused(registry.Invalid(field))) }
  assert decide(store, "", skill_hub.Take(4), "ann") == invalid("id")
  assert decide(store, "p1", skill_hub.Decline(""), "ann") == invalid("answer")
  assert decide(store, "p1", skill_hub.Take(4), "") == invalid("person")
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
