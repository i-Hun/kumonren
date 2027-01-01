import gleam/dict
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import rights
import rights/database
import rights_of_many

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

pub fn many_people_get_what_each_gets_alone_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let #(admin, lead, member, stranger) = #(
    database.uuid(database),
    database.uuid(database),
    database.uuid(database),
    database.uuid(database),
  )
  let team =
    database.initial_team(
      store,
      name: database.uuid(database),
      administrator: admin,
      lead:,
    )
  let assert Ok(rights.Done) =
    database.change(store, team, member, Some(rights.Member), 0, lead)
  let agree = fn() {
    let people = [admin, lead, member, stranger]
    let assert Ok(found) = rights_of_many.scopes(database, people:)
    use person <- list.each(people)
    assert dict.get(found, person)
      == rights.scopes(store, person:, action: rights.Use)
      |> result.replace_error(Nil)
  }
  agree()
  let assert Ok(rights.Done) =
    database.change(store, team, member, None, 1, lead)
  agree()
}
