//// Behaviour of the slice that removes a person with a fake store.

import gleam/list
import rights
import rights/fake
import rights/ports

pub fn a_checked_person_reaches_the_store_test() -> Nil {
  let store =
    ports.Store(..fake.unreachable(), remove_person: fn(member, by) {
      assert #(member, by) == #("bob", "installation")
      Ok(Nil)
    })
  assert rights.remove_person(store, member: "bob", by: "installation")
    == Ok(Nil)
  let store = fake.unreachable()
  assert rights.remove_person(store, member: "", by: "eve")
    == Error(rights.Invalid("member"))
  assert rights.remove_person(store, member: "bob", by: "")
    == Error(rights.Invalid("by"))
}

pub fn store_errors_stay_typed_test() -> Nil {
  use #(error, refusal) <- list.each(fake.errors())
  let store =
    ports.Store(..fake.unreachable(), remove_person: fn(_, _) { Error(error) })
  assert rights.remove_person(store, member: "bob", by: "eve") == Error(refusal)
}
