//// Behaviour of the slice that finds a conversation with a fake store.

import gleam/list
import rights
import rights/fake
import rights/ports

pub fn a_name_is_looked_up_for_its_person_test() -> Nil {
  let store =
    ports.Store(..fake.unreachable(), find_session: fn(person, name, _) {
      assert #(person, name) == #("ann", "plan")
      Ok("s1")
    })
  assert rights.find_session(store, person: "ann", name: "plan") == Ok("s1")
  assert rights.find_session(fake.unreachable(), person: "", name: "plan")
    == Error(rights.Invalid("person"))
  assert rights.find_session(fake.unreachable(), person: "ann", name: "a b")
    == Error(rights.Invalid("name"))
}

pub fn store_errors_stay_typed_test() -> Nil {
  use #(error, refusal) <- list.each(fake.errors())
  let store =
    ports.Store(..fake.unreachable(), find_session: fn(_, _, _) { Error(error) })
  assert rights.find_session(store, person: "ann", name: "plan")
    == Error(refusal)
}
