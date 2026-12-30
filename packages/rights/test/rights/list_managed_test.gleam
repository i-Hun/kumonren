import gleam/list
import gleam/option.{Some}
import rights
import rights/database

pub fn people_only_manage_the_teams_their_role_allows_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let admin = database.uuid(database)
  let lead = database.uuid(database)
  let member = database.uuid(database)
  let outsider = database.uuid(database)
  let name = database.uuid(database)
  let other = database.uuid(database)
  let scope = database.initial_team(store, name:, administrator: admin, lead:)
  let assert Ok(rights.Done) =
    rights.create_team(store, team: other, person: admin)
  let assert Ok(rights.Done) =
    database.change(store, scope, member, Some(rights.Member), 0, lead)
  assert rights.management(store, person: lead)
    == Ok(rights.Management(rights.NotPermitted, [name]))
  let assert Ok(rights.Management(rights.Permitted, all)) =
    rights.management(store, person: admin)
  assert list.contains(all, name)
  assert list.contains(all, other)
  assert rights.management(store, person: member)
    == Ok(rights.Management(rights.NotPermitted, []))
  assert rights.management(store, person: outsider)
    == Ok(rights.Management(rights.NotPermitted, []))
}
