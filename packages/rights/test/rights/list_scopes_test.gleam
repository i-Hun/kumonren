import gleam/option.{Some}
import rights
import rights/database

pub fn the_scopes_follow_the_role_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let admin = database.uuid(database)
  let lead = database.uuid(database)
  let member = database.uuid(database)
  let name = database.uuid(database)
  let team = database.initial_team(store, name:, administrator: admin, lead:)
  let assert Ok(rights.Done) =
    database.change(store, team, member, Some(rights.Member), 0, lead)
  assert rights.scopes(store, person: lead, action: rights.Publish)
    == Ok(["personal/" <> lead, team])
  assert rights.scopes(store, person: member, action: rights.Publish)
    == Ok(["personal/" <> member])
  assert rights.scopes(store, person: member, action: rights.Use)
    == Ok(["personal/" <> member, "company", team])
  assert rights.scopes(store, person: admin, action: rights.Publish)
    == Ok(["personal/" <> admin, "company"])
}

pub fn an_invalid_person_is_refused_test() -> Nil {
  assert rights.scopes(database.disconnected(), person: "", action: rights.Use)
    == Error(rights.Invalid("person"))
}
