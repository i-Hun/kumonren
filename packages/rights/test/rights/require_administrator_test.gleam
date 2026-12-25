//// Who is an administrator now, with a fake store.

import gleam/list
import rights
import rights/fake
import rights/ports

pub fn only_the_lead_of_the_company_is_an_administrator_test() -> Nil {
  let store = fake.people()
  assert rights.require_administrator(store, person: "eve") == Ok(Nil)
  // The lead of a team, its member and somebody without a role.
  use person <- list.each(["ann", "bob", "dan"])
  assert rights.require_administrator(store, person:) == Error(rights.Denied)
}

pub fn a_person_is_checked_before_the_store_test() -> Nil {
  assert rights.require_administrator(fake.unreachable(), person: "a b")
    == Error(rights.Invalid("person"))
}

pub fn store_errors_stay_typed_test() -> Nil {
  use #(error, refusal) <- list.each(fake.errors())
  let store = ports.Store(..fake.people(), held: fn(_) { Error(error) })
  assert rights.require_administrator(store, person: "eve") == Error(refusal)
}
