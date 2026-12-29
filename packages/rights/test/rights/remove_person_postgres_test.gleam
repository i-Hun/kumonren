//// A person who is shut out, on a real PostgreSQL. `DATABASE_URL` must point at
//// a disposable database with every migration applied.

import gleam/option.{None, Some}
import rights.{Done, Lead, Member, NotFound}
import rights/database
import rights/postgres as shared
import storage

pub fn a_person_loses_every_role_at_once_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let #(one, two) = #(database.team_of_ann(store), database.fresh())
  let assert Ok(Done) = rights.create_team(store, team: two, person: "eve")
  let two = "team/" <> two
  let assert Ok(Done) =
    database.change(store, two, "ann", Some(Member), 0, "eve")
  assert rights.remove_person(store, member: "ann", by: "installation")
    == Ok(Nil)
  assert database.check(store, "ann", rights.Use, one) == Error(NotFound)
  assert database.check(store, "ann", rights.Use, two) == Error(NotFound)
  let changes = [#("ann", Some(Lead), "eve"), #("ann", None, "installation")]
  assert database.roles(store, one) == changes
  // Nothing is left to take away, so nothing is written.
  assert rights.remove_person(store, member: "ann", by: "installation")
    == Ok(Nil)
  assert database.roles(store, one) == changes
}

pub fn the_last_administrator_is_shut_out_and_replaced_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let assert Ok(Done) = rights.first_administrator(store, person: "eve")
  let assert Ok(Nil) = rights.remove_person(store, member: "eve", by: "ann")
  assert database.check(store, "eve", rights.Write, "company")
    == Error(rights.Denied)
  assert rights.first_administrator(store, person: "ann") == Ok(Done)
}

pub fn a_caller_that_rolls_back_takes_nothing_away_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  let assert Error(_) =
    storage.transaction(
      database,
      on_failure: shared.store_error,
      run: fn(transaction) {
        let store = rights.in_transaction(transaction)
        let assert Ok(Nil) =
          rights.remove_person(store, member: "ann", by: "eve")
        assert database.check(store, "ann", rights.Use, team) == Error(NotFound)
        Error(shared.store_error(storage.Unavailable))
      },
    )
  assert database.check(store, "ann", rights.Publish, team) == Ok(Nil)
}
