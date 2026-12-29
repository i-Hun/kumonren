//// Behaviour of the list of proposals with a fake store.

import skill_hub
import skill_hub/fake
import skill_hub/ports

pub fn proposals_reach_the_caller_test() -> Nil {
  let store =
    ports.Store(..fake.unreachable(), list_proposals: fn(scopes, using) {
      assert scopes == ["team/finance"]
      assert using == ["company"]
      Ok([fake.proposal("abc")])
    })
  assert skill_hub.list_proposals(store, scopes: ["team/finance"], using: [
      "company",
    ])
    == Ok([fake.proposal("abc")])
}

pub fn a_refusal_of_the_store_is_passed_on_test() -> Nil {
  assert skill_hub.list_proposals(fake.unreachable(), scopes: [], using: [])
    == Error(skill_hub.Refused(fake.unused))
}
