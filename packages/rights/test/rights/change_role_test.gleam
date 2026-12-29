//// Behaviour of the role slice with a fake store.

import gleam/list
import gleam/option.{type Option, None, Some}
import rights
import rights/domain
import rights/fake
import rights/ports

fn change(
  store: rights.Store,
  scope: String,
  member: String,
  role: Option(rights.Role),
  seen: Int,
  person: String,
) -> Result(rights.Outcome, rights.Refusal) {
  rights.change_role(store, scope:, member:, role:, seen:, person:)
}

pub fn a_checked_change_reaches_the_store_test() -> Nil {
  let store =
    ports.Store(..fake.unreachable(), change_role: fn(new) {
      assert new
        == ports.NewRole(
          scope: domain.Team("finance"),
          member: "bob",
          role: Some(domain.Member),
          seen: 0,
          person: "ann",
        )
      Ok(domain.Done)
    })
  assert change(store, "team/finance", "bob", Some(rights.Member), 0, "ann")
    == Ok(rights.Done)
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let store = fake.unreachable()
  let lead = Some(rights.Lead)
  assert change(store, "team/a", "bob", lead, 0, "a/b")
    == Error(rights.Invalid("person"))
  assert change(store, "team/a", "", lead, 0, "ann")
    == Error(rights.Invalid("member"))
  assert change(store, "team/a", "bob", lead, -1, "ann")
    == Error(rights.Invalid("seen"))
  assert change(store, "nonsense", "bob", lead, 0, "ann")
    == Error(rights.NotFound)
  assert change(store, "company", "bob", Some(rights.Member), 0, "ann")
    == Error(rights.Invalid("role"))
}

pub fn store_errors_stay_typed_test() -> Nil {
  use #(error, refusal) <- list.each(fake.errors())
  let store =
    ports.Store(..fake.unreachable(), change_role: fn(_) { Error(error) })
  assert change(store, "team/a", "bob", None, 1, "ann") == Error(refusal)
}
