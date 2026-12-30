import gleam/option.{Some}
import rights
import rights/database

pub fn a_role_change_validates_the_actor_member_revision_scope_and_role_test() -> Nil {
  let store = database.disconnected()
  let change = fn(scope, member, role, seen, person) {
    rights.change_role(store, scope:, member:, role:, seen:, person:)
  }
  let lead = Some(rights.Lead)
  assert change("team/a", "bob", lead, 0, "a/b")
    == Error(rights.Invalid("person"))
  assert change("team/a", "", lead, 0, "ann") == Error(rights.Invalid("member"))
  assert change("team/a", "bob", lead, -1, "ann")
    == Error(rights.Invalid("seen"))
  assert change("nonsense", "bob", lead, 0, "ann") == Error(rights.NotFound)
  assert change("company", "bob", Some(rights.Member), 0, "ann")
    == Error(rights.Invalid("role"))
}
