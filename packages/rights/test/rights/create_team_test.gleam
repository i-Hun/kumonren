//// Behaviour of the team slice with a fake store.

import gleam/list
import gleam/string
import rights
import rights/domain
import rights/fake
import rights/ports

pub fn a_checked_team_reaches_the_store_test() -> Nil {
  let store =
    ports.Store(..fake.unreachable(), create_team: fn(team, person) {
      assert #(team, person) == #(domain.Team("finance"), "eve")
      Ok(domain.Done)
    })
  assert rights.create_team(store, team: "finance", person: "eve")
    == Ok(rights.Done)
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let store = fake.unreachable()
  assert rights.create_team(store, team: "finance", person: "")
    == Error(rights.Invalid("person"))
  use team <- list.each(["", "A", "a/b", "a b", string.repeat("a", 64)])
  assert rights.create_team(store, team:, person: "eve")
    == Error(rights.Invalid("team"))
}

pub fn store_errors_stay_typed_test() -> Nil {
  use #(error, refusal) <- list.each(fake.errors())
  let store =
    ports.Store(..fake.unreachable(), create_team: fn(_, _) { Error(error) })
  assert rights.create_team(store, team: "finance", person: "eve")
    == Error(refusal)
}
