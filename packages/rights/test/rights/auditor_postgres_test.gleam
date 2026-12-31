//// The auditor of a company on a real PostgreSQL.

import gleam/list
import gleam/option.{None, Some}
import pog
import rights.{Auditor, Denied, Done, Invalid, Lead, Member, NotFound}
import rights/database
import rights/postgres as shared
import storage

pub fn an_auditor_reads_every_team_and_changes_nothing_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  let assert "team/" <> name = team
  let auditor = database.fresh()
  let give = fn(scope, role, seen, person) {
    database.change(store, scope, auditor, role, seen, person)
  }
  assert rights.review(store, person: auditor)
    == Ok(
      rights.Review(
        company: False,
        operates: False,
        administers: False,
        teams: [],
      ),
    )
  assert give("company", Some(Auditor), 0, "ann") == Error(Denied)
  assert give(team, Some(Auditor), 0, "eve") == Error(Invalid("role"))
  assert give("company", Some(Auditor), 0, "eve") == Ok(Done)

  let assert Ok(rights.Review(
    company: True,
    operates: False,
    administers: False,
    teams:,
  )) = rights.review(store, person: auditor)
  assert list.contains(teams, name)
  let assert Ok([_, ..]) =
    rights.list_roles(store, scope: team, person: auditor)
  let assert Ok([_, ..]) =
    rights.list_roles(store, scope: "company", person: auditor)
  assert rights.management(store, person: auditor)
    == Ok(rights.Management(rights.NotPermitted, []))
  assert rights.require_administrator(store, person: auditor) == Error(Denied)
  assert rights.create_team(store, team: database.fresh(), person: auditor)
    == Error(Denied)
  assert database.change(store, team, "bob", Some(Member), 0, auditor)
    == Error(NotFound)
  assert database.change(store, "company", auditor, Some(Lead), 1, auditor)
    == Error(Denied)
  assert database.check(store, auditor, rights.Use, team) == Error(NotFound)
  assert database.check(store, auditor, rights.Write, "company")
    == Error(Denied)

  assert give("company", None, 1, "eve") == Ok(Done)
  assert rights.review(store, person: auditor)
    == Ok(
      rights.Review(
        company: False,
        operates: False,
        administers: False,
        teams: [],
      ),
    )
}

pub fn an_auditor_keeps_the_rights_of_their_own_team_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  let bob = database.fresh()
  let assert Ok(Done) = database.change(store, team, bob, Some(Lead), 0, "eve")
  let assert Ok(Done) =
    database.change(store, "company", bob, Some(Auditor), 0, "eve")
  assert database.check(store, bob, rights.Publish, team) == Ok(Nil)
  assert database.change(store, team, "cid", Some(Member), 0, bob) == Ok(Done)
}

pub fn a_restored_administrator_is_lowered_to_the_auditor_of_now_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let _ = database.team_of_ann(store)
  let #(bob, cid) = #(database.fresh(), database.fresh())
  let assert Ok(Done) =
    database.change(store, "company", bob, Some(Lead), 0, "eve")
  let assert Ok(Done) =
    database.change(store, "company", cid, Some(Auditor), 0, "eve")
  let assert Ok(held) = rights.current_roles(database)
  let keep = [
    #("company", bob, "auditor"),
    #("company", cid, "lead"),
    ..list.filter(held, fn(held) { held.1 != bob && held.1 != cid })
  ]
  assert limit(database, keep) == 1
  let assert Ok(held) = rights.current_roles(database)
  assert list.contains(held, #("company", bob, "auditor"))
  // Nobody is raised.
  assert list.contains(held, #("company", cid, "auditor"))
}

fn limit(
  database: pog.Connection,
  keep: List(#(String, String, String)),
) -> Int {
  let assert Ok(changed) =
    storage.transaction(
      database,
      on_failure: shared.store_error,
      run: rights.limit_roles_in(_, keep, "installation"),
    )
  changed
}

pub fn an_emergency_names_an_administrator_beside_the_others_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let assert Ok(Done) = rights.first_administrator(store, person: "eve")
  let person = "local"
  assert rights.first_administrator(store, person:)
    == Error(rights.AdministratorExists)
  assert rights.emergency_administrator(store, person:) == Ok(Done)
  assert rights.emergency_administrator(store, person:) == Ok(rights.Repeated)
  assert rights.require_administrator(store, person: "eve") == Ok(Nil)
  assert rights.require_administrator(store, person:) == Ok(Nil)
}
