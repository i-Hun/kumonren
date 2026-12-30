import gleam/list
import gleam/option.{Some}
import rights
import rights/database

pub fn only_the_lead_of_the_company_is_an_administrator_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  let assert Ok(rights.Done) =
    database.change(store, team, "bob", Some(rights.Member), 0, "ann")
  assert rights.require_administrator(store, person: "eve") == Ok(Nil)
  // The lead of a team, its member and somebody without a role.
  use person <- list.each(["ann", "bob", "dan"])
  assert rights.require_administrator(store, person:) == Error(rights.Denied)
}

pub fn an_invalid_person_cannot_be_an_administrator_test() -> Nil {
  assert rights.require_administrator(database.disconnected(), person: "a b")
    == Error(rights.Invalid("person"))
}
