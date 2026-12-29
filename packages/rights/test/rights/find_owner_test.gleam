//// Behaviour of the owner slice with a fake store.

import gleam/list
import rights
import rights/fake
import rights/ports

pub fn a_session_has_an_owner_test() -> Nil {
  let store =
    ports.Store(..fake.unreachable(), find_owner: fn(session_id) {
      assert session_id == "s1"
      Ok("ann")
    })
  assert rights.session_owner(store, session_id: "s1") == Ok("ann")
  assert rights.session_owner(fake.unreachable(), session_id: "a b")
    == Error(rights.Invalid("session_id"))
  assert rights.session_right(
      fake.unreachable(),
      session_id: "a b",
      otherwise: "local",
    )
    == Error(rights.Invalid("session_id"))
}

pub fn store_errors_stay_typed_test() -> Nil {
  use #(error, refusal) <- list.each(fake.errors())
  let store =
    ports.Store(..fake.unreachable(), find_owner: fn(_) { Error(error) })
  assert rights.session_owner(store, session_id: "s1") == Error(refusal)
  let store =
    ports.Store(..fake.unreachable(), find_right: fn(_, _) { Error(error) })
  assert rights.session_right(store, session_id: "s1", otherwise: "local")
    == Error(refusal)
}
