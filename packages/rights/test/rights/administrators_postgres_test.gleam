//// Administrators and teams on a real PostgreSQL. `DATABASE_URL` must point at
//// a disposable database with every migration applied.

import gleam/list
import gleam/option.{None, Some}
import gleam/time/timestamp
import rights.{Denied, Done, Lead, Repeated}
import rights/database

/// The number of the last change of a person in the company.
fn seen(store: rights.Store, member: String, person: String) -> Int {
  let assert Ok(changes) = rights.list_roles(store, scope: "company", person:)
  list.fold(changes, 0, fn(last, change) {
    case change.member == member {
      True -> change.number
      False -> last
    }
  })
}

pub fn the_installation_names_one_first_administrator_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  assert database.check(store, "eve", rights.Publish, "company")
    == Error(Denied)
  let answers =
    database.at_once(
      list.map(["eve", "ann", "bob"], fn(person) {
        fn() { rights.first_administrator(store, person:) }
      }),
    )
  assert list.count(answers, fn(answer) { answer == Ok(Done) }) == 1
  assert list.count(answers, fn(answer) {
      answer == Error(rights.AdministratorExists)
    })
    == 2
}

pub fn a_restart_names_the_same_administrator_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  assert rights.first_administrator(store, person: "local") == Ok(Done)
  assert rights.first_administrator(store, person: "local") == Ok(Repeated)
  assert database.check(store, "local", rights.Publish, "company") == Ok(Nil)
}

pub fn the_last_administrator_cannot_leave_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let assert Ok(Done) = rights.first_administrator(store, person: "eve")
  let leave = fn(member, person) {
    let seen = seen(store, member, "eve")
    database.change(store, "company", member, None, seen, person)
  }
  assert leave("eve", "eve") == Error(rights.LastAdministrator)
  let seen = seen(store, "ann", "eve")
  assert database.change(store, "company", "ann", Some(Lead), seen, "eve")
    == Ok(Done)
  assert leave("eve", "ann") == Ok(Done)
  assert database.check(store, "eve", rights.Write, "company") == Error(Denied)
  assert database.check(store, "ann", rights.Write, "company") == Ok(Nil)
}

/// Each sees the other, so without the lock both would leave.
pub fn two_administrators_do_not_leave_at_once_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let assert Ok(Done) = rights.first_administrator(store, person: "eve")
  let assert Ok(Done) =
    database.change(
      store,
      "company",
      "ann",
      Some(Lead),
      seen(store, "ann", "eve"),
      "eve",
    )
  let jobs =
    list.map(["ann", "eve"], fn(person) {
      let seen = seen(store, person, "eve")
      fn() { database.change(store, "company", person, None, seen, person) }
    })
  let answers = database.at_once(jobs)
  assert list.count(answers, fn(answer) { answer == Ok(Done) }) == 1
  assert list.count(answers, fn(answer) {
      answer == Error(rights.LastAdministrator)
    })
    == 1
}

pub fn only_an_administrator_creates_a_team_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.fresh()
  let assert Ok(Done) = rights.first_administrator(store, person: "eve")
  assert rights.create_team(store, team:, person: "ann") == Error(Denied)
  assert rights.list_roles(store, scope: "team/" <> team, person: "eve")
    == Error(rights.NotFound)
  assert rights.create_team(store, team:, person: "eve") == Ok(Done)
  assert rights.create_team(store, team:, person: "eve") == Ok(Repeated)
  assert rights.list_roles(store, scope: "team/" <> team, person: "eve")
    == Ok([])
  let assert Ok(Done) =
    database.change(
      store,
      "company",
      "ann",
      Some(Lead),
      seen(store, "ann", "eve"),
      "eve",
    )
  assert rights.create_team(store, team:, person: "ann")
    == Error(rights.TeamExists)
}

pub fn a_change_says_when_it_was_made_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  let assert Ok([change]) = rights.list_roles(store, scope: team, person: "ann")
  let #(seconds, _) =
    timestamp.to_unix_seconds_and_nanoseconds(change.changed_at)
  let #(now, _) =
    timestamp.to_unix_seconds_and_nanoseconds(timestamp.system_time())
  assert seconds > now - 60 && seconds < now + 60
}

pub fn a_scope_exists_once_it_is_created_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  assert rights.scope_exists(store, scope: team) == Ok(True)
  assert rights.scope_exists(store, scope: "team/never-created") == Ok(False)
  assert rights.scope_exists(store, scope: "team/Not A Team") == Ok(False)
}
