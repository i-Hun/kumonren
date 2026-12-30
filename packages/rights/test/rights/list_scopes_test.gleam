import gleam/option.{Some}
import rights
import rights/database

pub fn the_scopes_follow_the_role_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  let assert Ok(rights.Done) =
    database.change(store, team, "bob", Some(rights.Member), 0, "ann")
  assert rights.scopes(store, person: "ann", action: rights.Publish)
    == Ok(["personal/ann", team])
  assert rights.scopes(store, person: "bob", action: rights.Publish)
    == Ok(["personal/bob"])
  assert rights.scopes(store, person: "bob", action: rights.Use)
    == Ok(["personal/bob", "company", team])
  assert rights.scopes(store, person: "eve", action: rights.Publish)
    == Ok(["personal/eve", "company"])
}

pub fn an_invalid_person_is_refused_test() -> Nil {
  assert rights.scopes(database.disconnected(), person: "", action: rights.Use)
    == Error(rights.Invalid("person"))
}
