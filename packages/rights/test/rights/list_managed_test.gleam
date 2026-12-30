import gleam/list
import gleam/option.{Some}
import rights
import rights/database

pub fn people_only_manage_the_teams_their_role_allows_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let assert "team/" <> name = database.team_of_ann(store)
  let other = database.fresh()
  let assert Ok(rights.Done) =
    rights.create_team(store, team: other, person: "eve")
  let assert Ok(rights.Done) =
    database.change(
      store,
      "team/" <> name,
      "bob",
      Some(rights.Member),
      0,
      "ann",
    )
  assert rights.management(store, person: "ann")
    == Ok(rights.Management(rights.NotPermitted, [name]))
  let assert Ok(rights.Management(rights.Permitted, all)) =
    rights.management(store, person: "eve")
  assert list.contains(all, name)
  assert list.contains(all, other)
  assert rights.management(store, person: "bob")
    == Ok(rights.Management(rights.NotPermitted, []))
  assert rights.management(store, person: "dan")
    == Ok(rights.Management(rights.NotPermitted, []))
}
