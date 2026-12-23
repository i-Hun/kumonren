//// Behaviour of the list of proposals with a fake store.

import skill_hub
import skill_hub/fake
import skill_hub/ports

pub fn proposals_reach_the_caller_test() {
  let store =
    ports.Store(..fake.unreachable(), list_proposals: fn(scopes) {
      assert scopes == ["team/finance"]
      Ok([fake.proposal("abc")])
    })
  assert skill_hub.list_proposals(store, scopes: ["team/finance"])
    == Ok([fake.proposal("abc")])
}

pub fn a_refusal_of_the_store_is_passed_on_test() {
  assert skill_hub.list_proposals(fake.unreachable(), scopes: [])
    == Error(skill_hub.Refused(fake.unused))
}
