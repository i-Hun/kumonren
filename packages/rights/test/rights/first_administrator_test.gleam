//// Behaviour of the slice for the first administrator with a fake store.

import gleam/list
import rights
import rights/domain
import rights/fake
import rights/ports

pub fn a_checked_person_reaches_the_store_test() -> Nil {
  let store =
    ports.Store(..fake.unreachable(), first_administrator: fn(person, place) {
      assert place == domain.First
      assert person == "local"
      Ok(domain.Done)
    })
  assert rights.first_administrator(store, person: "local") == Ok(rights.Done)
  assert rights.first_administrator(fake.unreachable(), person: "a b")
    == Error(rights.Invalid("person"))
}

pub fn store_errors_stay_typed_test() -> Nil {
  use #(error, refusal) <- list.each(fake.errors())
  let store =
    ports.Store(..fake.unreachable(), first_administrator: fn(_, _) {
      Error(error)
    })
  assert rights.first_administrator(store, person: "local") == Error(refusal)
}
