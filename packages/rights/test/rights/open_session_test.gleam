//// Behaviour of the slice that opens a conversation with a fake store.

import gleam/list
import gleam/option.{None}
import rights
import rights/fake
import rights/ports

fn open(
  store: rights.Store,
  person: String,
  name: String,
  new_id: String,
) -> Result(String, rights.Refusal) {
  rights.open_session(store, person:, name:, new_id:)
}

pub fn a_checked_name_reaches_the_store_test() -> Nil {
  let store =
    ports.Store(..fake.unreachable(), open_session: fn(new) {
      assert new
        == ports.NewSession(person: "ann", name: "plan", id: "s1", team: None)
      Ok("s1")
    })
  assert open(store, "ann", "plan", "s1") == Ok("s1")
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let store = fake.unreachable()
  assert open(store, "a/b", "plan", "s1") == Error(rights.Invalid("person"))
  assert open(store, "ann", "", "s1") == Error(rights.Invalid("name"))
  assert open(store, "ann", "my plan", "s1") == Error(rights.Invalid("name"))
  assert open(store, "ann", "plan", "") == Error(rights.Invalid("new_id"))
}

pub fn store_errors_stay_typed_test() -> Nil {
  use #(error, refusal) <- list.each(fake.errors())
  let store =
    ports.Store(..fake.unreachable(), open_session: fn(_) { Error(error) })
  assert open(store, "ann", "plan", "s1") == Error(refusal)
}
