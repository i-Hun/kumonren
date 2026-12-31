//// The operator of a company on a real PostgreSQL.

import gleam/list
import gleam/option.{None, Some}
import rights.{Auditor, Denied, Done, Invalid, Lead, Member, NotFound, Operator}
import rights/database
import rights/postgres as shared
import storage

pub fn an_operator_reads_the_company_and_names_nobody_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  let operator = database.fresh()
  let give = fn(scope, role, seen, person) {
    database.change(store, scope, operator, role, seen, person)
  }
  assert !operates(store, operator)
  assert give("company", Some(Operator), 0, "ann") == Error(Denied)
  assert give(team, Some(Operator), 0, "eve") == Error(Invalid("role"))
  assert give("company", Some(Operator), 0, "eve") == Ok(Done)

  assert operates(store, operator)
  assert operates(store, "eve")
  let assert Ok(rights.Review(
    company: True,
    operates: True,
    administers: False,
    teams: [_, ..],
  )) = rights.review(store, person: operator)
  let assert Ok(rights.Review(administers: True, ..)) =
    rights.review(store, person: "eve")
  let assert Ok([_, ..]) =
    rights.list_roles(store, scope: "company", person: operator)
  assert rights.management(store, person: operator)
    == Ok(rights.Management(rights.NotPermitted, []))
  assert rights.require_administrator(store, person: operator) == Error(Denied)
  assert rights.create_team(store, team: database.fresh(), person: operator)
    == Error(Denied)
  assert database.change(store, team, "bob", Some(Member), 0, operator)
    == Error(NotFound)
  assert database.change(store, "company", operator, Some(Lead), 1, operator)
    == Error(Denied)
  assert database.check(store, operator, rights.Use, team) == Error(NotFound)
  assert database.check(store, operator, rights.Write, "company")
    == Error(Denied)

  assert give("company", None, 1, "eve") == Ok(Done)
  assert !operates(store, operator)
}

fn operates(store: rights.Store, person: String) -> Bool {
  let assert Ok(review) = rights.review(store, person:)
  review.operates
}

pub fn a_restore_lowers_an_operator_and_raises_no_auditor_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let _ = database.team_of_ann(store)
  let #(bob, cid) = #(database.fresh(), database.fresh())
  let assert Ok(Done) =
    database.change(store, "company", bob, Some(Operator), 0, "eve")
  let assert Ok(Done) =
    database.change(store, "company", cid, Some(Auditor), 0, "eve")
  let assert Ok(held) = rights.current_roles(database)
  let keep = [
    #("company", bob, "auditor"),
    #("company", cid, "operator"),
    ..list.filter(held, fn(held) { held.1 != bob && held.1 != cid })
  ]
  let assert Ok(1) =
    storage.transaction(
      database,
      on_failure: shared.store_error,
      run: rights.limit_roles_in(_, keep, "installation"),
    )
  let assert Ok(held) = rights.current_roles(database)
  assert list.contains(held, #("company", bob, "auditor"))
  assert list.contains(held, #("company", cid, "auditor"))
}
