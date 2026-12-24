//// Behaviour of the list of roles with a fake store.

import gleam/list
import gleam/option.{Some}
import gleam/time/timestamp
import rights
import rights/domain
import rights/fake
import rights/ports

fn listed(
  person: String,
  scope: String,
) -> Result(List(rights.RoleChange), rights.Refusal) {
  let store =
    ports.Store(..fake.people(), list_roles: fn(_) {
      Ok([
        ports.RoleChange(
          member: "bob",
          number: 1,
          role: Some(domain.Member),
          changed_by: "ann",
          changed_at: timestamp.from_unix_seconds(0),
        ),
      ])
    })
  rights.list_roles(store, scope:, person:)
}

pub fn those_who_change_roles_see_them_test() -> Nil {
  let roles =
    Ok([
      rights.RoleChange(
        member: "bob",
        number: 1,
        role: Some(rights.Member),
        changed_by: "ann",
        changed_at: timestamp.from_unix_seconds(0),
      ),
    ])
  assert listed("ann", "team/finance") == roles
  assert listed("eve", "team/finance") == roles
  assert listed("eve", "company") == roles
}

pub fn others_do_not_test() -> Nil {
  assert listed("bob", "team/finance") == Error(rights.Denied)
  assert listed("bob", "company") == Error(rights.Denied)
  assert listed("dan", "team/finance") == Error(rights.NotFound)
  assert listed("eve", "team/no-such-team") == Error(rights.NotFound)
  assert listed("eve", "personal/bob") == Error(rights.NotFound)
}

pub fn store_errors_stay_typed_test() -> Nil {
  use #(error, refusal) <- list.each(fake.errors())
  let store = ports.Store(..fake.people(), held: fn(_) { Error(error) })
  assert rights.list_roles(store, scope: "company", person: "eve")
    == Error(refusal)
}
