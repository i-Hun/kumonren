//// Behaviour of the check with a fake store.

import gleam/list
import rights
import rights/fake
import rights/ports

fn check(
  person: String,
  action: rights.Action,
  scope: String,
) -> Result(Nil, rights.Refusal) {
  rights.check(fake.people(), person:, action:, scope:)
}

pub fn the_role_decides_test() -> Nil {
  assert check("ann", rights.Publish, "team/finance") == Ok(Nil)
  assert check("bob", rights.Write, "team/finance") == Ok(Nil)
  assert check("bob", rights.Publish, "team/finance") == Error(rights.Denied)
  assert check("bob", rights.Publish, "personal/bob") == Ok(Nil)
}

pub fn a_foreign_scope_looks_like_an_absent_one_test() -> Nil {
  use scope <- list.each([
    "team/finance", "team/no-such-team", "personal/ann", "nonsense",
  ])
  use action <- list.each([rights.Use, rights.Write, rights.Publish])
  assert check("dan", action, scope) == Error(rights.NotFound)
}

pub fn an_impossible_person_never_reaches_the_store_test() -> Nil {
  use person <- list.each(["", "a/b", "a b", "ann\u{0000}"])
  assert rights.check(
      fake.unreachable(),
      person:,
      action: rights.Use,
      scope: "personal/" <> person,
    )
    == Error(rights.Invalid("person"))
}

pub fn without_an_answer_there_is_no_right_test() -> Nil {
  use #(error, refusal) <- list.each(fake.errors())
  let store = ports.Store(..fake.unreachable(), held: fn(_) { Error(error) })
  assert rights.check(
      store,
      person: "ann",
      action: rights.Use,
      scope: "personal/ann",
    )
    == Error(refusal)
}
