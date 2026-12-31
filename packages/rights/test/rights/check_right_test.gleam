import gleam/list
import gleam/option.{Some}
import rights
import rights/database

pub fn the_role_decides_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  let assert Ok(rights.Done) =
    database.change(store, team, "bob", Some(rights.Member), 0, "ann")
  assert database.check(store, "ann", rights.Publish, team) == Ok(Nil)
  assert database.check(store, "bob", rights.Write, team) == Ok(Nil)
  assert database.check(store, "bob", rights.Publish, team)
    == Error(rights.Denied)
  assert database.check(store, "bob", rights.Publish, "personal/bob") == Ok(Nil)
}

pub fn a_foreign_scope_looks_like_an_absent_one_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  use scope <- list.each([
    team,
    team <> "-never-created",
    "personal/ann",
    "nonsense",
  ])
  use action <- list.each([rights.Use, rights.Write, rights.Publish])
  assert database.check(store, "dan", action, scope) == Error(rights.NotFound)
}

pub fn a_failed_roles_query_denies_even_the_owners_personal_scope_test() -> Nil {
  use store <- database.with_unavailable
  assert rights.check(
      store,
      person: "ann",
      action: rights.Use,
      scope: "personal/ann",
    )
    == Error(rights.TryAgain)
}

pub fn an_impossible_person_is_refused_test() -> Nil {
  let store = database.disconnected()
  use person <- list.each(["", "a/b", "a b", "ann\u{0000}"])
  assert rights.check(
      store,
      person:,
      action: rights.Use,
      scope: "personal/" <> person,
    )
    == Error(rights.Invalid("person"))
}
