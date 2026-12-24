//// Behaviour of the list of scopes with a fake store.

import gleam/list
import rights
import rights/fake
import rights/ports

fn scopes(
  person: String,
  action: rights.Action,
) -> Result(List(String), rights.Refusal) {
  rights.scopes(fake.people(), person:, action:)
}

pub fn the_scopes_follow_the_role_test() -> Nil {
  assert scopes("ann", rights.Publish) == Ok(["personal/ann", "team/finance"])
  assert scopes("bob", rights.Publish) == Ok(["personal/bob"])
  assert scopes("bob", rights.Use)
    == Ok(["personal/bob", "company", "team/finance"])
  assert scopes("eve", rights.Publish) == Ok(["personal/eve", "company"])
}

pub fn without_an_answer_there_is_no_list_test() -> Nil {
  assert rights.scopes(fake.unreachable(), person: "", action: rights.Use)
    == Error(rights.Invalid("person"))
  use #(error, refusal) <- list.each(fake.errors())
  let store = ports.Store(..fake.unreachable(), held: fn(_) { Error(error) })
  assert rights.scopes(store, person: "ann", action: rights.Use)
    == Error(refusal)
}
