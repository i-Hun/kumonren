import gleam/option.{Some}
import rights.{Denied, Done, Member, NotFound}
import rights/database

pub fn only_those_who_can_change_roles_see_their_history_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  let assert Ok(Done) =
    database.change(store, team, "bob", Some(Member), 0, "ann")
  let assert Ok([_, bob]) = rights.list_roles(store, scope: team, person: "ann")
  assert bob.member == "bob"
  assert bob.number == 1
  assert bob.role == Some(Member)
  assert bob.changed_by == "ann"
  let assert Ok([_, same_change]) =
    rights.list_roles(store, scope: team, person: "eve")
  assert same_change == bob
  let assert Ok(_) = rights.list_roles(store, scope: "company", person: "eve")
  assert rights.list_roles(store, scope: team, person: "bob") == Error(Denied)
  assert rights.list_roles(store, scope: "company", person: "bob")
    == Error(Denied)
  assert rights.list_roles(store, scope: team, person: "dan") == Error(NotFound)
  assert rights.list_roles(
      store,
      scope: team <> "-never-created",
      person: "eve",
    )
    == Error(NotFound)
  assert rights.list_roles(store, scope: "personal/bob", person: "eve")
    == Error(NotFound)
}
