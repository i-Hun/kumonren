//// Behaviour of the slice that shuts a person out, with a fake store.

import gleam/list
import rights
import rights/fake
import rights/ports

pub fn a_checked_person_reaches_the_store_test() -> Nil {
  let store =
    ports.Store(..fake.unreachable(), shut_out: fn(member, by) {
      assert #(member, by) == #("bob", "eve")
      Ok(Nil)
    })
  assert rights.shut_out(store, member: "bob", by: "eve") == Ok(Nil)
  let store = fake.unreachable()
  assert rights.shut_out(store, member: "a/b", by: "eve")
    == Error(rights.Invalid("member"))
  assert rights.shut_out(store, member: "bob", by: "")
    == Error(rights.Invalid("by"))
}

pub fn store_errors_stay_typed_test() -> Nil {
  use #(error, refusal) <- list.each(fake.errors())
  let store =
    ports.Store(..fake.unreachable(), shut_out: fn(_, _) { Error(error) })
  assert rights.shut_out(store, member: "bob", by: "eve") == Error(refusal)
}
