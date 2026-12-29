//// The roles of a restored database, on a real PostgreSQL.

import gleam/list
import gleam/option.{None, Some}
import pog
import rights.{Member, NotFound}
import rights/database
import rights/postgres as shared
import storage

fn limit(
  database: pog.Connection,
  keep: List(#(String, String, String)),
) -> Int {
  let assert Ok(changed) =
    storage.transaction(
      database,
      on_failure: shared.store_error,
      run: fn(transaction) {
        let assert Ok(changed) =
          rights.limit_roles_in(transaction, keep, "installation")
        Ok(changed)
      },
    )
  changed
}

fn all(database: pog.Connection) -> List(#(String, String, String)) {
  let assert Ok(held) = rights.current_roles(database)
  held
}

pub fn roles_are_only_withdrawn_or_lowered_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  let other = database.fresh()
  // Names of their own: the tests share the database.
  let #(bob, cid, dee) = #(database.fresh(), database.fresh(), database.fresh())
  let assert Ok(rights.Done) =
    rights.create_team(store, team: other, person: "eve")
  let other = "team/" <> other
  let assert Ok(_) = database.change(store, team, bob, Some(Member), 0, "eve")
  let assert Ok(_) =
    database.change(store, team, cid, Some(rights.Lead), 0, "eve")
  let assert Ok(_) =
    database.change(store, other, "ann", Some(Member), 0, "eve")
  assert list.contains(all(database), #(team, "ann", "lead"))
  // ann is a member only, bob would be a lead, cid is gone, and dee never was.
  let mine = [
    #(team, "ann", "member"),
    #(team, bob, "lead"),
    #(team, dee, "member"),
    #(other, "ann", "member"),
  ]
  let keep =
    all(database)
    |> list.filter(fn(held) { held.0 != team && held.0 != other })
    |> list.append(mine)
  assert limit(database, keep) == 2
  assert database.check(store, "ann", rights.Publish, team)
    == Error(rights.Denied)
  assert database.check(store, "ann", rights.Write, team) == Ok(Nil)
  assert database.check(store, bob, rights.Publish, team)
    == Error(rights.Denied)
  assert database.check(store, cid, rights.Use, team) == Error(NotFound)
  assert database.check(store, dee, rights.Use, team) == Error(NotFound)
  assert database.check(store, "ann", rights.Use, other) == Ok(Nil)
  let changes = database.roles(store, team)
  assert list.contains(changes, #("ann", Some(Member), "installation"))
  assert list.contains(changes, #(cid, None, "installation"))
  // A second time there is nothing left to change.
  assert limit(database, keep) == 0
  assert database.roles(store, team) == changes
}
