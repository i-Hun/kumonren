//// The roles of a restored database, on a real PostgreSQL.

import gleam/list
import gleam/option.{None, Some}
import pog
import rights.{Member, NotFound}
import rights/db.{change, check, fresh, roles, team_of_ann, with_db}
import rights/postgres as shared
import storage

fn limit(db: pog.Connection, keep: List(#(String, String, String))) -> Int {
  let assert Ok(changed) =
    storage.transaction(db, on_failure: shared.store_error, run: fn(tx) {
      let assert Ok(changed) = rights.limit_roles_in(tx, keep, "installation")
      Ok(changed)
    })
  changed
}

fn all(db: pog.Connection) -> List(#(String, String, String)) {
  let assert Ok(held) = rights.current_roles(db)
  held
}

pub fn roles_are_only_withdrawn_or_lowered_test() {
  use db <- with_db
  let store = rights.postgres(db)
  let team = team_of_ann(store)
  let other = fresh()
  // Names of their own: the tests share the database.
  let #(bob, cid, dee) = #(fresh(), fresh(), fresh())
  let assert Ok(rights.Done) =
    rights.create_team(store, team: other, person: "eve")
  let other = "team/" <> other
  let assert Ok(_) = change(store, team, bob, Some(Member), 0, "eve")
  let assert Ok(_) = change(store, team, cid, Some(rights.Lead), 0, "eve")
  let assert Ok(_) = change(store, other, "ann", Some(Member), 0, "eve")
  assert list.contains(all(db), #(team, "ann", "lead"))
  // ann is a member only, bob would be a lead, cid is gone, and dee never was.
  let mine = [
    #(team, "ann", "member"),
    #(team, bob, "lead"),
    #(team, dee, "member"),
    #(other, "ann", "member"),
  ]
  let keep =
    all(db)
    |> list.filter(fn(held) { held.0 != team && held.0 != other })
    |> list.append(mine)
  assert limit(db, keep) == 2
  assert check(store, "ann", rights.Publish, team) == Error(rights.Denied)
  assert check(store, "ann", rights.Write, team) == Ok(Nil)
  assert check(store, bob, rights.Publish, team) == Error(rights.Denied)
  assert check(store, cid, rights.Use, team) == Error(NotFound)
  assert check(store, dee, rights.Use, team) == Error(NotFound)
  assert check(store, "ann", rights.Use, other) == Ok(Nil)
  let changes = roles(store, team)
  assert list.contains(changes, #("ann", Some(Member), "installation"))
  assert list.contains(changes, #(cid, None, "installation"))
  // A second time there is nothing left to change.
  assert limit(db, keep) == 0
  assert roles(store, team) == changes
}
